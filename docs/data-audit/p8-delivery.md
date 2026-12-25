# P8 样例回归与发布验收

## 2026-12-25 实现复查

基于 `1e45b72`，使用 Windows Godot 4.7.2、隔离 APPDATA 和临时 `--headless --path .` 场景。三组分别通过 54、14、18 次断言，包含重复的基础检查。复查修正了 [P7 的内容包结论](p7-delivery.md)，当时导出的四份 JSON 单独解压后缺少选人卡牌，不能独立通过预检。

|复现输入|修复后结果|
|---|---|
|同进程四人局，种子 1223，模拟及保护各 60 秒，按 A、B、C、D、A 运行|依次结束于 11 轮 165 步、11 轮 170 步、3 轮 157 步、3 轮 154 步、11 轮 165 步。两次 A 均触发 34 个效果名，本次比较摘要。|
|A 到 B 有 17 条平行边 a00 至 a16，费用从 16 递减到 0，B 到 C 零费，起点折扣 16|原先到 C 错选 a01。不限步、限 2 步和限 3 步均选 a00，限 1 步不可达。工房改为 atelier 并保留兼容名，仍享有起点折扣。|
|循环体为无玩家窗口的简报阶段，循环 5 次，步数保护为 2|原先 5 圈都未暂停。现第 1 圈后暂停，逐次继续可进入前哨。关闭保护后另跑 4096 圈，正常进入前哨。|
|自循环 509 次后给所有存活玩家各加 2 战果，四人局保护为 512 步|发完第 2 人时暂停。原先两种保存都报缺少暂停检查点。现权威保存、保留副本和退出前读回检查通过，重新打开工作档后从目标下标 2 继续，四人最终战果均为 2。|
|复制同 ID 的地图、规则、模式到不同文件名，或使用非法地图标识、空规则名、缺失攻击牌、未提供的指定令咒|预检拒绝。回放字段检查拒绝未知选路方式。仅含原版图和规则及唯一选人声明的旧档内容可通过恢复校验，同一份内容不能用于缺失模式文件的新局。|
|在模式编辑器导出 D 到 ZIP，仅解压此包到空目录|73 份 JSON 与 136 张图片逐字节一致，通过专服清单构建和文件校验。以该目录为内容根模拟 D，3 轮 154 步结束。再用同 ID 的四御主限定卡池导出，选人界面只列四名，磁盘同名模式未改写，单卡 ZIP 回归通过。|

本次未重跑真实跨机联机、专服进程重启和发行包导出。旧档覆盖固定内容和身份准入，实际权威续局使用本版生成的存档。引擎报告系统根证书库读取失败，未测试网络证书。

## 40 专服组装与联机恢复验收

