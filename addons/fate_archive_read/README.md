# 受保护存档读取（Windows、macOS）

`FateArchiveReadGuard.open_read(approved_root, source, expected_identity)` 返回
`ok/code/native_error/identity`。GDScript 持有租约直到源文件读取、复制及校验完成；
`close_read()` 或对象释放后关闭句柄。接口不做路径授权、存档解析、复制、删除或写锁文件。

- Windows 只接受规范绝对盘符路径，源必须位于批准根内。
- 固定沿途目录，拒绝重解析点、硬链接、设备路径、ADS、点段。
- Windows 源读取期间不共享写入/删除。文件身份包含卷、文件号、长度、最后写入时间。
- 列档保存身份；使用档号时重新核对身份及内容哈希，持有新租约至复制结束。
- 不支持的平台、缺失扩展或共享冲突均拒绝，不退回无保护读取。
- 这是一次读取的保护，不是持久锁、跨进程写锁或断电持久性保证。

## macOS 读取与删除

macOS 从 `/` 逐级用 `openat` 打开目录，拒绝符号链接、硬链接和非普通文件。调用者传入规范绝对路径，例如临时目录使用 `/private/tmp`。`open_read` 成功时额外返回 `size`。持有租约时，通过 `read_chunk(offset, length)` 读取 `data`，每次最多 8 MiB，末尾可短读。完成后调用 `verify_read()` 再使用副本。每次读取前后都会重新核对路径和文件描述符的设备号、文件号、创建时间、长度、修改时间及状态变更时间。任何一次失败都应放弃副本并关闭租约。

`FateArchiveDelete.identify` 返回设备号、文件号和创建时间组成的身份，允许后续追加和改名。`delete_owned` 要求独占锁，在同目录创建随机私有暂存目录，以 `RENAME_EXCL` 移入、复核身份后再删除，最后确认原名不存在。复核失败时尝试无覆盖恢复，恢复或删除结果不确定时返回 `recovery_required=true`，应检查原目录下的 `.fate-delete-*`，不要盲目重试。

Darwin 的 `O_SHLOCK` 与 `O_EXLOCK` 属于协作锁。它们会阻止本扩展的读取与删除相互冲突，无法强制阻止其他不加锁的程序改写或移动文件。调用方须先关闭写入器并串行化存档操作，不应将租约解释成 Windows 的共享模式或对恶意同用户进程的防护。

## 构建

使用与 `fate_server_signals` 相同的 godot-cpp 单精度 API（批准源码提交
`714c9e2c165db2dcb7e6ea57e62a04204d3cfbfa`），调用者显式给出 SDK 路径：

```sh
scons platform=windows use_mingw=yes target=template_release arch=x86_64 godot_cpp_dir="$CPP_DIR" build_profile=build_profile.json -j2

# 在 macOS 上生成描述符引用的双架构库
scons platform=macos target=template_release arch=universal godot_cpp_dir="$CPP_DIR" build_profile=build_profile.json -j2
lipo -verify_arch arm64 x86_64 bin/libfate_archive_read.macos.template_release.universal.dylib
```

当前 DLL 使用现有 Windows GNU godot-cpp 静态库与 Zig C++ 编译链接，未重建共享 SDK。
Zig 链接时须将 `-shared` 放在 `-static` 之后，否则可能产出后缀为 DLL 的静态归档；
必须同时验证 PE / Windows loader / Godot 类注册，而不是只看编译退出码。
发行客户端和游戏服务器都需要本扩展；纯信令角色不需要。godot-cpp 许可见 `LICENSE.md`。
