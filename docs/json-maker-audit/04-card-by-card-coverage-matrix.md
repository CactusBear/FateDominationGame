# JSON Maker 69+1 张卡牌全量覆盖矩阵与规则硬编码审计报告

> 对应调研票：#5
> 审计日期：2026-12-02
> 审计范围：`data/` 下全部 **69 张卡牌 JSON**（御主 7、从者 8、攻击 24、事件 16、局势 13、令咒 1）与 `data/tag_list.json`（共 **70 个文件**）；全仓 `scripts/**/*.gd` 规则硬编码排查。
> 注：`data/selection_modes.json` 为选人模式配置（非卡牌/标签表，未列入 `json_maker/types.json` 的 `kinds`），本文不计入 69+1 矩阵。

---

## 1. 验证方法与环境说明

- 本环境无可用命令行 `godot` 可执行文件，因此严格对照以下一手源码逻辑，使用内存 Python 脚本（未在仓库落盘任何临时文件）完成全量自动化复现，并对全部命中项进行了人工源码复核：
  - Schema 与校验/路径/图片规则：`json_maker/types.json:1-4150`、`json_maker/json_maker.gd:36-441,850-1658`
  - 积木编解码与回环检验：`json_maker/json_codec.gd:1-445`
  - UI 控件分发与渲染边界：`json_maker/json_maker_ui.gd:10-19,906-1350,2058-3060` 及 `json_maker/fields/*.gd`（全部 8 个字段编辑器）
  - 运行时枚举与数据源：`scripts/system/time_points.gd`、`scripts/system/attributes.gd`、`scripts/system/map_data.gd`、`scripts/system/global/game_data.gd:68-152`、`scripts/system/global/load_helper_assets.gd:3-25`、`scripts/system/global/all_operations.gd`、`scripts/system/operations/*.gd`（全部 220+ 个操作脚本 `func exec(...)` 签名反射）。
- 全部 JSON 节点行号均通过自定义带字节偏移追踪的 JSON 递归下降解析器精确提取。

---

## 2. 总览统计

### 2.1 70 个文件主等级分布（按最严重等级互斥统计，优先级 `🔒 > ❌ > ⚠️ > ✅`）

| 类别 | 总数 | ✅ 纯 UI 可从零实现 | ⚠️ 候选/校验/导出偏差 | ❌ 透传盲区或 UI 无法构造 | 🔒 依赖代码规则硬编码 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 御主（`data/masters/`） | 7 | 0 | 5 | 1 | 1 |
| 从者（`data/servants/`） | 8 | 0 | 5 | 3 | 0 |
| 攻击牌（`data/attacks/`） | 24 | 21 | 3 | 0 | 0 |
| 事件牌（`data/events/`） | 16 | 14 | 2 | 0 | 0 |
| 局势牌（`data/situations/`） | 13 | 7 | 6 | 0 | 0 |
| 令咒（`data/command_spells/`） | 1 | 1 | 0 | 0 | 0 |
| 标签表（`data/tag_list.json`） | 1 | 1 | 0 | 0 | 0 |
| **合计** | **70** | **44 (62.9%)** | **21 (30.0%)** | **4 (5.7%)** | **1 (1.4%)** |

> 口径说明：
> - **严格卡名级代码硬编码 = 0 张**（全仓无按具体卡名/角色名写死的规则分支）。
> - **1 张 `🔒`（言峰绮礼）**依赖未注册在 `GameData.new_player_data()`、且由 `GameDataManager.knows_servant_info` / `view_builder.gd:61` / `SetPlayerData.gd:41` 三处硬连线的私有情报协议键 `known_info`。
> - 另有 **9 张卡**（共 10 张，含言峰绮礼与葛木宗一郎）依赖引擎的**封闭型声明式魔术字符串钩子**（见第 4.3 节）：在编辑器里复用同一种钩子可手填字符串触发（故未上提为 `🔒`，归入 `⚠️` 或 `❌`），但编辑器无任何候选/提示，且若要定义同类卡的新变体（如新的行动结束要求、新的属性禁令）必须改写 GDScript 规则代码。

### 2.2 审计核心指标快览

| 审计维度 | 命中文件数 | 命中处数 | 结论摘要 |
| --- | ---: | ---: | --- |
| `types.json` 未声明键（未知键/透传盲区） | **0** | **0** | 全部 70 文件所有层级键均已在 `types.json` 声明 |
| `required: true` 缺失键 / `JsonMaker.validate()` 报错 | **0** | **0** | 全部 70 文件均通过 `JsonMaker.validate()` 静态校验 |
| `JsonMaker.suggest_path()` 导出路径不匹配 | **0** | **0** | 全部 70 文件实际路径与导出建议路径 100% 一致 |
| `JsonCodec` 触发 `extra` / 退回 `raw` / `method` / 字典内嵌占位符 / 折叠回编失败 | **0** | **0** | 全部 69 卡操作列表均无损通过 `decode_list` + `encode_list` 回环校验 |
| **❌ 容器参数单对象 `desc` 导致 UI 跳过渲染循环体** | **2** | **4** | `00003_cu_chulainn`（1 处）、`00008_angra_mainyu`（3 处） |
| **❌ `build_effect.effect_data` 无可视化编辑器** | **1** | **1** | `00007_kuzuki_souichirou`（L670 整段 70+ 行效果字典） |
| **❌ 卡面 `number` 字段 `is_pure_number=false` UI 无法编辑** | **1** | **1** | `00005_medea`（L20 阵地建造动态费用 X） |
| **🔒 引擎未注册私有情报键 `known_info` 硬编码耦合** | **1** | **2** | `00006_kotomine_kirei`（L311, L337） |
| **⚠️ 复合/表外 `log_filter` 字典（无结构化构造器）** | **14** | **32** | 覆盖全部 7 名御主、5 名从者、2 张攻击牌 |
| **⚠️ 引擎封闭型声明式魔术名（无候选/提示）** | **10** | **13** | 含 `forbid_noble_phantasm` / `area_locked` / `action_requirements` 等 |
| **⚠️ 从者 `header_img` 指向磁盘不存在文件（另存为搬图会阻断）** | **7** | **7** | `00001`–`00007` 全部 7 名旧从者 |
| **⚠️ 未分组时机 `self_skill_awakened`（掉入「未分类」）** | **5** | **7** | 5 名御主升华技觉醒效果 |
| **⚠️ 非容器参数单对象 `desc`（非标内嵌形状）** | **3** | **5** | 3 张高潮/常规局势牌（`gate_of_hell` / `heavens_feel` / `night_of_fate`） |
| **⚠️ 表外业务 `dict_key`（`kind_choices.dict_key` 仅含 `specials` 7 键）** | **3** | **9** | `active` / `reward_paid` / `ability_buff` / `servant_class` |
| **⚠️ 表外职阶 `avenger`（`kind_choices.servant_class` 仅 7 职阶）** | **1** | **1** | `00008_angra_mainyu`（L4） |
| **⚠️ 表外 `log_number_key: "spent"`** | **1** | **1** | `00002_tohsaka_rin`（L1276） |
| **⚠️ `clone_object({})` 空字典字面量（无「新建空字典」积木）** | **1** | **2** | `00006_kotomine_kirei`（L327, L369） |

