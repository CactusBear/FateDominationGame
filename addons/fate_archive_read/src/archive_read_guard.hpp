#pragma once
#include <memory>
#include <string>

namespace fate {
#ifdef _WIN32
// 读取租约与删除共用的路径规范化：只接受盘符绝对路径，拒绝点段、设备名与非法字符。
bool canonical_drive_path(const std::wstring &input, std::wstring &output, bool root);
#endif
struct ArchiveReadResult {
    bool ok = false;
    std::string code;
    unsigned long native_error = 0;
    std::string identity;
};

// 只读租约：存活期间禁止源文件写入/替换，并固定每级目录名称。
// 不创建锁文件，不占用整局写入锁，不负责复制、解码、授权或删除。
class ArchiveReadGuard {
public:
    ArchiveReadGuard();
    ~ArchiveReadGuard();
    ArchiveReadGuard(const ArchiveReadGuard &) = delete;
    ArchiveReadGuard &operator=(const ArchiveReadGuard &) = delete;
    ArchiveReadResult open(const std::wstring &root, const std::wstring &source,
                           const std::string &expected_identity);
    void close();
private:
    struct State;
    std::unique_ptr<State> state;
};
}
