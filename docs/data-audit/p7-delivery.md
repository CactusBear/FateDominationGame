# P7 图形制作与导出验收

## 37 内容包导出与往返

2026-12-25，基线 `16da66f`。在模式编辑页新增「导出内容包…」按钮（`mode_editor.gd:export_pack_zip`），校验通过后复用 `JsonMakerExportPackager.zip_files` 一键将所选模式的地图、规则集、对局模式、选人声明及非全量卡池按相对路径打包为可分发 ZIP；同步加固 `export_packager.gd:zip_files` 的 Windows 反斜杠路径归一化。

Godot 4.7.2 Windows，隔离 APPDATA，临时场景加载 `res://json_maker/json_maker.tscn`。无头与 1440×810 Vulkan 窗口各 10 项全通：在独立空白目录纯界面从零制作样例 D（5 区分支环形图 `harbor_loop` 含原版 4 兼容区与零费回环 × 3 轮短局限步 3 绕圈含条件/循环/操作/等待选择的规则 `short_loop` × 非默认模式 `sample_d`），导出 `sample_d_pack.zip` 并解压到全新目录重新打开三类编辑器，ID、战区席位、零费连线、限步、流程拓扑、模式引用与跨文件预检 100% 往返一致；同时回归原卡牌列表加载、校验、保存与 ZIP 导出全部通过。

## 36 图形组装对局模式

2026-12-25，基线 `cdad8d6`。在 JSON 编辑器顶部新增「模式编辑」入口（`mode_editor.gd`），支持切换内容根目录与刷新依赖扫描，图形化选择地图、规则集、选人方式、卡池及人数上下限，按所选地图动态绑定 `area_roles`（含快捷绑定 `tiebreak` 决胜战区与自定义角色）。右侧「依赖与容量核验」实时展示各项存在状态、可部署席位容量及 `MatchModeDefinition.resolve` 同源跨文件预检结论；打开含缺失依赖或容量超限的模式时自动在下拉框和诊断区标出缺失项，允许界面直接修复后保存，校验失败不覆盖原文件。

Godot 4.7.2 Windows，隔离 APPDATA，临时场景加载 `res://json_maker/json_maker.tscn`。无头 9 项、1440×810 Vulkan 窗口 10 项全通：新建 `custom_duel` 绑定 `fuyuki`/`standard`/`unique_master_class_pool`/`all` 及 `tiebreak=shinto`，保存重开一致；人数上限 99 触发卡池选人容量不足报错且原文件字节不变；原版 `data/game_modes/standard.json` 另存对象完全等价；导入缺失 `missing_map`/`ghost_area` 的模式后清晰标出缺失并在界面重选修复通过。截图保存在 `.scratch/map-rules-modes-json/36-mode-editor.png`。

## 35 图形编排流程

2026-12-25，基线 `36f94c0`。在规则编辑页新增「流程编排」标签（`ruleset_flow_panel.gd` + `ruleset_flow_canvas.gd`），支持由阶段一键生成初始流程链、关闭流程、指定入口节点，以及图形化添加/删除/改名 6 类节点（`stage`、`operation`、`condition`、`loop`、`choice`、`end`）并配置所有分支/循环/选项连线与参数。`MatchPhaseFlow.prepare` 返回结构化 `node_id`，校验失败或打开含可修复断线的规则集时自动切入流程页并选中高亮异常节点，无界回路与断线均可直接在界面定位修复。

Godot 4.7.2 Windows，隔离 APPDATA，临时场景加载 `res://json_maker/json_maker.tscn`。无头 9 项、1440×810 Vulkan 窗口 10 项全部通过：无手写 JSON 完成条件分支、2 次循环、操作节点改名连线迁移与双选项等待选择；故意断开选项去向后校验及重新导入均自动定位高亮 `ask_branch`，界面重新连线后保存通过；无界回路被拒并高亮节点；重新导入 `flow_demo.json` 语义完全往返。截图保存在 `.scratch/map-rules-modes-json/35-flow-editor.png`。

## 34 图形编辑阶段与操作