---

## 3. 自动化结构、校验、编解码与候选表审计详情

### 3.1 Schema 完整度与 `types.json` 未知键 / 必填键 / 导出路径

1. **未知键（透传盲区）= 0 处**：递归遍历全部 70 个文件（包含顶层卡面、`upgrade_skill`、`other_master_things`、`specials.SKILLS/ATTACKS/BUFFS/COMMAND_SPELLS/MAP_AREAS/LOCATIONS/EVENTS`、`effects`、`options`、`activation_requirements`、`effect_numbers`、`play_requirements`、`cost`、`select_cards`、`select_location`、`select_players`、`values`、`build_effect.effect_data`），未发现任何未在 `json_maker/types.json` 中声明的键。
   - 附注：当前 69 张卡中**未使用** `faces`（0 张）、`build_card`（0 张）、`create_card`（0 张）。但通过源码复核发现，若未来新建双面卡，`json_maker/fields/faces_field.gd:3-5,32` 明确不渲染 `faces` 内的 `lists`（效果积木只能在右侧手改 JSON），且 `json_maker/json_maker.gd:410-430`（`_images_walk`）未递归 `faces` 数组，会导致打包导出漏图。
2. **`required: true` 缺失键与 `JsonMaker.validate()` = 0 处报错**：全部 70 个文件的必填字段、内部名正则（`^[a-z][a-z0-9_]*$`）、列表唯一名、`number` 三键完整性、`time_points` 登记性、`effect_numbers` 下标范围、操作存在性与形参必填个数均通过校验。
3. **`JsonMaker.suggest_path()` 导出路径偏差 = 0 处**：全部 69 张卡牌及 `data/tag_list.json` 的实际文件路径与 `json_maker/json_maker.gd:282-347` 推导路径完全一致。
4. **但存在 7 处图片文件缺失导致 `place_images()` 导出/另存为阻断**：
   - `data/servants/00001_artoria_pendragon` 至 `00007_heracles`（共 7 张从者卡）的第 5 行均声明了 `"header_img": "0000X_<name>_header.png"`，但对应文件夹内并无此 PNG 文件（例如 `00001` 目录下实际为 `00001_artoria_pendragon_portrait.png`，其余 6 名只有 `*_cd.png` 与技能图）。
   - `JsonMaker.validate()`（`json_maker/json_maker.gd:1189-1192`）仅判断字符串非空、不验磁盘存在，因此校验不报；但触发另存为/搬图时，`JsonMaker.place_images()`（`json_maker/json_maker.gd:361-388`）会将找不到的 `header_img` 记入 `result.missing` 并**中止整张卡所有图片的复制**。

### 3.2 `JsonCodec` 编解码与 UI 构造盲区（4 张 `❌` 阻断核心根因）

1. **`extra` / `raw` / `method` / 字典内嵌占位符 / 折叠回编失败 = 0 处**：
   - 全部 69 张卡的 `funcs`、`power_query`、`options[].funcs`、`activation_requirements[].funcs`、`select_cards.candidates`、`select_cards.mandatory_candidates`、`select_players.candidates` 以及 `ask_player_option` 嵌套选项均通过 `JsonCodec.decode_list()` + `encode_list()` 无损回环。
2. **❌ 阻断 1 — 容器参数（`foreach_func.body` / `for_func.body`）传入单对象 `desc` 导致 UI 彻底隐藏循环体（2 卡 / 4 处）**：
   - 根因源码：`json_maker/json_codec.gd:104-107` 将单个操作字典（非数组）解码为 `{"s": "desc", "b": inner}` 而非 `{"s": "script", "body": [...]}`；而在 `json_maker/json_maker_ui.gd:2101`（句式跳过 `containers`）、`json_maker/json_maker_ui.gd:2114`（更多参数跳过 `containers`）、`json_maker/json_maker_ui.gd:2158`（`if not params[ci] is Dictionary or str(params[ci].get("s", "")) != "script": continue`）三处全部跳过非 `script` 的容器参数。
   - 后果：在编辑器打开以下两张现有卡时，这 4 个循环积木**连 C 形嘴都不渲染，循环体内容在画布上彻底蒸发不可见、不可编辑**（虽然原样保存不丢数据，但无法通过 UI 修改已有逻辑；其中安哥拉·曼纽 L974 隐藏的还是整块带 `select_players` 的 `ask_player_option` 选项！）：
     - `data/servants/00003_cu_chulainn/00003_cu_chulainn.json:414`（`foreach_func.body` 单对象 `defeat`）
     - `data/servants/00008_angra_mainyu/00008_angra_mainyu.json:433`（`foreach_func.body` 单对象 `draw_card_by_card`）
     - `data/servants/00008_angra_mainyu/00008_angra_mainyu.json:458`（`foreach_func.body` 单对象 `remove_from_array`）
     - `data/servants/00008_angra_mainyu/00008_angra_mainyu.json:974`（`for_func.body` 单对象 `ask_player_option`，内含完整 `偷取战果` 选项与 `select_players`）
