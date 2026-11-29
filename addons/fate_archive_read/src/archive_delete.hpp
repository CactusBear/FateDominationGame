#pragma once
#include <string>

namespace fate {
struct ArchiveDeleteResult {
    bool ok = false;
    std::string stage;
    unsigned long native_error = 0;
    std::string identity;
    bool recovery_required = false; // 已提交删除但读回未能确认
};

// 只做两件事：登记单个存档文件的身份（卷+文件号），以及在调用方确认写入已关闭后，
// 按同一身份独占删除这一个文件。不枚举目录，不判断授权，不创建锁文件；
// 不支持平台、身份不符、被占用一律拒绝，绝不退回普通删除。
ArchiveDeleteResult identify_archive(const std::wstring &root, const std::wstring &target);
ArchiveDeleteResult delete_archive(const std::wstring &root, const std::wstring &target,
                                   const std::string &expected_identity);
}