2026-12-25，基线 `9dda66b`。在仓库外 `E:\Projects\Godot\export\export-20261225-41e7236\` 完成 Windows 专用服务端导出与一体版组装，并执行实机联机与重启恢复验收：

- **仓外导出与一体版组装**：
  - 使用 Godot 4.7.2 release 导出 `FateServer Windows` 裸包，复制完整 `data/`（215 文件）与 `server/config/server.cfg` 打成标准裸 ZIP（SHA256 `93eb6c159a55c41b07953de28843977db32f1b3f0e4eeb1d7bff25666d78c22b`）。
  - 执行 `python server/manager/assemble.py` 生成一体版 `FateServer-Windows-integrated.zip` 并解压至 `E:\Projects\Godot\export\export-20261225-41e7236\server\`，产物包含 WinForms 管理窗口 `FateServer.exe`、命令行入口 `FateServer.console.exe`、Godot 内核 `FateServer.bin`、`FateServer.pck`、三枚原生 DLL、`data/`、`server.cfg` 与 `Windows服务端使用指南.md`。
  - `icacls` 核查导出目录及 `FateServer.exe`、`FateServer.console.exe`、`FateServer.bin` 均无 `Low Mandatory Level`。
- **一体版实机检查**：
  - 直接启动 `FateServer.exe`（无参数），管理窗口正常弹出（标题 `Fate Domination · 本机服务端`）并可正常关闭（退出码 `0`）。
  - 使用 `FateServer.console.exe --headless -- --server-gateway --config <cfg>` 独立启动网关，控制台通道 `status` 返回全部 4 项原生能力就绪（`FateAtomicFileReplace`、`FateCollectionIdentity`、`FateProcessOwner`、`FateServerSignals`），`rooms` 与 `stop` 均正常响应并输出 `SERVER_STOP_COMPLETE`。
- **空缓存非默认联机局与重启恢复（23/23 + 8/8 通过）**：
  - 独立网关进程以导出目录 `server/data` 为权威数据根，房主与空缓存客机（`local_roots = []`）经 ENet 与密钥认证接入，房主将房间切换至非默认样例 D（`harbor_short`），提交 `server_data_prepare` 经独立校验子进程通过后 `server_data_commit` 批准 214 文件清单。
  - 空缓存客机与房主经 `RoomDataSync` 全量拉取 214 文件并本地安装（核验 `harbor_short.json`、`harbor_loop.json`、`short_loop.json`），完成 `data_ack`、双方准备、掷骰决序、顺位选主、从者召唤并进入对局，两端战板视图均同步为 5 战区 / 3 轮；房间目录持久化 `recovery.json`、`approved/` 固定副本与 `.fatesave` 存档。
  - 通过控制台 `stop` 正常停服（`SERVER_STOP_COMPLETE`）后重启网关，`SERVER_ROOM_DISCOVERY` 自动发现已登记房间；房主与空缓存客机携带原密钥与恢复凭据重连，专服按 `approved/` 固定副本拉起房间子进程并恢复存档，双方再次空缓存同步清单（`rev=2`）并发送 `ready` 通过恢复屏障，房间自动回到 `playing`，两端视图均恢复为 5 战区 / 3 轮。

## 39 客户端仓外导出与实机验收

2026-12-25，基线 `41e7236`。使用 Godot 4.7.2 release 导出 Windows 客户端到仓库外 `E:\Projects\Godot\export\export-20261225-41e7236\client\`，并经 `tools/copy_data_after_export.py` 完整复制 215 个数据文件（含 4 组对局模式与全量卡牌素材）。`icacls` 核查导出目录与 `FateDomination.exe` 均无 `Low Mandatory Level`。

- **独立包体实机启动**：在隔离 APPDATA 下启动 `FateDomination.exe --quit-after 120`，正常启动并以退出码 `0` 结束，确认在 `APPDATA\FateDomination\` 正常写入 `game_data`、`logs`、`shader_cache` 与 `vulkan`。
- **Vulkan 1440×810 实机验收（8/8 通过）**：
  - 导出包体 `data/` 识别全部 4 个模式（`standard`、`harbor_standard`、`fuyuki_short`、`harbor_short`）且预检全通。
  - 主场景 `opening_background.tscn` 在 Vulkan 窗口渲染无报错；教程适用范围守卫仅对原版开放，非默认样例 D 明确隔离。
  - 样例 D 本地录制权威局（种子 1223）由 AI 推进 190 步完整结束，等待 `save_ready()` 落盘后由 `ReplayPlayback` 重新打开（共 87 步），准确恢复 5 战区 / 3 轮 / 限步 3 且前进与回退正常。

## 38 四组样例与 T1–T4 回归

2026-12-25，基线 `af97948`。交付三套可玩非默认样例（与既有原版组成 A–D）及格式与兼容说明 [格式与兼容说明](../map-rules-modes-format.md)：

- **A 原版**：`standard`（`fuyuki` × `standard`）
- **B 换图**：`harbor_standard`（`harbor_loop` × `standard`），保留原版 4 兼容区（`魔术工房`/`深山町`/`新都`/`侦察`）并新增第 5 区 `bell_tower`（钟楼），含同费双路径、双向独立边和零费回环
- **C 换规则**：`fuyuki_short`（`fuyuki` × `short_loop`），3 轮短局、自定义阶段 `briefing`（关闭逐人窗口）、`round >= 2` 条件分支、2 次循环操作 `edit_score +1`、等待玩家选择 `ask_route`
- **D 完整组合**：`harbor_short`（`harbor_loop` × `short_loop`），显式开放 `route_max_steps = 3` 有限绕圈

Godot 4.7.2 Windows，隔离 APPDATA，无头回归 20/20 项全部通过：

- **T1 原版对照**：`RuleRandomSimulation` 四人种子 1223，A 完成 11 轮、165 步、34 个效果，与 P0 基线完全一致。
- **T2 隔离与兼容**：A/B/C/D 全部通过 `MatchModeDefinition.resolve_snapshot` 跨文件与全量原版卡牌预检；同进程依次实跑 A → B → C → D → A，B 完整结束（11 轮/170 步）、C 完整结束（3 轮/157 步，触发 `ask_player_option` 与 `edit_score`）、D 完整结束（3 轮/154 步），回到 A 仍逐项复现 11 轮、165 步、34 效果，无跨局残留。
- **T3 路线**：`harbor_loop` 验证同费双路径（最低费用 3）、双向独立定价（2 vs 1）、零费回环（`scout -> bell_tower -> magic_workshop` 费用 0）、禁重复不可达与限 2 步环路最低费用 2。
- **T4 流程**：`short_loop` 验证第 1 轮走 `if_false`、第 2 轮走 `if_true` 执行 2 次循环操作后退出、停在等待选择 `ask_route`、规则预算耗尽暂停于 `loop_bonus` 及恢复后准确进入 `op_score`。