3. **❌ 阻断 2 — `build_effect.effect_data` 无可视化编辑器（1 卡 / 1 处）**：
   - 根因源码：对比 `build_card` 在 `json_maker/types.json:2397-2406` 声明了 `"card_data": "card_data"` 并由 `json_maker/json_maker_ui.gd:2561-2585`（`_card_data_editor`）打开子卡可视化页面，`build_effect` 在 `json_maker/types.json:2570-2574` 未声明任何 `kinds` 或专属编辑器，`effect_data` 退化为普通 `Dictionary` 空位（`json_maker/json_maker_ui.gd:2954-2957` 要求整段手写 JSON）。
   - 命中：`data/masters/00007_kuzuki_souichirou/00007_kuzuki_souichirou.json:670`（传入长达 75 行的完整效果定义 `perfect_breathing_snake_attack`，含 `options` 与 8 步子操作）。
4. **❌ 阻断 3 — 卡面 `control: "number"` 无法编辑 `is_pure_number` / `can_change` / `is_float`（1 卡 / 1 处）**：
   - 根因源码：`json_maker/json_maker_ui.gd:980-985` 对卡面 `number` 字段只绘制一个 `SpinBox` 修改 `obj[key]["number"]`，新建默认值写死 `{"number": 0, "can_change": true, "is_pure_number": true}`（`json_maker/json_maker.gd:1104-1105`），UI 无任何入口设置 `is_pure_number: false`（注：效果内 `effect_numbers` 的 `can_change` 可通过 `json_maker/json_maker_ui.gd:3050-3054` 切换，故 `00002_emiya` 的 4 处 `can_change: false` 可纯 UI 构造）。
   - 命中：`data/servants/00005_medea/00005_medea.json:20`（技能「阵地建造」的 `cost.is_pure_number: false`，标识卡面印刷费用为动态变量 X 而非纯数字）。
5. **⚠️ 非标形态 — 非容器参数单对象 `desc`（3 卡 / 5 处）**：
   - `data/situations/origin/gate_of_hell/gate_of_hell.json:33,126`、`data/situations/origin/heavens_feel/heavens_feel.json:33,126`、`data/situations/origin/night_of_fate/night_of_fate.json:33` 将 `get_active_players_id` / `get_property` 直接以单对象字典写入 `array_length.arr` / `foreach_func.arr`。
   - `json_maker/json_maker_ui.gd:2511` 对非容器 `desc` 正常渲染为内嵌积木，可显示和编辑；但从零拖拽积木会生成 `s="block"` 并编码成前置 `var_index` + `{"self_var": n}`（运行时等价，无法由 UI 原样产出内嵌 `desc` 形状）。

### 3.3 枚举值与编辑器候选表偏差详情

1. **复合/表外 `log_filter` 字典（14 卡 / 32 处）**：
   - `json_maker/types.json:3069-3226` 的 `kind_choices.log_filter` 全部为单键 `{"type": "..."}`，且缺失实际日志类型 `servant_assigned`（使用 4 次）与 `player_number_changed`（使用 4 次）。
   - 现有卡大量使用多键复合条件（如 `{"type": "battle", "actor": -1}` 9 次、`{"type": "time_point", "tags": "played_card", "actor": -1}` 5 次、`{"type": "player_number_changed", "actor": -1, "data": {"key": "command_spell_count", "after": 0}}` 4 次、`{"tags": ["..."]}` 2 次、`{"type": "play", "data": {...}, "actor": -1}` 2 次等），编辑器无结构化日志过滤构造器，只能按 `json_maker/json_maker_ui.gd:2954-2957` 手敲原始 JSON 字典。
2. **未归组时机 `self_skill_awakened`（5 卡 / 7 处）**：
   - `self_skill_awakened` 已在 `scripts/system/time_points.gd` 登记（`validate()` 通过），但未列入 `json_maker/types.json:3507-3793` 的 `time_point_groups`，在 UI 中落入末尾「未分类」分组（命中 5 名御主的升华技觉醒效果）。
3. **表外业务 `dict_key`（3 卡 / 9 处）**：
   - `json_maker/types.json:3335-3364` 的 `kind_choices.dict_key` 仅含 `specials` 的 7 个键（`SKILLS` 等），但 `get_dictionary_value` / `set_dictionary_value` 广泛用于读写自定义 `_values` 或 `known_info` 字典键：`"active"`（间桐慎二 5 处）、`"reward_paid"`（间桐慎二 2 处）、`"ability_buff"`（间桐樱 1 处）、`"servant_class"`（言峰绮礼 2 处），下拉均无候选。
4. **表外职阶 `avenger`（1 卡 / 1 处）**：
   - `json_maker/types.json:2859-2888` 的 `kind_choices.servant_class` 仅含常规七职阶，未包含特殊职阶 `avenger`（`data/servants/00008_angra_mainyu/00008_angra_mainyu.json:4`），需依赖 `search_choice` 手动键入。
5. **表外 `log_number_key: "spent"`（1 卡 / 1 处）**：
   - `json_maker/types.json:3297-3334` 的 `kind_choices.log_number_key` 列出 10 个键但缺失 `"spent"`（`data/masters/00002_tohsaka_rin/00002_tohsaka_rin.json:1276`）。
6. **空字典字面量 `clone_object({})`（1 卡 / 2 处）**：
   - `data/masters/00006_kotomine_kirei/00006_kotomine_kirei.json:327,369` 为初始化空字典传入 `{}`，编辑器缺少「新建空字典」积木，只能手填 `{}`。
7. **附注 — `attack.initial_zone` 缺候选表（1 卡 / 1 处）**：
   - `data/masters/00002_tohsaka_rin/00002_tohsaka_rin.json:337` 声明 `"initial_zone": "out_of_game.attacks"`；`scripts/system/global/master_manager.gd:116-120` 仅认 `out_of_game.attacks` / `out_of_game.skills` / `out_of_game.others` 三个固定键，但 `json_maker/types.json:344-348` 将 `initial_zone` 配为纯文本 `text` 无下拉候选（且 `skill` 未在 `types.json` 声明 `initial_zone`，尽管 `master_manager.gd:122` 支持）。

