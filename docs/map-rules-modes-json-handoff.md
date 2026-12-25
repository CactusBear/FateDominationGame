# 地图、规则与对局模式 JSON 数据化交接

更新于 2026-12-25。分支 `master`，最后一个功能提交 `f58e798`。**已完成 01–33，共 33/40。按用户要求在第 33 单后停止。34–40 未实施，等用户明确要求继续。** 本文件更新替代 12 月 23 日停在第 14 单的旧进度。工作流仍为 `implement`，不要将整项计划标为 `done`。

[实施计划](map-rules-modes-json-plan.md) · [规格](../.scratch/map-rules-modes-json/spec.md) · [决策](../.scratch/map-rules-modes-json/decisions.md) · [任务目录](../.scratch/map-rules-modes-json/issues/) · [术语表](../GLOSSARY.md) · [仓库约定](../AGENTS.md)

## 1. 进度与证据

| 阶段 | 完成范围 | 结果与记录 |
|---|---|---|
| P0 | 已完成 | [审计清单](data-audit/README.md)、[种子 1223 基线](data-audit/baseline.md) |
| P1 | 01–04 | [新局隔离、身份和内容清单](data-audit/p1-delivery.md) |
| P2 | 05–09 | [冬木地图、原卡与兼容引用](data-audit/p2-delivery.md) |
| P3 | 10–15 | [分支、手动与自动选路、AI、限步环路和回放](data-audit/p3-delivery.md)，15 已在 `9bb2d4a` 完成 |
| P4 | 16–20 | [资源、发牌、日程、计分和决胜](data-audit/p4-delivery.md)，阶段末 `76ddf2c` |
| P5 | 21–26 | [阶段、分支、循环、待选、续行、回放与操作节点补验](data-audit/p5-delivery.md)，`607befc`、`451670f` |
| P6 | 27–31 | [组合、本地、房主改选、专服分发与恢复](data-audit/p6-delivery.md)，`314f4ed`、`69605b1`、`aeaa6c0`、`241ae95`、`a9fa6e4` |
| P7 | 32–33 | [战区席位及连线图形编辑](data-audit/p7-delivery.md)，`1f26ddc`、`f58e798` |
| P7、P8 后续 | 34–40 | 尚未实施。34 是阶段操作编辑，35–37 为流程、模式及打包，38–40 为样例、客户端及发布验收。 |

本次接手时仓库实际已提交到 27，28 有未提交实现。核查后修复了选路参数未入局 `fefca19`、跳过和重入战斗时复用旧结果 `358fbe2`、选人脚本未登记 `96fa114`、卡池未进入清单 `4ac43bc`、嵌套循环计数未复位 `694ff2f`。后续按任务单分别提交。不要重复实施 15–33。

## 2. 当前可用的地图编辑器

在 [JSON 编辑器场景](../json_maker/json_maker.tscn) 顶部点「地图编辑」。新建时填写地图标识、名称，添加战区和席位。战区标识改名时同步迁移连线，临时重名不修改其他边。保存文件名须为地图标识加 `.json`。切回卡牌可保留当前地图草稿。

- [地图页](../json_maker/ui/map_editor.gd) 管新建、打开、校验、保存与页面切换。[公共表单](../json_maker/ui/definition_form.gd) 提供控件，[字段模板](../json_maker/core/schema_registry.gd) 提供空白对象。复用 [JsonMaker](../json_maker/json_maker.gd) 和 [导出器](../json_maker/core/export_packager.gd)。
- [连线面板](../json_maker/ui/map_links.gd) 与 [画布](../json_maker/ui/map_graph_canvas.gd) 支持点起点再点终点、双向独立边、平行边、自环、修改端点、指定按步首选及删除。拖动位置仅本次显示有效，未写入地图 JSON。高密度图的价格标签仍可能重叠。
- 未指定 `cost` 时继承离开费用，显式 `0` 为免费。预览复用 [路线预览](../scripts/match/route_preview.gd) 与 [选路算法](../scripts/system/move_route.gd)，只计算地图基础费用。步数为 0 表示禁重复，正数允许限步绕圈。相同起终点排除原地零步。预览不模拟角色折扣、临时封锁和占位，预览限步不改变正式规则。
- [地图校验器](../scripts/system/map_definition.gd) 输出错误字段路径。重复边标识、悬空目标等可定位并修改，无法安全形成表单的结构或类型错误会拒绝载入。未通过校验不得覆盖原文件。

