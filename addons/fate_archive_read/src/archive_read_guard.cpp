#include "archive_read_guard.hpp"
#include <algorithm>
#include <cstdint>
#include <cwctype>
#include <iomanip>
#include <sstream>
#include <vector>
#ifdef _WIN32
#include <windows.h>
#endif

namespace fate {
struct ArchiveReadGuard::State {
#ifdef _WIN32
    std::vector<HANDLE> handles;
    ~State() {
        for (auto it = handles.rbegin(); it != handles.rend(); ++it) CloseHandle(*it);
    }
#endif
};
ArchiveReadGuard::ArchiveReadGuard() = default;
ArchiveReadGuard::~ArchiveReadGuard() = default;
void ArchiveReadGuard::close() { state.reset(); }

#ifdef _WIN32
bool canonical_drive_path(const std::wstring &input, std::wstring &output, bool root) {
    if (input.size() < 3 || !((input[0] >= L'A' && input[0] <= L'Z') ||
            (input[0] >= L'a' && input[0] <= L'z')) || input[1] != L':' ||
            (input[2] != L'/' && input[2] != L'\\')) return false;
    output = input;
    for (auto &c : output) {
        if (c == 0) return false;
        if (c == L'/') c = L'\\';
    }
    if (root && output.size() > 3 && output.back() == L'\\') output.pop_back();
    if (!root && (output.size() == 3 || output.back() == L'\\')) return false;
    size_t begin = 3;
    while (begin < output.size()) {
        size_t end = output.find(L'\\', begin);
        if (end == std::wstring::npos) end = output.size();
        const std::wstring part = output.substr(begin, end - begin);
        if (part.empty() || part == L"." || part == L".." || part.back() == L'.' || part.back() == L' ')
            return false;
        for (auto c : part) if (c < 32 || c == L':' || c == L'*' || c == L'?' ||
                c == L'"' || c == L'<' || c == L'>' || c == L'|') return false;
        std::wstring stem = part.substr(0, part.find(L'.'));
        std::transform(stem.begin(), stem.end(), stem.begin(), [](wchar_t c) { return std::towupper(c); });
        if (stem == L"CON" || stem == L"PRN" || stem == L"AUX" || stem == L"NUL" ||
                (stem.size() == 4 && (stem.substr(0, 3) == L"COM" || stem.substr(0, 3) == L"LPT") &&
                    stem[3] >= L'1' && stem[3] <= L'9')) return false;
        begin = end + 1;
    }
    return true;
}
static std::string stamp(const BY_HANDLE_FILE_INFORMATION &info) {
    std::ostringstream text;
    text << std::hex << info.dwVolumeSerialNumber << ':'
         << ((uint64_t(info.nFileIndexHigh) << 32) | info.nFileIndexLow) << ':'
         << ((uint64_t(info.nFileSizeHigh) << 32) | info.nFileSizeLow) << ':'
         << ((uint64_t(info.ftLastWriteTime.dwHighDateTime) << 32) | info.ftLastWriteTime.dwLowDateTime);
    return text.str();
}
#endif

ArchiveReadResult ArchiveReadGuard::open(const std::wstring &root_input,
        const std::wstring &source_input, const std::string &expected_identity) {
    if (state) return {false, "already_open", 0, ""};
#ifdef _WIN32
    std::wstring root, source;
    if (!canonical_drive_path(root_input, root, true) ||
            !canonical_drive_path(source_input, source, false)) return {false, "unsafe_path", 0, ""};
    const std::wstring prefix = root.back() == L'\\' ? root : root + L'\\';
    // 明确比较批准根，不把大小写不同、点段或设备路径猜成同一个授权路径。
    if (source.size() <= prefix.size() || source.compare(0, prefix.size(), prefix) != 0)
        return {false, "outside_root", 0, ""};
    auto held = std::make_unique<State>();
    std::vector<std::wstring> ancestors{source.substr(0, 3)};
    for (size_t end = source.find(L'\\', 3); end != std::wstring::npos;
            end = source.find(L'\\', end + 1)) ancestors.push_back(source.substr(0, end));
    for (const auto &path : ancestors) {
        HANDLE handle = CreateFileW(path.c_str(), FILE_READ_ATTRIBUTES,
            FILE_SHARE_READ, nullptr, OPEN_EXISTING,
            FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
        if (handle == INVALID_HANDLE_VALUE) return {false, "ancestor_open", GetLastError(), ""};
        held->handles.push_back(handle);
        BY_HANDLE_FILE_INFORMATION info{};
        if (GetFileType(handle) != FILE_TYPE_DISK || !GetFileInformationByHandle(handle, &info))
            return {false, "ancestor_stat", GetLastError(), ""};
        if (!(info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ||
                (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT))
            return {false, "linked_ancestor", 0, ""};
    }
    HANDLE file = CreateFileW(source.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
        OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
    if (file == INVALID_HANDLE_VALUE) return {false, "source_open", GetLastError(), ""};
    held->handles.push_back(file);
    BY_HANDLE_FILE_INFORMATION info{};
    if (GetFileType(file) != FILE_TYPE_DISK || !GetFileInformationByHandle(file, &info))
        return {false, "source_stat", GetLastError(), ""};
    if (info.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT))
        return {false, "not_regular_file", 0, ""};
    if (info.nNumberOfLinks != 1) return {false, "hard_linked_file", 0, ""};
    const std::string identity = stamp(info);
    if (!expected_identity.empty() && identity != expected_identity)
        return {false, "source_replaced_or_changed", 0, ""};
    state = std::move(held);
    return {true, "opened", 0, identity};
#else
    (void)root_input; (void)source_input; (void)expected_identity;
    return {false, "unsupported_platform", 0, ""};
#endif
}
}