---

## 4. 规则代码硬编码全仓排查

对全仓 `scripts/**/*.gd`（覆盖 `scripts/system/`、`scripts/match/`、`scripts/game_scene/`、`scripts/selection/`、`scripts/ui/`、`scripts/debug/`、`scripts/audio/`）扫描了全部 69 卡的内部名、显示名、技能名、状态名、附带物名、效果名、标签名、词条名与 `values` 键。

### 4.1 按具体卡名/御主名/从者名/技能名写死的规则特判：**0 处**

全仓未发现任何按具体卡牌或角色名称写的规则特判（包括 `scripts/system/ai/rule_bot.gd`、`scripts/system/ai/effect_planner.gd` 与 `scripts/game_scene/battle_board_v2.gd` 均无卡名级特判）。仅存 3 处**非规则特判**的配置/兜底/UI 默认值引用：

| 源码位置 | 命中内容 | 性质归类 |
| --- | --- | --- |
| `scripts/system/global/game_data.gd:13-14` | `"default_master":"emiya_shirou"`、`"default_servant":"emiya"` | 开局默认阵容模板配置（非规则特判） |
| `scripts/system/global/load_command_spell.gd:23` | `return get_command_spell("normal_command_spell")` | 默认通用令咒读取兜底入口 |
| `scripts/ui/header_turn.gd:13` | `res://assets/images/masters/headers/emiya_shirou/emiya_shirou_norm.png` | 纯 UI 初始占位图路径 |

### 4.2 🔒 真正依赖代码规则硬编码的私有协议（1 张卡）

| 卡牌 | JSON 位置 | 引擎硬编码源码位置 | 问题分析 |
| --- | --- | --- | --- |
| **言峰绮礼**（`00006_kotomine_kirei`） | `data/masters/00006_kotomine_kirei/00006_kotomine_kirei.json:311,337,353,382` | `scripts/system/global/game_data_manager.gd:8-22`、`scripts/match/view_builder.gd:61`、`scripts/system/operations/SetPlayerData.gd:41-43` | 该卡通过 `get_player_data_value("known_info")` / `set_player_data("known_info", ...)` 写入嵌套字典 `known_info["servant_class"][target_id] = servant`。**1）`known_info` 未注册在 `GameData.new_player_data()`（`scripts/system/global/game_data.gd:68-152`）中，编辑器玩家键下拉完全找不到；2）`view_builder.gd:61` 与 `game_data_manager.gd:8-22` 硬编码只认 `known_info["servant_class"]` 控制职阶展示权限。**仅靠编辑器无法定义「窥视其他私密信息（手牌/魔力/御主）」等同类卡，且复用该协议也强依赖未声明键名。 |

### 4.3 引擎封闭型声明式魔术字符串钩子（10 张卡使用，编辑器无候选/提示）

引擎将部分持续性规则禁令与生命周期限制抽成了**按固定字符串键名查询**的声明式钩子。复用**同一个**钩子无需改代码（手填完全一致的英文名即可生效），但存在两大限制：**① `json_maker/types.json` 对这些魔术名零声明、零候选、零校验（拼错即静默失效）；② 若要定义同类卡的新变体（如新的行动结束要求、禁魔术属性而非禁宝具/特殊、其他来源禁魔力），必须修改 GDScript 引擎代码。**

| 钩子类别 | 魔术字符串 | 引擎解释源码位置 | 现有使用卡牌（精确行号） |
| --- | --- | --- | --- |
| 空 `funcs` 效果名 | `forbid_noble_phantasm` | `scripts/system/effects/ForbidNoblePhantasmEffect.gd:10`、`scripts/system/play_rules.gd:33`、`scripts/system/effect_manager/matching_filter.gd:45` | `curse_of_angra_mainyu.json:101`、`shadow_of_angra_mainyu.json:101`、`substance_of_angra_mainyu.json:101` |
| 空 `funcs` 效果名 | `forbid_special_attack` | `scripts/system/effects/ForbidSpecialAttackEffect.gd:10`、`scripts/system/play_rules.gd:38-42` | `reality_marble.json:22` |
| 空 `funcs` 效果名 | `no_location_benefit` | `scripts/system/effects/NoLocationBenefitEffect.gd:9`、`scripts/system/operations/GetEffectiveLocationBenefit.gd:23,47` | `ground_zero.json:12` |
| 空 `funcs` 效果名 | `area_locked` | `scripts/system/operations/SetLocation.gd:179,186` | 声明：`reality_marble.json:12`；查询：`00006_kotomine_kirei.json:604,621`、`surveil.json:57,97` |
| 空 `funcs` 效果名 | `cannot_gain_magic_from_workshop`（含前缀 `cannot_gain_magic_from_<source>` / `cannot_gain_magic`） | `scripts/system/operations/CanGainMagic.gd:15-18`、`scripts/system/map_data.gd:159` | `00007_kuzuki_souichirou.json:385` |
| `_values` 魔术键 | `bound_upgrade_skill` | `scripts/system/effect_manager/matching_filter.gd:94-102` | `00004_matou_sakura.json:626` |
| `_values` 魔术键 | `awaken_last_round` | `scripts/system/operations/AwakenSkill.gd:23-25` | `00004_matou_sakura.json:995` |
| `action_requirements` 值 | `command_spell_used` | `scripts/system/action_rules.gd:16,44-53` | `00002_tohsaka_rin.json:124,135,178,189` |
| 其余引擎支持但 69 卡 JSON 尚未直接书写的系统效果名 | `cannot_play_cards` / `excluded_from_battle_win_determination` / `counts_power_while_concealed` / `never_counts_power` | `scripts/system/effects/CannotPlayCardsEffect.gd:11`、`ExcludedFromBattleWinEffect.gd:11`、`CountsPowerWhileConcealedEffect.gd:10`、`NeverCountsPowerEffect.gd:9` | 仅由 `DefeatBuff` 或代码侧引用（0 张卡 JSON 直接声明） |