**验证**　Godot 4.7.2 Windows，无头和 1440×810 Vulkan 窗口分别通过第 32 单 19 项、第 33 单 16 项。整页测试驱动控件信号，画布另测真实 Viewport 指针事件。复现方法和字段值见 [P7 验收](data-audit/p7-delivery.md)。同一目标两条路线费用 5 和 3，回到出发区限两步最低 5、限三步最低 3。原版冬木另存前后对象等价。截图仅保留在本机工作区，未纳入 Git，见 [连线图](../.scratch/map-rules-modes-json/33-links.png)、[路线预览](../.scratch/map-rules-modes-json/33-preview.png)、[错误定位](../.scratch/map-rules-modes-json/33-repair.png)。

## 3. 下次经用户授权后从第 34 单接手

先查 `git status --short`、`git log -5 --oneline` 和 `flow_stage(action="resume", feature="map-rules-modes-json")`，再核对 `status`。读取 [34 · 图形编辑阶段操作](../.scratch/map-rules-modes-json/issues/34-actions.md) 以及计划第 4 节与 T6。验收要求为新建阶段、配置动作和参数、导入导出后顺序一致。以下为已有接口索引，不表示后续已实施。

- [标准规则数据](../data/rulesets/standard.json)、[初始资源](../scripts/system/global/initial_match_resources.gd)、[阶段定义](../scripts/system/global/match_phase_definition.gd)、[流程定义](../scripts/system/global/match_phase_flow.gd)、[推进逻辑](../scripts/system/global/match_phase_advance.gd)。阶段显示名与行为分离，保持数组顺序。操作节点现支持 `edit_score`、`edit_magic` 和 `draw_card_from_pl_deck_to_hand`，目标与参数见 [P5 补验](data-audit/p5-delivery.md)。不要开放任意脚本加载。
- [模式解析](../scripts/system/match_mode_definition.gd) 校验地图、规则、选人、卡池、人数和决胜战区。[存档头](../scripts/match/match_archive_header.gd) 记录选择，回放、恢复复用档内资源。改选失败保留上次批准设置，专服按清单摘要保留固定副本。不要从当前机器默认目录猜旧局模式。
- 后续按 [35](../.scratch/map-rules-modes-json/issues/35-flow-ui.md)、[36](../.scratch/map-rules-modes-json/issues/36-mode-ui.md)、[37](../.scratch/map-rules-modes-json/issues/37-package.md)、[38](../.scratch/map-rules-modes-json/issues/38-examples.md)、[39](../.scratch/map-rules-modes-json/issues/39-client.md)、[40](../.scratch/map-rules-modes-json/issues/40-release.md) 逐单验收。图形制作 D、导出回读、全量原卡回归、真实跨机与发行包不能用现有局部检查代替。

## 4. 环境与注意事项

- 测试用临时 `Node` 挂 `.tscn`，隔离 APPDATA。裸 `--script` 可能缺少 autoload。结束后清理本次测试与子进程。项目没有常驻测试库。以下路径为示意，需先创建自己的临时场景。

```powershell
$env:APPDATA = (Resolve-Path '.scratch/tmpXX').Path
& 'D:\Godot4\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe' --headless --path . --quit-after 500 res://.scratch/tmpXX/test.tscn
```

- 保存前等 `save_ready()`。测试中不要编辑正在用于回放验证的规则脚本，指纹变化会使刚录制的存档被拒绝。T1 最近复跑摘要为 11 回合、165 步、34 个效果，未在最终版本重新逐字段比对全部 166 条记录。
- 专服已在同机真实独立进程验证空缓存、同名异版、损坏拒绝和大厅重启。战斗中断恢复经独立入口测试。尚未完成跨机断电测试、完整 P2P、旧版本二进制迁移或发布包验收。旧档保留既有准入限制。
- 本工作区还有教学引导、战板、卡片缩放和布局等并行改动，另有其他 `.scratch/` 目录、历史 `tmp11`、本计划流程时间戳和本机截图。按文件精确提交，不要全量暂存、重置或清理别人修改。`python tools/check_layer_deps.py` 曾报告既有 `server/scripts/server_bootstrap.gd:11` 引用制卡场景，未在本计划处理。
- 保留 Git LFS 与文件大小钩子。Windows 的 `python3` 可能指向 WindowsApps 占位程序，提交进程可临时前置真实 Python 路径并排除 WindowsApps。按暂存改动运行 `python tools/hooks/check_file_size.py`，历史超限文件不能变大。新增脚本的 `.uid` 若由编辑器生成，随对应脚本处理。
- 将来的人测或发布包只输出到仓库外 `E:\Projects\Godot\export`，遵守 [AGENTS.md](../AGENTS.md) 的 Windows 权限和专服一体版组装要求。本轮未导出发行包。
