# 受保护存档读取（Windows）

`FateArchiveReadGuard.open_read(approved_root, source, expected_identity)` 返回
`ok/code/native_error/identity`。GDScript 持有租约直到源文件读取、复制及校验完成；
`close_read()` 或对象释放后关闭句柄。接口不做路径授权、存档解析、复制、删除或写锁文件。

- 只接受规范绝对盘符路径，源必须位于批准根内。
- 固定沿途目录，拒绝重解析点、硬链接、设备路径、ADS、点段。
- 源读取期间不共享写入/删除；文件身份包含卷、文件号、长度、最后写入时间。
- 列档保存身份；使用档号时重新核对身份及内容哈希，持有新租约至复制结束。
- 不支持的平台、缺失扩展或共享冲突均拒绝，不退回无保护读取。
- 这是一次读取的保护，不是持久锁、跨进程写锁或断电持久性保证。

## 构建

使用与 `fate_server_signals` 相同的 godot-cpp 单精度 API（批准源码提交
`714c9e2c165db2dcb7e6ea57e62a04204d3cfbfa`），调用者显式给出 SDK 路径：

```sh
scons platform=windows use_mingw=yes target=template_release arch=x86_64 godot_cpp_dir="$CPP_DIR" build_profile=build_profile.json -j2
```

当前 DLL 使用现有 Windows GNU godot-cpp 静态库与 Zig C++ 编译链接，未重建共享 SDK。
Zig 链接时须将 `-shared` 放在 `-static` 之后，否则可能产出后缀为 DLL 的静态归档；
必须同时验证 PE / Windows loader / Godot 类注册，而不是只看编译退出码。
发行客户端和游戏服务器都需要本扩展；纯信令角色不需要。godot-cpp 许可见 `LICENSE.md`。