> 说明：`play_requirements` 的 `min_magic`（`00001_emiya_shirou.json:116`）与 `extra_with_batch`（`00006_sasaki_kojirou.json:395`）已在 `json_maker/types.json:4121-4149` 正式结构化为 `requirement_types` 控件，`keywords` 的 `true_name_release` 也已在字段帮助中明示，故不计入盲区。

---

## 5. 高频共性卡点排行榜

| 排名 | 卡点名称 | 严重级 | 影响卡数 | 总命中处数 | 源码根因与修复方向 |
| ---: | --- | :---: | ---: | ---: | --- |
| 1 | 复合/表外 `log_filter` 无结构化构造器，且缺 `servant_assigned` / `player_number_changed` | ⚠️ | **14** | 32 | `json_maker/types.json:3069-3226`；补齐日志类型并新增结构化日志过滤控件（支持 `type`/`actor`/`tags`/`data`） |
| 2 | 引擎封闭型声明式魔术字符串（系统 `effect_name` / `_values` 键 / `action_requirements` 值）无候选/提示 | ⚠️ | **10** | 13 | `json_maker/types.json` 未登记系统效果名与魔术键；增设「系统声明式效果」候选分组与 `_values` 约定键提示 |
| 3 | 从者 `header_img` 指向磁盘不存在的 `*_header.png` | ⚠️ | **7** | 7 | `data/servants/00001..00007`:L5 与 `json_maker/json_maker.gd:361-388`；清理失效 `header_img` 或补齐头像资源，并在 `validate()` 中增加图片存在性告警 |
| 4 | `self_skill_awakened` 未编入 `time_point_groups`（掉入未分类） | ⚠️ | **5** | 7 | `json_maker/types.json:3507-3793`；将 `skill_awakened` / `self_skill_awakened` / `others_skill_awakened` 归入「效果与状态」或「技能」组 |
| 5 | 非容器参数单对象 `desc` 槽（UI 无法从零产出同形状） | ⚠️ | **3** | 5 | `json_maker/json_codec.gd:104-107`；数据规范化为前置 `var_index` + `self_var` 或保持等价说明 |
| 6 | 表外业务 `dict_key`（`active` / `reward_paid` / `ability_buff` / `servant_class`） | ⚠️ | **3** | 9 | `json_maker/types.json:3335-3364`；区分 `specials_key` 与自由业务字典键，支持读取当前卡 `values` 中已声明的键 |
| 7 | **容器参数单对象 `desc` 导致 UI 完全不渲染循环体** | **❌** | **2** | 4 | `json_maker/json_codec.gd:104-107` + `json_maker/json_maker_ui.gd:2158`；解码时对已声明 `container_params` 的单对象包装为单元素 `script`（或 UI 支持渲染容器 `desc`） |
| 8 | **`build_effect.effect_data` 无可视化编辑器** | **❌** | **1** | 1 | `json_maker/types.json:2570-2574`；仿 `build_card.card_data` 新增 `effect_data` 专用编辑器入口 |
| 9 | **卡面 `number` 字段无法编辑 `is_pure_number` / `can_change` / `is_float`** | **❌** | **1** | 1 | `json_maker/json_maker_ui.gd:980-985`；为卡面 `control: "number"` 控件增加高级折叠开关 |
| 10 | **未注册私有情报键 `known_info` 硬编码耦合** | **🔒** | **1** | 2 | `scripts/system/global/game_data.gd:68-152` + `game_data_manager.gd:8-22` + `SetPlayerData.gd:41-43`；将 `known_info` 正式纳入 `new_player_data()` 或封装专用「记录/查询私密情报」操作积木 |
| 11 | 表外职阶 `avenger`（缺特殊职阶候选） | ⚠️ | **1** | 1 | `json_maker/types.json:2859-2888`；补齐 `avenger` / `ruler` / `foreigner` / `mooncancer` 等特殊职阶 |
| 12 | 表外 `log_number_key: "spent"` 与 `clone_object({})` 空字典构造 | ⚠️ | **2** | 3 | `json_maker/types.json:3297-3334` 补 `spent`；增加「新建空字典」构造积木 |

---

## 6. 完整 69+1 张逐卡覆盖矩阵（全部 70 个文件）

### 6.1 御主（7 张）