2026-12-25，基线 `cb3493f`。在 JSON 编辑器顶部新增「规则编辑」入口。左栏维护阶段数组顺序（添加、上移、下移、删除），中栏配置显示名称、阶段标识（防重名保护并同步流程引用）、开始/进行/结束时点下拉及行为开关（`reveal_events`、`resolve_battle`、`player_window`），右栏配置阶段后操作动作（`edit_score`、`edit_magic`、`draw_card_from_pl_deck_to_hand`）、目标玩家及整数变化量（抽牌自动省略 `amount`）。「参数与日程」页图形化编辑初始资源、发牌与重洗、选路策略、总轮数、战斗计分、决胜战区、事件放置与高潮/淘汰日程。校验统一委托 `InitialMatchResources.validate_definition`，文件名须为 `<id>.json`，校验失败不覆盖原文件。

Godot 4.7.2 Windows，隔离 APPDATA，临时场景加载 `res://json_maker/json_maker.tscn`。无头 15 项、1440×810 Vulkan 窗口 16 项均通过。从空白创建 `custom_actions`（3 阶段排序 + 3 动作含抽牌省略 `amount` + 聚焦 SpinBox 直接保存），导入后阶段与动作顺序、参数和基础配置完全一致。原版 `standard.json` 另存前后 JSON 对象完全等价；含循环的复杂流程自动切入安全编辑模式，修改操作参数不破坏原有连线拓扑。截图保存在 `.scratch/map-rules-modes-json/34-ruleset-actions.png`。

## 33 图形绘制连线与预览

2026-12-25，基线 `1f26ddc`。在地图编辑页切到「绘制连线」，依次点击起点和终点。勾选「同时添加反向边」会生成两个独立方向。选中箭头、价格或列表项可更改端点、标识、费用与按步移动首选。关闭单独定价时继承出发战区费用。拖动只改变本次画布布局，不写入地图定义。

Godot 4.7.2 Windows，隔离 APPDATA，临时场景加载正式编辑器。通过控件信号构造工房、旧码头、灯塔、钟楼，离开费用分别为 2、3、1、1。工房与旧码头双向，旧码头到灯塔，工房经钟楼到灯塔，灯塔到工房覆盖为 0。预览仅计算静态地图费用，不使用角色折扣、实际占位或实时封锁。

- 工房到灯塔经旧码头为 5，经钟楼为 3。可逐段选择、撤销、重选。起终点同为工房时，禁重复不可达，限两步最低 5，限三步最低 3。初版误将零步视为最低 0，复测已排除。
- 重复边标识定位且不覆盖原文件。导入第三条边目标为 `missing` 的文件，定位到该边，重新选择灯塔后校验通过。结构或字段类型无法安全编辑时保留旧文档并报告路径。
- 1440×810 Vulkan 窗口和无头场景各 16 项通过。独立画布另以 Viewport 指针输入验证悬停、箭头与价格点击、平行边、自环、拖动和 16 节点扩展。密集图的价格标签仍可能重叠。截图在 `.scratch/map-rules-modes-json/33-links.png`、`33-preview.png`、`33-repair.png`。

## 32 战区与席位

2026-12-25，基线 `a9fa6e4`。在 JSON 编辑器顶部选择「地图编辑」。左栏添加战区、调整顺序，中栏设置标识、名称、兼容名、魔力来源、战果、离开费用和资格，右栏添加席位、排序、调整容量、魔力、地利与资格。文件名须与地图标识对应。新建和打开会提示放弃未保存修改，返回卡牌编辑保留地图草稿。

使用隔离 APPDATA，Godot 4.7.2 Windows，临时 Node 场景加载 `res://json_maker/json_maker.tscn`。分别以 `--headless --path .` 和 `--windowed --resolution 1440x810 --path .` 执行同一组 19 项检查，均通过。驱动真实控件信号与文件对话框的选择回调，未使用操作系统鼠标自动化。截图保存在 `.scratch/map-rules-modes-json/32-created.png`、`32-original.png` 与 `32-cards.png`。

- 从空白创建港湾夜战，旧码头战果 5、离开费用 2，席位不限人数、魔力 2、地利 3、禁止移动落点。保存重开核对字段，验证多兼容名、席位和战区顺序。重复席位标识被拒且原文件摘要不变。
- 原版冬木另存后整个 JSON 对象等价。复现改名途中短暂重名导致其他战区连线被迁移、聚焦数字框直接保存写旧值，修正后两项均通过。切回卡牌再返回地图，草稿仍在。
