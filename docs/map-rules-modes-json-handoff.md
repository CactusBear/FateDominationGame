# 地图、规则与对局模式 JSON 数据化交接与完结记录

更新于 2026-12-25。分支 `master`。**全部 40 张任务单（01–40）已实施、验收并提交完毕。** 工作流已推进至 `done`。

[实施计划](map-rules-modes-json-plan.md) · [规格](../.scratch/map-rules-modes-json/spec.md) · [决策](../.scratch/map-rules-modes-json/decisions.md) · [任务目录](../.scratch/map-rules-modes-json/issues/) · [格式与兼容说明](map-rules-modes-format.md) · [术语表](../GLOSSARY.md) · [仓库约定](../AGENTS.md)

## 1. 全量交付进度（40 / 40）

| 阶段 | 完成范围 | 结果与记录 |
|---|---|---|
| P0 | 已完成 | [审计清单](data-audit/README.md)、[种子 1223 基线](data-audit/baseline.md) |
| P1 | 01–04 | [新局隔离、身份和内容清单](data-audit/p1-delivery.md) |
| P2 | 05–09 | [冬木地图、原卡与兼容引用](data-audit/p2-delivery.md) |
| P3 | 10–15 | [分支、手动与自动选路、AI、限步环路和回放](data-audit/p3-delivery.md) |
| P4 | 16–20 | [资源、发牌、日程、计分和决胜](data-audit/p4-delivery.md) |
| P5 | 21–26 | [阶段、分支、循环、待选、续行、回放与操作节点补验](data-audit/p5-delivery.md) |
| P6 | 27–31 | [组合、本地、房主改选、专服分发与恢复](data-audit/p6-delivery.md) |
| P7 | 32–37 | [地图/规则/流程/模式图形编辑与内容包往返](data-audit/p7-delivery.md)，`1f26ddc`、`f58e798`、`36f94c0`、`cdad8d6`、`16da66f`、`af97948` |
| P8 | 38–40 | [四组样例回归、仓外客户端与专服一体版联机恢复验收](data-audit/p8-delivery.md)，`41e7236`、`9dda66b` 及第 40 单完结提交 |

## 2. 已交付的可玩样例与图形制作工具

- **图形编辑器**（`json_maker/json_maker.tscn` 顶部入口）：
  - **地图编辑**（`map_editor.gd` / `map_links.gd` / `map_graph_canvas.gd`）：战区与席位、有向边/双向边/自环/平行边、单独定价与路线预览、错误定位。
  - **规则编辑**（`ruleset_editor.gd` / `ruleset_phases_panel.gd` / `ruleset_params_panel.gd` / `ruleset_flow_panel.gd` / `ruleset_flow_canvas.gd`）：阶段与阶段后动作、开局资源/选路/日程/计分参数、无手写 JSON 流程编排（条件分支、有限循环、操作、等待选择、结束及断线/回路定位修复）。
  - **模式编辑**（`mode_editor.gd`）：依赖选择、战区角色绑定、部署与选人容量实时核验、缺失依赖定位与内容包 ZIP 导出。
- **四组可玩样例**（[格式与兼容说明](map-rules-modes-format.md)）：
  - A 原版：`data/game_modes/standard.json`（`fuyuki` × `standard`）
  - B 换图：`data/game_modes/harbor_standard.json`（`harbor_loop` × `standard`）
  - C 换规则：`data/game_modes/fuyuki_short.json`（`fuyuki` × `short_loop`）
  - D 完整组合：`data/game_modes/harbor_short.json`（`harbor_loop` × `short_loop`，开放 `route_max_steps = 3` 有限绕圈）
- **仓外导出包体**（均位于 `E:\Projects\Godot\export\export-20261225-41e7236\`，已核查无 `Low Mandatory Level`）：
  - Windows 客户端：`client\FateDomination.exe` + `client\data\`（215 文件）
  - Windows 专服一体版：`server\FateServer.exe`（管理窗口）、`server\FateServer.console.exe`（控制台入口）、`server\FateServer.bin`（内核）、`server\data\`、`server\server.cfg`、`server\Windows服务端使用指南.md` 与 `FateServer-Windows-integrated.zip`

## 3. 已知边界与并行工作区说明

- 工作区中保留的其他未提交修改（`scripts/game_scene/battle_board_v2.gd`、`scripts/game_scene/tutorial/*`、`.scratch/` 其余目录及本机验收截图）属于并行任务或本机缓存，未纳入本计划提交。
- 实机联机验证在同机独立进程（网关 + 房间子进程 + 双客户端）完成；跨物理机公网/NAT 联机与旧版本二进制迁移按规格不在首版自动化验收范围内。