| # | 文件路径 | 内部名 / 牌名 | 结论等级 | 具体卡点与精确位置（`file_path:line`） |
| ---: | --- | --- | :---: | --- |
| 1 | `data/masters/00001_emiya_shirou/00001_emiya_shirou.json` | `emiya_shirou` / 卫宫士郎 | ⚠️ | ① 复合 `log_filter` 不在候选：`log_field_values.filter`（L171）；② `self_skill_awakened` 未入 `time_point_groups`（L259）。 |
| 2 | `data/masters/00002_tohsaka_rin/00002_tohsaka_rin.json` | `tohsaka_rin` / 远坂凛 | ⚠️ | ① 复合 `log_filter` 3 处（L264, L1172, L1271）；② 表外 `log_number_key: "spent"`（L1276）；③ `self_skill_awakened` 未分组（L1356）；④ 系统封闭钩子 `action_requirements` 写入 `"command_spell_used"`（L124, L135, L178, L189，无候选且引擎 `action_rules.gd:44-53` 只认此值）；⑤ 子攻击牌 `initial_zone: "out_of_game.attacks"`（L337）仅纯文本无候选。 |
| 3 | `data/masters/00003_matou_shinji/00003_matou_shinji.json` | `matou_shinji` / 间桐慎二 | ⚠️ | ① 复合/表外 `log_filter` 9 处（L230, L232, L516, L518 含表外 `player_number_changed`；L605, L1084, L1280, L1497 含表外 `servant_assigned`；L1551）；② 表外业务 `dict_key` 7 处：`active`（L834, L981, L1030, L1226, L1443）与 `reward_paid`（L1334, L1387）。 |
| 4 | `data/masters/00004_matou_sakura/00004_matou_sakura.json` | `matou_sakura` / 间桐樱 | ⚠️ | ① 复合 `log_filter`（L128）；② `self_skill_awakened` 未分组（L892）；③ 表外业务 `dict_key: "ability_buff"`（L921）；④ 系统约定 `_values` 魔术键 `bound_upgrade_skill`（L626 ↔ `matching_filter.gd:94-102`）与 `awaken_last_round`（L995 ↔ `AwakenSkill.gd:23-25`），`dict_field.gd` 无候选提示。 |
| 5 | `data/masters/00005_illyasviel_von_einzbern/00005_illyasviel_von_einzbern.json` | `illyasviel_von_einzbern` / 伊莉雅斯菲尔 | ⚠️ | ① 复合 `log_filter` 3 处（L267, L349, L629）；② `self_skill_awakened` 未分组 2 处（L520, L673）。 |
| 6 | `data/masters/00006_kotomine_kirei/00006_kotomine_kirei.json` | `kotomine_kirei` / 言峰绮礼 | 🔒 | **主卡点（🔒）**：读写未在 `GameData.new_player_data()` 注册的硬编码私有情报键 `known_info`（L311, L337 ↔ `game_data_manager.gd:8-22`、`view_builder.gd:61`、`SetPlayerData.gd:41-43`）。<br>**叠加（⚠️）**：`clone_object({})` 空字典字面量 2 处（L327, L369）；表外 `dict_key: "servant_class"` 2 处（L353, L382）；系统约定 `area_locked` 查询 2 处（L604, L621）；复合 `log_filter`（L1024）。 |
| 7 | `data/masters/00007_kuzuki_souichirou/00007_kuzuki_souichirou.json` | `kuzuki_souichirou` / 葛木宗一郎 | ❌ | **主卡点（❌）**：`build_effect.effect_data`（L670）传入 75 行完整效果字典，`types.json:2570-2574` 无可视化编辑器，UI 无法拖拽构造。<br>**叠加（⚠️）**：复合 `log_filter` 2 处（L231, L532）；`self_skill_awakened` 未分组 2 处（L423, L577）；系统约定空 `funcs` 效果名 `cannot_gain_magic_from_workshop`（L385 ↔ `CanGainMagic.gd:17`）。 |

### 6.2 从者（8 张）

| # | 文件路径 | 内部名 / 牌名 | 结论等级 | 具体卡点与精确位置（`file_path:line`） |
| ---: | --- | --- | :---: | --- |
| 8 | `data/servants/00001_artoria_pendragon/00001_artoria_pendragon.json` | `artoria_pendragon` / 阿尔托莉雅·潘德拉贡 | ⚠️ | `header_img: "00001_artoria_pendragon_header.png"`（L5）指向磁盘不存在文件（目录内为 `*_portrait.png`），`place_images()` 搬图会报错阻断。 |
| 9 | `data/servants/00002_emiya/00002_emiya.json` | `emiya` / 卫宫 | ⚠️ | ① `header_img: "00002_emiya_header.png"`（L5）磁盘不存在；② 复合 `log_filter`（L126）。（注：L154/L159/L327/L332 的 `effect_numbers[].can_change: false` 可通过 `json_maker_ui.gd:3050-3054` 切换，属纯 UI 可构造。） |
| 10 | `data/servants/00003_cu_chulainn/00003_cu_chulainn.json` | `cu_chulainn` / 库·丘林 | ❌ | **主卡点（❌）**：`foreach_func.body` 传入单对象 `defeat`（L414），被 `json_codec.gd:104-107` 解码为 `desc`，被 `json_maker_ui.gd:2158` 跳过渲染导致打开现有卡时循环体彻底不可见/不可编辑。<br>**叠加（⚠️）**：`header_img: "00003_cu_chulainn_header.png"`（L5）磁盘不存在。 |
| 11 | `data/servants/00004_medusa/00004_medusa.json` | `medusa` / 美杜莎 | ⚠️ | ① `header_img: "00004_medusa_header.png"`（L5）磁盘不存在；② 复合 `log_filter`（L43）。 |
| 12 | `data/servants/00005_medea/00005_medea.json` | `medea` / 美狄亚 | ❌ | **主卡点（❌）**：技能「阵地建造」卡面费用 `cost.is_pure_number: false`（L20），`json_maker_ui.gd:980-985` 卡面 `number` 控件仅改数值、无法构造或编辑 `is_pure_number`。<br>**叠加（⚠️）**：`header_img: "00005_medea_header.png"`（L5）磁盘不存在。 |
| 13 | `data/servants/00006_sasaki_kojirou/00006_sasaki_kojirou.json` | `sasaki_kojirou` / 佐佐木小次郎 | ⚠️ | ① `header_img: "00006_sasaki_kojirou_header.png"`（L5）磁盘不存在；② 复合 `log_filter`（L170）。（注：L395 的 `play_requirements: extra_with_batch` 已有专用控件 `requirements_field.gd`。） |
| 14 | `data/servants/00007_heracles/00007_heracles.json` | `heracles` / 赫拉克勒斯 | ⚠️ | ① `header_img: "00007_heracles_header.png"`（L5）磁盘不存在；② 复合 `log_filter` 3 处（L105, L403, L701）。 |
| 15 | `data/servants/00008_angra_mainyu/00008_angra_mainyu.json` | `angra_mainyu` / 安哥拉·曼纽 | ❌ | **主卡点（❌）**：3 处循环体传入单对象 `desc` 被 `json_maker_ui.gd:2158` 跳过渲染彻底隐身：`foreach_func.body`（L433 `draw_card_by_card`、L458 `remove_from_array`）及 `for_func.body`（L974 整块带 `select_players` 的 `ask_player_option`）。<br>**叠加（⚠️）**：`servant_class: "avenger"`（L4）不在 `kind_choices.servant_class`；复合 `log_filter` 3 处（L270, L820, L989）。 |

### 6.3 攻击牌（24 张：基础 15 + 职阶 9）

