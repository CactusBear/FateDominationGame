#include "archive_delete.hpp"
#include "archive_read_guard.hpp"
#include <cstdint>
#include <sstream>
#include <vector>
#ifdef _WIN32
#include <windows.h>
#endif

namespace fate {
#ifdef _WIN32
namespace {
struct Handles {
    std::vector<HANDLE> items;
    ~Handles() { for (auto it = items.rbegin(); it != items.rend(); ++it) CloseHandle(*it); }
};
ArchiveDeleteResult fail(const char *stage, unsigned long error = 0) { return {false, stage, error, "", false}; }
std::string identity_of(const BY_HANDLE_FILE_INFORMATION &info) {
    std::ostringstream text;
    text << std::hex << info.dwVolumeSerialNumber << ':'
         << ((uint64_t(info.nFileIndexHigh) << 32) | info.nFileIndexLow);
    return text.str();
}
// 逐级目录只读固定（拒绝重解析点），返回目标的规范路径。
bool pin_ancestors(const std::wstring &root_input, const std::wstring &target_input,
        std::wstring &target, Handles &held, ArchiveDeleteResult &error) {
    std::wstring root;
    if (!canonical_drive_path(root_input, root, true) || !canonical_drive_path(target_input, target, false)) {
        error = fail("unsafe_path"); return false;
    }
    const std::wstring prefix = root.back() == L'\\' ? root : root + L'\\';
    if (target.size() <= prefix.size() || target.compare(0, prefix.size(), prefix) != 0) {
        error = fail("outside_root"); return false;
    }
    std::vector<std::wstring> ancestors{target.substr(0, 3)};
    for (size_t end = target.find(L'\\', 3); end != std::wstring::npos; end = target.find(L'\\', end + 1))
        ancestors.push_back(target.substr(0, end));
    for (const auto &path : ancestors) {
        HANDLE handle = CreateFileW(path.c_str(), FILE_READ_ATTRIBUTES, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
            FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
        if (handle == INVALID_HANDLE_VALUE) { error = fail("ancestor_open", GetLastError()); return false; }
        held.items.push_back(handle);
        BY_HANDLE_FILE_INFORMATION info{};
        if (GetFileType(handle) != FILE_TYPE_DISK || !GetFileInformationByHandle(handle, &info)) {
            error = fail("ancestor_stat", GetLastError()); return false;
        }
        if (!(info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) || (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)) {
            error = fail("linked_ancestor"); return false;
        }
    }
    return true;
}
}
#endif

ArchiveDeleteResult identify_archive(const std::wstring &root, const std::wstring &target) {
#ifdef _WIN32
    Handles held; std::wstring path; ArchiveDeleteResult error;
    if (!pin_ancestors(root, target, path, held, error)) return error;
    // 仅请求属性访问：不与记录器的写入句柄争用，也不影响其继续写。
    HANDLE file = CreateFileW(path.c_str(), FILE_READ_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (file == INVALID_HANDLE_VALUE) return fail("target_open", GetLastError());
    held.items.push_back(file);
    BY_HANDLE_FILE_INFORMATION info{};
    if (GetFileType(file) != FILE_TYPE_DISK || !GetFileInformationByHandle(file, &info)) return fail("target_stat", GetLastError());
    if (info.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) return fail("not_regular_file");
    if (info.nNumberOfLinks != 1) return fail("hard_linked_file");
    return {true, "identified", 0, identity_of(info), false};
#else
    (void)root; (void)target;
    return {false, "unsupported_platform", 0, "", false};
#endif
}

ArchiveDeleteResult delete_archive(const std::wstring &root, const std::wstring &target,
        const std::string &expected_identity) {
#ifdef _WIN32
    if (expected_identity.empty()) return fail("missing_identity");
    Handles held; std::wstring path; ArchiveDeleteResult error;
    if (!pin_ancestors(root, target, path, held, error)) return error;
    // 不共享任何访问：任何仍打开该文件的进程（含记录器）都会使这里失败，这就是“无人占用”的证明。
    HANDLE file = CreateFileW(path.c_str(), GENERIC_READ | DELETE, 0, nullptr, OPEN_EXISTING,
        FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (file == INVALID_HANDLE_VALUE) return fail("exclusive_open", GetLastError());
    BY_HANDLE_FILE_INFORMATION info{};
    if (GetFileType(file) != FILE_TYPE_DISK || !GetFileInformationByHandle(file, &info)) {
        auto result = fail("target_stat", GetLastError()); CloseHandle(file); return result;
    }
    if ((info.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) || info.nNumberOfLinks != 1) {
        CloseHandle(file); return fail("not_plain_single_link_file");
    }
    const std::string identity = identity_of(info);
    if (identity != expected_identity) { CloseHandle(file); return fail("identity_changed"); }
    // 普通删除标记（非 POSIX 语义）：存在映射或文件系统不支持时拒绝，不静默重试。
    FILE_DISPOSITION_INFO disposition{}; disposition.DeleteFile = TRUE;
    if (!SetFileInformationByHandle(file, FileDispositionInfo, &disposition, sizeof(disposition))) {
        auto result = fail("handle_delete", GetLastError()); CloseHandle(file); return result;
    }
    if (!CloseHandle(file)) { auto r = fail("delete_close_unconfirmed", GetLastError()); r.recovery_required = true; return r; }
    // 目录钉住期间读回：目标必须已不存在。
    HANDLE readback = CreateFileW(path.c_str(), FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING,
        FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (readback != INVALID_HANDLE_VALUE) { CloseHandle(readback); auto r = fail("delete_readback_exists"); r.recovery_required = true; return r; }
    const DWORD last = GetLastError();
    if (last != ERROR_FILE_NOT_FOUND) { auto r = fail("delete_readback_unconfirmed", last); r.recovery_required = true; return r; }
    return {true, "deleted_absence_confirmed", 0, identity, false};
#else
    (void)root; (void)target; (void)expected_identity;
    return {false, "unsupported_platform", 0, "", false};
#endif
}
}
