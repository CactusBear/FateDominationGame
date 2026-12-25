# P8 样例回归与发布验收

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