| # | 文件路径 | 内部名 / 牌名 | 结论等级 | 具体卡点与精确位置（`file_path:line`） |
| ---: | --- | --- | :---: | --- |
| 16 | `data/attacks/basic/luck/luck.json` | `luck` / 幸运 | ⚠️ | 复合 `log_filter` 不在候选：`{"type": "option_used", "tags": "luck_ignore_defeat"}`（L68）。 |
| 17 | `data/attacks/basic/magic_blast_0_2/magic_blast_0_2.json` | `magic_blast_0_2` / 低位魔术 | ✅ | 无卡点（纯数值攻击牌，Schema/校验/导出/图片全绿）。 |
| 18 | `data/attacks/basic/magic_blast_0_3/magic_blast_0_3.json` | `magic_blast_0_3` / 中位魔术 | ✅ | 无卡点。 |
| 19 | `data/attacks/basic/magic_blast_0_4/magic_blast_0_4.json` | `magic_blast_0_4` / 高位魔术 | ✅ | 无卡点。 |
| 20 | `data/attacks/basic/magic_blast_1_5/magic_blast_1_5.json` | `magic_blast_1_5` / 超高位魔术 | ✅ | 无卡点。 |
| 21 | `data/attacks/basic/physical_attack_0_2/physical_attack_0_2.json` | `physical_attack_0_2` / 迫击 | ✅ | 无卡点。 |
| 22 | `data/attacks/basic/physical_attack_0_3/physical_attack_0_3.json` | `physical_attack_0_3` / 强打 | ✅ | 无卡点。 |
| 23 | `data/attacks/basic/physical_attack_0_4/physical_attack_0_4.json` | `physical_attack_0_4` / 浑身的一击 | ✅ | 无卡点。 |
| 24 | `data/attacks/basic/physical_attack_1_5/physical_attack_1_5.json` | `physical_attack_1_5` / 会心的一击 | ✅ | 无卡点。 |
| 25 | `data/attacks/basic/precision_strike_0_2/precision_strike_0_2.json` | `precision_strike_0_2` / 翻弄 | ✅ | 无卡点。 |
| 26 | `data/attacks/basic/precision_strike_0_3/precision_strike_0_3.json` | `precision_strike_0_3` / 高速移动 | ✅ | 无卡点。 |
| 27 | `data/attacks/basic/precision_strike_0_4/precision_strike_0_4.json` | `precision_strike_0_4` / 瞬间的一击 | ✅ | 无卡点。 |
| 28 | `data/attacks/basic/precision_strike_1_5/precision_strike_1_5.json` | `precision_strike_1_5` / 刹那的一击 | ✅ | 无卡点。 |
| 29 | `data/attacks/basic/preparation/preparation.json` | `preparation` / 远隔操作 | ✅ | 无卡点（全部 6 个操作与 `schedule_effect_on_time_point` 均纯 UI 可构造）。 |
| 30 | `data/attacks/basic/surveil/surveil.json` | `surveil` / 急行 | ⚠️ | `map_area_has_effect` 查询引擎系统约定效果名 `"area_locked"` 2 处（L57, L97），编辑器内部名下拉无系统效果名候选。 |
| 31 | `data/attacks/class/avenger_class/avenger_class.json` | `avenger_class` / 复仇者 | ⚠️ | 复合 `log_filter` 2 处：`{"type": "battle", "actor": -1}`（L80, L103）。 |
| 32 | `data/attacks/class/berserker_class_agility_3_7/berserker_class_agility_3_7.json` | `berserker_class_agility_3_7` / 狂战士 | ✅ | 无卡点。 |
| 33 | `data/attacks/class/berserker_class_agility_5_9/berserker_class_agility_5_9.json` | `berserker_class_agility_5_9` / 狂战士 | ✅ | 无卡点。 |
| 34 | `data/attacks/class/berserker_class_magic_3_7/berserker_class_magic_3_7.json` | `berserker_class_magic_3_7` / 狂战士 | ✅ | 无卡点。 |
| 35 | `data/attacks/class/berserker_class_magic_5_9/berserker_class_magic_5_9.json` | `berserker_class_magic_5_9` / 狂战士 | ✅ | 无卡点。 |
| 36 | `data/attacks/class/berserker_class_strength_3_7/berserker_class_strength_3_7.json` | `berserker_class_strength_3_7` / 狂战士 | ✅ | 无卡点。 |
| 37 | `data/attacks/class/berserker_class_strength_5_9/berserker_class_strength_5_9.json` | `berserker_class_strength_5_9` / 狂战士 | ✅ | 无卡点。 |
| 38 | `data/attacks/class/foreigner_class/foreigner_class.json` | `foreigner_class` / 领域外生命 | ✅ | 无卡点（全部 13 个操作与字段均在候选内且无损编解码）。 |
| 39 | `data/attacks/class/mooncancer_class/mooncancer_class.json` | `mooncancer_class` / 月之癌 | ✅ | 无卡点（当前为 `do_nothing` 占位实现，纯 UI 可从零实现）。 |

### 6.4 事件牌（16 张）

| # | 文件路径 | 内部名 / 牌名 | 结论等级 | 具体卡点与精确位置（`file_path:line`） |
| ---: | --- | --- | :---: | --- |
| 40 | `data/events/origin/contain_third_party/contain_third_party.json` | `contain_third_party` / 遏制第三方威胁 | ✅ | 无卡点。 |
| 41 | `data/events/origin/cooperation/cooperation.json` | `cooperation` / 协同 | ✅ | 无卡点。 |
| 42 | `data/events/origin/desperate_measure/desperate_measure.json` | `desperate_measure` / 铤而走险 | ✅ | 无卡点。 |
| 43 | `data/events/origin/fate_battle/fate_battle.json` | `fate_battle` / 命运之战 | ✅ | 无卡点。 |
| 44 | `data/events/origin/glorious_duel/glorious_duel.json` | `glorious_duel` / 光荣的决斗 | ✅ | 无卡点。 |
| 45 | `data/events/origin/ground_zero/ground_zero.json` | `ground_zero` / 归零地 | ⚠️ | 声明空 `funcs` 引擎系统约定效果名 `"no_location_benefit"`（L12 ↔ `NoLocationBenefitEffect.gd:9`），编辑器无系统效果名候选/提示。 |
| 46 | `data/events/origin/holy_ground/holy_ground.json` | `holy_ground` / 圣地 | ✅ | 无卡点。 |
| 47 | `data/events/origin/ley_line/ley_line.json` | `ley_line` / 地脉 | ✅ | 无卡点。 |
| 48 | `data/events/origin/occupy_high_ground/occupy_high_ground.json` | `occupy_high_ground` / 占领高地 | ✅ | 无卡点。 |
| 49 | `data/events/origin/reality_marble/reality_marble.json` | `reality_marble` / 固有结界 | ⚠️ | 声明 2 个空 `funcs` 引擎系统约定效果名：`"area_locked"`（L12 ↔ `SetLocation.gd:179`）与 `"forbid_special_attack"`（L22 ↔ `ForbidSpecialAttackEffect.gd:10`），编辑器无候选/提示。 |
| 50 | `data/events/origin/rescue_illya/rescue_illya.json` | `rescue_illya` / 夺回伊莉雅 | ✅ | 无卡点。 |
| 51 | `data/events/origin/sacrifice_ground/sacrifice_ground.json` | `sacrifice_ground` / 祭祀之地 | ✅ | 无卡点。 |
| 52 | `data/events/origin/sneak_attack/sneak_attack.json` | `sneak_attack` / 偷袭 | ✅ | 无卡点。 |
| 53 | `data/events/origin/strength_test/strength_test.json` | `strength_test` / 强度测验 | ✅ | 无卡点。 |
| 54 | `data/events/origin/suppressive_fire/suppressive_fire.json` | `suppressive_fire` / 火力压制 | ✅ | 无卡点。 |
| 55 | `data/events/origin/treacherous_terrain/treacherous_terrain.json` | `treacherous_terrain` / 险恶地形 | ✅ | 无卡点。 |

### 6.5 局势牌（13 张）

| # | 文件路径 | 内部名 / 牌名 | 结论等级 | 具体卡点与精确位置（`file_path:line`） |
| ---: | --- | --- | :---: | --- |
| 56 | `data/situations/origin/battle_of_shinto/battle_of_shinto.json` | `battle_of_shinto` / 新都之战 | ✅ | 无卡点。 |
| 57 | `data/situations/origin/calm_before_storm/calm_before_storm.json` | `calm_before_storm` / 暴风雨前的宁静 | ✅ | 无卡点。 |
| 58 | `data/situations/origin/curse_of_angra_mainyu/curse_of_angra_mainyu.json` | `curse_of_angra_mainyu` / 安哥拉·曼纽的诅咒 | ⚠️ | 声明空 `funcs` 引擎系统约定效果名 `"forbid_noble_phantasm"`（L101 ↔ `ForbidNoblePhantasmEffect.gd:10`），编辑器无系统效果名候选/提示。 |
| 59 | `data/situations/origin/gate_of_hell/gate_of_hell.json` | `gate_of_hell` / 身处地狱之门 | ⚠️ | 非容器参数内嵌单对象 `desc` 2 处：`array_length.arr`（L33 `get_active_players_id`）与 `foreach_func.arr`（L126 `get_property`）；UI 可显示/编辑已有卡，从零拖积木会编码成等价的前置 `var_index` + `self_var`。 |
| 60 | `data/situations/origin/heavens_feel/heavens_feel.json` | `heavens_feel` / 天之杯 | ⚠️ | 非容器参数内嵌单对象 `desc` 2 处：`array_length.arr`（L33）与 `foreach_func.arr`（L126），同上。 |
| 61 | `data/situations/origin/hope_for_future/hope_for_future.json` | `hope_for_future` / 对未来的憧憬 | ✅ | 无卡点。 |
| 62 | `data/situations/origin/killer_in_miyama/killer_in_miyama.json` | `killer_in_miyama` / 深山町的杀人魔 | ✅ | 无卡点。 |
| 63 | `data/situations/origin/night_of_fate/night_of_fate.json` | `night_of_fate` / 命运之夜 | ⚠️ | 非容器参数内嵌单对象 `desc` 1 处：`array_length.arr`（L33 `get_active_players_id`）。 |
| 64 | `data/situations/origin/outrage/outrage.json` | `outrage` / 怒不可遏 | ✅ | 无卡点。 |
| 65 | `data/situations/origin/perfect_flow/perfect_flow.json` | `perfect_flow` / 完美的流动 | ✅ | 无卡点。 |
| 66 | `data/situations/origin/shadow_of_angra_mainyu/shadow_of_angra_mainyu.json` | `shadow_of_angra_mainyu` / 安哥拉·曼纽的阴影 | ⚠️ | 声明空 `funcs` 引擎系统约定效果名 `"forbid_noble_phantasm"`（L101 ↔ `ForbidNoblePhantasmEffect.gd:10`），编辑器无候选/提示。 |
| 67 | `data/situations/origin/substance_of_angra_mainyu/substance_of_angra_mainyu.json` | `substance_of_angra_mainyu` / 安哥拉·曼纽的实质 | ⚠️ | 声明空 `funcs` 引擎系统约定效果名 `"forbid_noble_phantasm"`（L101 ↔ `ForbidNoblePhantasmEffect.gd:10`），编辑器无候选/提示。 |
| 68 | `data/situations/origin/turnaround/turnaround.json` | `turnaround` / 转机 | ✅ | 无卡点。 |

### 6.6 令咒（1 张）与标签表（1 个）

| # | 文件路径 | 内部名 / 牌名 | 结论等级 | 具体卡点与精确位置（`file_path:line`） |
| ---: | --- | --- | :---: | --- |
| 69 | `data/command_spells/normal_command_spell.json` | `normal_command_spell` / 令咒 | ✅ | 无卡点（含 `select_location`、`schedule_effect_on_time_point` 等全部选项均可纯 UI 从零实现；附注 `load_command_spell.gd:23` 仅将其作为默认通用令咒入口）。 |
| 70 | `data/tag_list.json` | `tag_list` / 标签表（20 条） | ✅ | 无卡点（`shape: "array"` + `item: "tag"` 全键覆盖且通过校验；数据质量附注：L1 存在重复条目 `{"name_list":["间桐"],"tag":"matou","type":"master_tag"}` 出现 2 次，且未收录 `angra_mainyu`）。 |
