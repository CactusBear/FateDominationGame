# JSON 编辑器（json_maker）与游戏实现对齐及全量卡牌可建性补齐规格

> **状态**：已定稿（可直接拆实施票）  
> **所属探索地图**：[JSON 编辑器与现有实现对齐及全量卡牌可建性核查](https://github.com/CactusBear/FateDominationGame/issues/2)（`#2`）  
> **前序依据**：
> - R1 [01-schema-loader-validator-export.md](./01-schema-loader-validator-export.md)（[#7](https://github.com/CactusBear/FateDominationGame/issues/7)）
> - R2 [02-operations-effects-enums.md](./02-operations-effects-enums.md)（[#4](https://github.com/CactusBear/FateDominationGame/issues/4)）
> - R3 [03-codec-and-ui-buildability.md](./03-codec-and-ui-buildability.md)（[#6](https://github.com/CactusBear/FateDominationGame/issues/6)）
> - R4 [04-card-by-card-coverage-matrix.md](./04-card-by-card-coverage-matrix.md)（[#5](https://github.com/CactusBear/FateDominationGame/issues/5)）
> - G1 双向对齐决议（[#8](https://github.com/CactusBear/FateDominationGame/issues/8)，D1–D9）
> - G2 规格定稿与交接边界（[#3](https://github.com/CactusBear/FateDominationGame/issues/3)，S1–S5）

---

## 0. 目标、验收口径与范围边界

### 0.1 终极目标
使 `json_maker` 与游戏现有规则实现（全套加载器、222 个 `operations/*.gd`、`BoardPowerQuery` 只读解释器、7 个内置效果类及隐藏魔术约定、联机大厅校验链与目录导出协议）**严格对齐**，并达到：
1. **纯 UI 从零可建**：`data/` 下全部 **69 张现网卡牌**均可仅通过编辑器 UI 从零构建出规则行为语义等价的卡牌并正常保存（不要求空白/键序/变量编号逐字节一致）；
2. **零透传盲区**：不把“未知键原样透传”或“退回 raw 块”算作支持，且彻底消除“右侧只读 `JsonView` + 提示去右边 JSON 改”的死胡同；
3. **有限规则枚举严格可发现**：所有有限规则枚举与内置约定值均由 UI 提供与源码同步的候选，仅自由业务命名允许手填。

### 0.2 Out of Scope（明确不纳入本规格实施）
- 自制卡 `_extra` 额外字段容器与逐字段存档开关（见 `docs/replay/设计与实施方案.md:45-47`，属回放存档协议扩展，另案处理）；
- `data/selection_modes.json` 的独立可视化编辑页（本规格仅消费其职阶配置作为候选输入）；
- 7 张现网从者官卡磁盘缺失 `*_header.png` 的美术补图/数据清理（归为现网美术资源债务，编辑器按 D5 降级为警告不阻断保存）。

---

## 1. 已锁定决策总索引（D1–D9 & S1–S5）

| 编号 | 议题 | 锁定结论 |
| :--- | :--- | :--- |
| **D1** | 单对象 `desc` 写法收敛 | 容器参数里的单对象 `desc` 解码时统一提升为单步 `script`（数组）呈现与回编；非容器 `desc` 保留等价 `var_index` 拖拽，并修复 `json_codec` 回编传入临时 `[]` 丢前置步骤缺陷。 |
| **D2** | `data/tag_list.json` 处置 | 从编辑器可新建/可编辑种类移除（尊重其为游戏启动覆写的派生缓存）；保留卡内 `tags` 编辑，将 `tag.type` 升级为 9 选 1 枚举下拉。 |
| **D3** | 令咒目录与 `MatchDataCatalog` 冲突 | 编辑器新建令咒统一按一卡一子目录输出 `data/command_spells/{card_name}/{card_name}.json`；**同时**加固 `MatchDataCatalog` 防止平铺旧令咒互污染（不强迫立刻迁移现有 `normal_command_spell.json`）。 |
| **D4** | 言峰绮礼 `known_info` 与内置效果/魔术键 | 不重构底层机制；将 `known_info`、10 项内置规则效果名、`defeat` Buff、`_values` 常用规则键、`action_requirements` 收敛为游戏代码单一常量源，供编辑器动态反射成候选。 |
| **D5** | 五组遗留分叉清理 | ① 编辑器废弃并拦截 `self_var + sub_func`（`method`）；② 隐藏内部操作 `pay_magic`；③ `option.select_cards` 统一走动态 `candidates` 积木并修空数组短路；④ 内嵌 `event` 复用独立 `load_event.gd`、编辑器补 `servant.specials.COMMAND_SPELLS`（写数组、读兼容单字符串）；⑤ 未变更的缺失旧原图降级为警告。 |
| **D6** | 校验口径单一真相源 | 编辑器保存校验直接调用游戏侧权威检查器（`EffectDescriptorCheck`、`BoardPowerQuery.supports_descriptor`、`AllOperations.TABLE`、跨平台路径检查等）并提供「联机大厅预检」（`RoomDataValidator` + `RuleLoopAnalysis`）；明确区分**阻断级错误**与**规范级警告**。 |
| **D7** | 通用对象扩展字段范围 | 按 `BaseObject` / `BaseCard` / 顶层卡继承树全量补齐 `values`（支持标量与 `BaseNumber`）、`alias_names`、`keywords`、`initial_zone`/`initial_count`、`requires` 及 `servant.specials.ATTACKS` 内联攻击牌字典。 |
| **D8** | 双面卡 `faces`、导出干净化与 `JsonView` | 打通双面卡 `faces` 多面编辑与图片/校验闭环；`blank()` 只写必填键、消除 `faces: ""`/`zoom_kind: ""` 污染、`attack` 设默认 `category`、`event`/`situation` 暴露可选 `pack`、按图位设默认 `zoom_kind`、修 `pending_images` 同名异图冲突；维持 `JsonView` 只读定位，彻底消灭全部“去右边改”死胡同。 |
| **D9** | 局部规则与字段边界 | `effect.options` 与 `funcs` 互斥二选一并隐藏无关选项字段；非局势/事件隐藏或提示 `power_query` 不生效；`set_property` 拆 `object_writable_property` 按 `replay_state_policy.gd` 过滤；同步修正游戏侧 `select_location.target_slot = "move_target"` 口径分歧并合并御主自定义战区；收紧 `effect.cost`、`count`、`min/max`、`range_field`、`climax_round` 边界。 |
| **S1** | 文件大小钩子与解耦拆分 | 设 **Phase 0** 前置按职责拆分 `json_maker.gd`（64.5 KB）与 `json_maker_ui.gd`（187.8 KB）至钩子 20,000 字节上限内，再做功能增量。 |
| **S2** | 复杂控件交互形态与原型 | `build_effect.effect_data` 与双面卡 `faces` 统一复用现有 `build_card.card_data` 面包屑子页栈编辑；复合 `log_filter` 采用结构化条件行构造器；不开单独 `wayfinder:prototype` 票。 |
| **S3** | 游戏侧变更上限与兼容边界 | 游戏侧变更严格限定为 **4 项最小协同改动**（见第 3 章），确保现网 69 卡与既有存档零规则指纹破坏。 |
| **S4** | 折叠盒命名与内置教程兼容 | 保留原内部标识折叠盒（「程序用的名字」）以兼容 `json_maker/tutorials/artoria_pendragon.json` 第 51 行，独立拆出「扩展属性」与「联机依赖」折叠盒；教程仅做最小必要文字核验且不膨胀体积。 |
| **S5** | 实施分期与回归验收 | 按 **Phase 0–3** 四期推进；Phase 3 采用临时 `godot --headless` 验收脚本（按 `AGENTS.md` 跑完即删）覆盖全部 69 卡与 6 类新建导出闭环。 |

---

## 2. 架构解耦与文件大小钩子合规方案（Phase 0）

### 2.1 硬约束基线
- `tools/hooks/file_size_config.json` 强制单文件不超过 `5000 tokens × 4 bytes = 20,000 字节（~19.5 KB）`；仅 `scripts/system/global/all_operations.gd` 与 `json_maker/types.json` 在 `skip_exact_paths` 豁免。
- 当前超标/逼近上限文件：
  - `json_maker/json_maker_ui.gd`：**187.8 KB（4,579 行）**
  - `json_maker/json_maker.gd`：**64.5 KB（1,663 行）**
  - `json_maker/tutorials/artoria_pendragon.json`：**42.5 KB（1,706 行）**
  - `json_maker/json_codec.gd`：**15.7 KB（422 行）**

### 2.2 推荐拆分边界（每个拆出脚本目标 ≤ 14–16 KB）

#### A. `json_maker/json_maker.gd` 核心层拆分（保持对外 facade 不变，降低 UI 改造抖动）
| 子模块建议路径 | 职责边界 |
| :--- | :--- |
| `json_maker/json_maker.gd` | 顶层门面与状态持有（`types` 加载、对外 API 转发）。 |
| `json_maker/core/schema_registry.gd` | `kinds`/`items` 继承解析、`blank()`/`blank_required()` 最小必填构造、卡包与默认字段推导。 |
| `json_maker/core/reflection_catalog.gd` | 操作/参数/默认值/返回值反射（统一用 `_load_op_script()`）、时点/属性/职阶/玩家键/对象可读与可写属性/内置规则常量动态反射、类型匹配 `type_fits()` 与单一真值 `has_result()`/`result_of()`。 |
| `json_maker/core/card_validator.gd` | 保存校验与一键「联机大厅预检」：桥接 `EffectDescriptorCheck`、`BoardPowerQuery.supports_descriptor`、`AllOperations.TABLE`、`RoomDataValidator`、`RuleLoopAnalysis`、跨平台路径检查、分类型 `identity_issues` 及错误/警告分层。 |
| `json_maker/core/export_packager.gd` | 路径建议 `suggest_path`/`folder_for`、`images_of`（含 `faces` 与内联攻击牌递归）、`place_images`（支持跨目录同名异图隔离、`res://` 保留与未变更缺失原图降级警告）、`card_files`/`zip_files`。 |

#### B. `json_maker/json_maker_ui.gd` 界面层拆分
| 子模块建议路径 | 职责边界 |
| :--- | :--- |
| `json_maker/json_maker_ui.gd` | 场景节点绑定、主框架生命周期、顶部操作栏、`dirty` 保护与总协调。 |
| `json_maker/ui/subpage_stack.gd` | 统一面包屑子页栈管理（承接本体卡、子牌、`build_card.card_data`、`build_effect.effect_data` 与双面卡 `faces[i]` 的多层入栈/返回/刷新）。 |
| `json_maker/ui/card_form_panel.gd` | 中间卡面表单渲染：基础字段、内部名折叠盒（保留教程兼容）、新建的「扩展属性」与「联机依赖」折叠盒、子牌/子列表增删改复制（含 `map_area.locations`）、卡面 `number` 展开控件。 |
| `json_maker/ui/effect_editor_panel.gd` | 效果列表、`options`/`funcs` 互斥切换、`power_query` 适用卡种显隐、`effect_numbers` 共享/浮点/孤儿管理、`option` 表单与 `activation_requirements`。 |
| `json_maker/ui/block_canvas.gd` | 积木画布渲染、C 形容器（含单步提升后的 `script`）、`queue_optional_effect_for_players` 混合嘴、`if` 条件块、`qty` 下标选择、变量/结果胶囊与 `field_stacks` 统一注册。 |
| `json_maker/ui/block_palette_dnd.gd` | 左侧积木箱分类/搜索、按作用域（`funcs` vs `power_query`）过滤、拖拽类型门禁反馈。 |
| `json_maker/ui/slot_editors.gd` | 通用空位控件：`choice`（支持清空与未知值提示）、`list` 增删改、`cost`、`number`、`card_data`/`effect_data` 入口、复合 `log_filter` 入口。 |
| `json_maker/ui/issues_and_export_bar.gd` | 校验错误/警告分层展示面板、一键「联机大厅预检」结果视图、保存/打包/选图交互。 |
| `json_maker/ui/card_wizard.gd` | 「生成牌向导」（扩展牌区支持 `master_skills`/`servant_skills`/`out_of_game.*`/`side.*`，支持选择目标选项下标）。 |
| `json_maker/ui/tutorial_runner.gd` | 教程状态机与步骤检查器（保持对 `artoria_pendragon.json` 现有步骤断言兼容）。 |

#### C. `json_maker/json_codec.gd`
- 当前 15.7 KB，若加上 `desc` 提升与回编修复、`if` 条件保留与递归占位符检测后接近 19 KB，则拆为 `json_codec.gd`（解码/折叠 + 入口）与 `json_codec_encode.gd`（回编 + 占位符分析）。

---

## 3. 最小游戏侧协同改动清单（严格上限：仅 4 项）

本规格严格限定游戏侧仅允许触碰以下 4 处，确保对现网 69 卡、联机内容指纹及既有存档**零破坏**：

### 3.1 建立规则内置约定单一常量源（零运行时行为变更）
- **目的**：消除 D4 与 R2 查出的“散落硬编码导致编辑器 0 候选”问题。
- **改动**：新增轻量的只读常量注册脚本（如 `scripts/system/global/rule_conventions.gd`，或在已有权威模块中集中暴露常量数组/字典），由游戏现有代码引用或与现有类保持同步：
  1. **10 项内置规则效果名**（含中文说明与适用挂载点）：
     - 来自 `scripts/system/effects/*.gd`（7 项）：`cannot_play_cards`、`counts_power_while_concealed`、`excluded_from_battle_win_determination`、`forbid_noble_phantasm`、`forbid_special_attack`、`never_counts_power`、`no_location_benefit`；
     - 此前散落硬编码（3 项）：`area_locked`（`SetLocation.gd:179`）、`cannot_gain_magic`（`CanGainMagic.gd:15`）、`cannot_gain_magic_from_<source>` 模板及已用源 `workshop`（`CanGainMagic.gd:17`）；
  2. **内置系统 Buff 名**：`defeat`（`DefeatBuff.DEFEAT_BUFF_NAME`）；
  3. **动态玩家数据契约键**：`known_info`（附视野契约说明，与 `SetPlayerData.gd:41-43` / `game_data_manager.gd:8-22` / `view_builder.gd:61` 对应）；
  4. **`_values` 常用规则魔术键**：`bound_upgrade_skill`（`matching_filter.gd:94-102`）、`awaken_last_round`（`AwakenSkill.gd:23-25`）；
  5. **`action_requirements` 内置要求名**：`command_spell_used`（`action_rules.gd:16`）；
  6. **支付用途 `payment_purpose` 枚举**：`regular_play`、`effect_cost`、`move`、`effect_attack`、`effect_skill`；
  7. **`tag.type` 9 项枚举**：`attack_tag`、`buff_tag`、`effect_tag`、`event_tag`、`master_tag`、`situation_tag`、`skill_tag`、`servant_tag`、`others_tag`；
  8. **`select_location.target_slot` 枚举**：`""`、`"unlimited"`、`"move_target"`。
- **兼容影响**：纯静态只读表，零运行时变更、零指纹变更、零存档影响。

### 3.2 加固 `MatchDataCatalog` 平铺令咒目录收集（`scripts/net/content/data_catalog.gd`，当前 9.5 KB）
- **现状缺陷**：`data_catalog.gd:101-112` 按 JSON 所在目录收集全部文件进 `entry.files`；若 `data/command_spells/` 下同时存在平铺的 `normal_command_spell.json` 与新增的 `foo.json`（或子目录），会互相污染 `files` 与 `entry.hash`。
- **改动**：当某个 JSON 直接位于 `category` 根目录（平铺文件，如 `command_spells/<name>.json`）而非独立子目录时，仅收集该 JSON 自身及其声明引用的局部图片文件（不扫同目录其他 JSON 或无关文件）；子目录形式（`command_spells/<name>/<name>.json`）保持按目录收集。
- **兼容影响**：对于当前仅有单个 `data/command_spells/normal_command_spell.json` 的环境，计算出的 `entry.files` 与 `entry.hash` **100% 保持不变**。

### 3.3 统一内嵌 `event` 加载逻辑（`scripts/system/global/load_game_entities.gd:169-187`，当前 10.3 KB）
- **现状缺陷**：`load_game_entities.gd` 构造御主 `specials.EVENTS` 内嵌事件时与独立 `load_event.gd:45-69` 分叉，完全漏读 `shown_name`、`zoom_kind`、`card_back_img` 与 `LoadHelper.load_object_extras()`（`values`/`alias_names`/`faces`/`keywords`/`initial_zone`/`initial_count`）。
- **改动**：让 `load_game_entities.gd` 的内嵌事件加载直接复用 `LoadEvent`（或抽取公共构建函数），补齐上述全部字段读取。
- **兼容影响**：现网 69 卡内嵌事件未含新字段，对现网卡与既有存档零影响。

### 3.4 统一 `select_location.target_slot = "move_target"` 查询与提交口径（`area_action_rules.gd` / `choice_queries.gd`，10.2 / 12.0 KB）
- **现状缺陷**：候选查询（`scripts/system/area_action_rules.gd:195`）与提交校验（`scripts/system/effect_manager/choice_queries.gd:263`）对 `target_slot == "move_target"` 的合法性判定存在口径分歧。
- **改动**：让候选查询与提交校验走同一判定谓词，确保“查得出的候选必然提交通过，提交通过的必然在候选内”。
- **兼容影响**：纯修补边界不一致 bug，现网 69 卡无行为回归。

---

## 4. Schema、操作元数据与动态反射规范（`types.json` + 反射层）

### 4.1 顶层文件种类与路径配置调整
1. **移除 `tag_list`**：从 `types.json.kinds` 移除可新建/可编辑顶层种类 `tag_list`（D2）；标签候选改为扫描各卡 `tags` 列表并可选兼容读取已有 `data/tag_list.json` 缓存。
2. **`command_spell` 改为子目录模式**：`types.json:674-682` 由 `"file": "file"` 改为 `"file": "folder"`、`"folder_name": "{identity}"`（输出 `data/command_spells/{card_name}/{card_name}.json`，D3）。
3. **`attack` 路径默认兜底**：为 `attack` 补充 `"pattern_defaults": {"category": "non_basic"}` 并在新建/保存时明确展示 `category`（`basic` / `class` / `non_basic`），消除默认空串导致无法推导路径的问题（D8）。
4. **`event` 与 `situation` 暴露可选 `pack`**：允许作者指定卡包目录名（默认 `origin`），写入路径 `data/events/{pack}/{identity}/{identity}.json` 与 `data/situations/{pack}/{identity}/{identity}.json`（`pack` 仅用于目录推导，不作为多余运行键污染 JSON，或仅作编辑器路径元数据）。

### 4.2 全继承树字段与必填项补齐（D7 + A5）
1. **必填项修复（A5，防进游戏崩溃）**：
   - `attack.attributes` 补标 `required: true`；
   - `attack.effects` 补标 `required: true`（内嵌与独立统一）；
   - `event.effects` 补标 `required: true`（内嵌与独立统一）。
2. **按继承树全量补齐扩展字段（零透传盲区）**：
   - `values`（`control: "dict"`，支持标量与 `BaseNumber`）：补齐至全部 9 类 `BaseObject`（新增 `master`、`servant`、`attack`、`event`、`situation`、`command_spell`、`thing`，保留已有 `skill`/`upgrade_skill`/`buff`）；
   - `alias_names`（`control: "lines"`）：补齐至 `master`、`servant`（使 9 类齐全）；
   - `keywords`（升级为带候选的词条多选/可添控件）：补齐至全部 7 类 `BaseCard`（新增 `event`、`situation`、`command_spell`、`thing`）；
   - `initial_zone`（绑定 `player_zone_path` 候选）与 `initial_count`（非负整数）：补齐至全部 7 类 `BaseCard`（新增 `skill`、`upgrade_skill`、`event`、`situation`、`command_spell`、`thing`）；
   - `requires`（联机内容依赖列表 `[{category, name|query}]`）：补齐至全部 6 类顶层卡（`master`、`servant`、`attack`、`event`、`situation`、`command_spell`）；
   - `servant.specials.COMMAND_SPELLS`：补齐声明（与 `master.specials.COMMAND_SPELLS` 一致：UI 统一写出字符串数组，加载与校验兼容旧单字符串，D5）；
   - `servant.specials.ATTACKS`：兼容两种元素形态——卡库引用字符串（`deck_ref`）或内联攻击牌字典（`attack` 子对象），内联字典同步纳入表单编辑、校验与图片打包；
   - `tag.type`：从纯 `text` 改为 9 选 1 枚举下拉（反射自 3.1）；
   - 普通 `skill` 补充可选 `is_awakened`（默认省略即 `true`，归入扩展属性）。
3. **表单折叠分组规范（S4）**：
   - **基础卡面区**：核心展示名、图片、数值、类型、效果等；
   - **「程序用的名字」折叠盒**（保留原名以兼容 `artoria_pendragon.json` 教程第 51 行）：仅放内部标识字段（`*_name`、`card_name` 等）；
   - **「扩展属性」折叠盒**（新建）：放 `values`、`alias_names`、`keywords`、`initial_zone`、`initial_count`、`faces`、`is_awakened` 等；
   - **「联机依赖」折叠盒**（新建，仅 6 类顶层卡）：放 `requires`。

### 4.3 操作元数据、反射与类型门禁规范
1. **补齐 `queue_optional_effect_for_players` 容器声明（P0）**：
   - 在 `types.json:2361-2365` 补充 `"script": ["funcs"]` 与 `"kinds": {"options": "options"}`，使 [contain_third_party.json:127-169](<data/events/origin/contain_third_party/contain_third_party.json#L127-L169>) 可完全可视化编辑与从零构建。
2. **隐藏运行期内部操作与参数（P0 + D5）**：
   - 在反射层全局过滤内部运行期形参：`context`（33 个操作）、`source_context`（`clone_object`）、`expected_player` / `expected_magic`；不展示给卡牌作者，回编时尾随内部默认参自动省略；
   - 将 `pay_magic` 标记为运行期内部操作，从积木箱隐藏（已有卡若误写则在校验中提示改用 `edit_magic`）。
3. **统一 `no_result` 与 `blocks[x].result` 单一真值（P1）**：
   - 废弃独立手写的 `no_result.funcs` 列表，统一以操作反射返回值 + `blocks[x].result` 覆写为唯一真值（`result == "none"` 即无结果）；
   - 修正 3 个真实有返回值却误入 `no_result` 的操作（`deal_player_cards -> Dictionary`、`defeat -> bool`、`remove_defeat -> bool`），补齐 15 个缺失返回类型声明的操作，修正 3 个威力计算块统一为无结果；
   - `_reflect_return()` 改用 `_load_op_script()` 替代 `load()`，消除缓存陈旧问题。
4. **修复 4 处非字面量默认值反射边界（P1）**：
   - 重点保护 `edit_card_attributes.set_attributes = [""]`：UI 空/未修改态绝不回写成 `[]`（否则清空卡牌全部属性），应区分“不替换（省略或保持哨兵）”与“显式设为指定属性列表”；
   - 正确解析 `hide_true_name.hidden_areas = DEFAULT_HIDDEN_AREAS`、`release_true_name.shown_areas = DEFAULT_SHOWN_AREAS`（并把这两者的 `kinds` 升级为区域路径**数组**多选控件，补 `servant._specials.*`）以及 `while_func.max_iterations = MAX_ITERATIONS`。
5. **修复类型门禁 59 处官方卡牌误判（P1）**：
   - 泛型数组取值支持：`get_card_by_index_fr_arr`（以及 UI 的「展开数组」）不再写死 `Array[BaseCard] -> BaseCard`，支持根据输入数组元素类型推断输出（至少允许任意 `Array` 输入并返回 `Variant`/推断类型）；
   - 修正 `_is_subclass()` 在运行时动态向下收窄场景（如 `get_eff_source_card` 返回 `BaseCard` 填入期望 `BaseHandCard` / `BaseSkill` 的空位）的误拦截：允许父类 `BaseCard`/`BaseObject` 接入其子类空位（仅对明确不兼容的平级类型如 `int` vs `BaseCard` 强拦截，必要时给出柔和提示）；
   - 修正 `types.json:2820` 对 `preview_hidden` 的类型误标（实为 `Array[bool]`，非 `Array[BaseCard]`）。

### 4.4 全部有限规则枚举严格可发现清单（D4 + R2）

| 枚举/参数 | 同步来源 | 必须补齐内容 |
| :--- | :--- | :--- |
| **内置规则效果名（10 项）** | 3.1 常量源 | 接入 `items.effect.effect_name`（提供可选下拉/预设按钮 + 允许自由命名）及 `card_has_effect` / `board_has_effect` / `player_buffs_have_effect` / `map_area_has_effect` 的 `effect_name` 候选（且跨卡收集）。 |
| **内置系统 Buff 名** | 3.1 常量源 | `defeat` 纳入 `internal_name_sources.buff_name`（且跨卡收集）。 |
| **时点分组** | `time_points.gd` | `time_point_groups` 补入 6 个落入「未分类」的新增时点：`player_number_changed` / `self_*` / `others_*` 与 `skill_awakened` / `self_*` / `others_*`。 |
| **职阶 `servant_class`** | `data/selection_modes.json` + 已加载从者/职阶攻击牌目录 | 至少内置 7 常规职阶 + 已实装 `avenger`（及 `foreigner` / `mooncancer`），支持动态并集扫描与允许输入新特殊职阶。 |
| **关键词 `keywords`** | `ApplyCardKeywords` | 反射 `TRUE_NAME_RELEASE`（`true_name_release`），提供带候选的词条编辑控件。 |
| **日志类型 `log_filter` & `record_log`** | `GameLog` / 事实脚本 | 补齐 6 种缺失类型（`player_number_changed`、`skill_awakened`、`servant_assigned`、`phase_skipped`、`root_rolled_back`、`room_management`）；`record_log.type` 绑定日志类型候选、`record_log.place` 绑定 `area_name` 候选。 |
| **日志字段 `log_field` / `log_number_key`** | `GameLog` 写入键 | 补齐高频规则查询键：`spent`、`purpose`、`now`、`key`、`before`、`after`、`extra`、`concealed`、`forced`、`from_index`、`limit`、`drawn`、`hand_before`、`deck_before`、`count`、`powers`、`has_out`、`out_players`、`field`、`source_name`、`option_index`、`time_points`、`is_move`、`shown_count`、`hidden_count`、`card_names`、`viewers`；`log_number_key` 补 `spent`/`before`/`after`/`limit`/`hand_before`/`deck_before`。 |
| **玩家数据键** | `GameData.new_player_data()` + 3.1 | ① 删除 2 个幽灵键 `current_time_points` / `dynamic_time_points`；② `player_number_key` / `player_countable_key` 显式纳入 3 个初值 `null` 的数字键（`hand_limit`、`magic_limit`、`score_min`）；③ `player_key` 纳入 `known_info`（带视野契约提示）。 |
| **对象属性（读写分离）** | `base_*.gd` + `replay_state_policy.gd` | ① `object_classes` 补 `base_func.gd`；② `set_property` 独立使用 `object_writable_property`，按 `replay_state_policy.gd` 过滤掉未登记字段、`RUNTIME_FIELDS`、`birth_only`（如 `_from_ref`、`_from_value`、`_runtime_context`、`_servant_class`）；③ `property_sources` 过滤底层 `_model`；④ 补齐 `property_names` 常用中文名（优先 `_ignore_limit`、`_printed_benefit`、`_self_vars` 等）。 |
| **其余完全缺控件的有限枚举** | 各自规则源码 / 3.1 | `skip_phase.phase_name`（`prepare`/`outpost`/`action`/`battle`）、`restrict_abilities.phase_mids`（`prepare_phase`/`outpost_phase`/`action_phase`/`battle_phase`，多选）、`initial_zone`（`player_zone_path`）、`get_by_tag.tag`（`card_tag`）、`create_func.func_name`（222 常规操作名）、`action_requirements`（`command_spell_used`）、`payment_purpose`（5 枚举值）、`power_source_tag`（补 `power`/`total_power_bonus`/`card_power`）、`dict_key`（补 `_values` 常用规则键 `bound_upgrade_skill`/`awaken_last_round` 与 `known_info` 常用子键 `servant_class`）、`magic_source`（动态反射地图 `_magic_source`）、`card_zones`（扩展支持 `master_skills`/`servant_skills`/`out_of_game.*`/`side.*`）、`param_names`（补齐 57 个缺失业务形参译名并清 11 个旧名）。 |

---

## 5. 编解码器（`JsonCodec`）规范

1. **容器参数单对象 `desc` 自动提升为单步 `script`（D1 + B-01）**：
   - 在 `json_codec.gd` 解码阶段，当参数被声明在操作的 `script` 容器列表（如 `for_func.body`、`foreach_func.body`、`while_func.body`、`queue_optional_effect_for_players.funcs` 等）且实际 JSON 值为单步操作字典 `{"func_name": ...}` 时，**统一包装并解码为单步 `{"s": "script", "nodes": [...]}`**；
   - UI 按标准 C 形容器渲染编辑，回编为规范单元素数组 `[{...}]`（语义与单对象完全等价，彻底解决库丘林与安哥拉曼纽 4 处循环体隐身）。
2. **修复非容器 `desc` 槽回编丢失前置步骤（D1 + B-02）**：
   - `_encode_slot` 处理 `s == "desc"` 时，不得传入丢弃的临时数组 `[]`；当 `desc` 内部含嵌套 `block` 槽需要前置步骤时，必须将前置步骤正确写入外层指令流（或按引用提升为外层 `var_index`），确保零静默丢步、零悬空 `self_var`。
3. **修复 `if` 块内子节点行内 `cond` 回编静默丢失（B-09）**：
   - 当 `if` 块携带外层 `forced_cond` 且内部子节点本身还有独立行内 `cond` 时，回编不得丢弃子节点条件，应组合或保留嵌套条件（或用 `and`/嵌套 `if` 语义等价表达）；空 `if` 块不输出无意义死代码。
4. **废弃 `method`（`self_var + sub_func`）块（D5 + B-22）**：
   - 编解码不再提供 `method` 构造能力；若读入历史含 `sub_func` 的非法 JSON，解码为只读错误标记并由校验阻断提示迁移。
5. **修复 `_has_placeholder` 浅层检测（B-10）**：
   - `_has_placeholder` 递归检查数组与普通字典的值，防止数组内嵌字典带 `self_var` / `number_index` / `option_quantity_index` 时漏识别。
6. **空字典与数组构造兜底**：
   - 支持在 `dict` / `clone_object` 等需要空字典 `{}` 或自由键值字典的参数位纯 UI 构造（解决言峰绮礼 `clone_object({})` 无法纯 UI 构造问题）。

---

## 6. 校验单一真相源与目录/图片导出闭环规范

### 6.1 校验单一真相源架构（D6）
- **实时/保存校验（`card_validator.gd`）**：直接调用游戏侧权威逻辑，不再另抄判断：
  - 普通 `funcs` / `options` / `activation_requirements` / `select_cards` / `select_players` 作用域 → 校验 `AllOperations.TABLE` + `EffectDescriptorCheck.runtime_supported`（**严禁 3 个威力块混入，严禁 `sub_func`，严禁未登记操作脚本**）；
  - `power_query` 作用域 → 严格调用 `BoardPowerQuery.supports_descriptor`（25 项只读白名单）；
  - 路径与文件名安全 → 复用 `RoomDataAssembler` 跨平台路径规则（禁 Windows 保留名 `CON/PRN/AUX/NUL`、尾随空格/点等）。
- **一键「联机大厅预检」按钮**：直接对当前编辑卡（内存态）运行 `RoomDataValidator` + `RuleLoopAnalysis`（含嵌套深度 ≤ 128、文件大小 ≤ 64 MB、死循环/访问预算检查、`requires` 依赖解析检查），把结果直观展示在校验栏中。

### 6.2 阻断级错误 vs 规范级警告分层清单

#### 阻断级错误（拦截保存）
1. **必填与结构**：缺失 `required: true` 键（含补标后的 `attack.attributes`、`attack.effects`、`event.effects`）；
2. **修复 `_check_effect_shape`（A6 + D9）**：
   - 严格区分互斥两态：含 `options` 键则必须为非空数组（禁止空 `options: []` 与 `funcs` 混用）；不含 `options` 键则必填 `funcs` 数组；
   - 移除错误提前 `return`，保证 `power_query` 与 `_check_number_refs` 始终执行；
3. **作用域与操作白名单（A1–A4）**：`funcs` 域禁威力块、`power_query` 域禁非白名单操作、全线禁 `sub_func`、禁未在 `AllOperations.TABLE` 登记的操作、参数个数检查含下界与上界（忽略内部隐藏默认参）；
4. **全树递归校验（A7–A10）**：递归校验 `option.select_cards.candidates` / `mandatory_candidates`、`select_players.candidates`、`faces[*]`（含每面字段与 `effects`）、`ask_player_option` / `queue_optional_effect_for_players` 嵌套 `options` 与 `funcs`、`build_card.card_data` 与 `build_effect.effect_data`；
5. **引用与边界校验（A9 + D9）**：
   - `number_index` 必须为 `0 <= i < effect_numbers.size()` 的整数（禁止负数），`effect_numbers` 每项严格验 `number` 数值类型、`can_change`/`is_pure_number`/`is_float` 布尔类型；
   - `option_quantity_index` 必须为合法选项下标；
   - `effect.cost` 为字典时 `type` 必须在 `cost_types` 白名单（当前仅 `command_spell`）且 `amount` 为正整数；
   - `thing.count >= 0`、`select_players.min >= 0 && min <= max`、`range_field` 非负、`is_climax == true` 时 `climax_round >= 1`、`zoom_kind` 在 `["card", "avatar", "token"]` 内、`tag.type` 在 9 选 1 枚举内；
6. **修正重名门禁（解除 B1/B2 误杀）**：
   - `identity_issues` **按对象种类隔离查重**（不再跨类型冲突，解除间桐樱技能/状态同名 `corrosion` 误杀）；
   - 允许同一张卡内多份同名 `skill` 与 `thing`（与 `types.json:3828` 及加载器一致，解除赫拉克勒斯 3 张 `twelve_labors` 误杀）；
7. **目录安全命名规范**：保留 `name_rules`（`^[a-z][a-z0-9_]*$`）作为作者内部名与跨平台目录安全门禁；新增/新选的本地图片文件必须存在。

#### 规范级警告（提示但不阻断保存）
1. 未登记在 `time_points.gd` 的自定义字符串时点（B5）；
2. 打开既有卡时未变更的磁盘缺失旧原图（如 7 张从者官卡缺失 `*_header.png`，D5）；
3. `RuleLoopAnalysis` 的 `constant_while` / `large_while` 潜在循环预警；
4. 在非 `situation`/`event` 卡种上配置了 `power_query`（运行时不生效，D9）；
5. 独立 `effect_numbers` 存在未被引用的孤儿条目。

### 6.3 新建与图片导出闭环规范（D8 + §4.2）
1. **`blank()` 干净化**：新建卡牌只写入必填键，可选空字段默认省略；彻底消灭 `"faces": ""`、`"zoom_kind": ""`、`"climax_round": 0`、`"initial_count": 0` 等类型污染与冗余键。
2. **双面卡 `faces` 全线接入图片与打包闭环**：`images_of`、`place_images`、`card_files`、`zip_files` 必须递归遍历 `obj["faces"][*]`（以及 `servant.specials.ATTACKS` 内联攻击牌、`build_card.card_data` 及其 `faces`），确保翻面图随卡复制并打入导出包。
3. **按图位自动设定默认 `zoom_kind`**：选图后不再写死 `"card"`——`header_img` 默认 `"avatar"`、`buff`/`thing` 默认 `"token"`、其余卡图默认 `"card"`（且未设时删键而非写 `""`）。
4. **修复 `pending_images` 同名异图冲突**：`pending_images` 键改为按目标字段路径/唯一槽位索引（而非裸文件名），不同目录选同名异图时不再误拒绝，保存时按规范目标文件名落盘。
5. **保留 `command_spell.card_img` 的 `res://` 路径**：若图片字段已是合法 `res://` 公共资源路径且用户未替换，`place_images` 保持原值不强行复制改名。

---

## 7. 纯 UI 控件与交互补齐规范（消灭全部 `JsonView` 只读死胡同）

**全局铁律（D8）**：右侧 `JsonView` 保持 `editable = false` 只读预览，**删除全部“请在右边 JSON 里改”提示文案**，所有结构必须具备纯 UI 增删改能力。

1. **统一面包屑子页栈（S2 + B-03 + B-05）**：
   - 将现有 `build_card.card_data` 的单层跳转升级为通用**多级面包屑子页栈**（如 `本体 > 技能: XX > build_effect > ...` 或 `本体 > 第 2 面`）；
   - **`build_effect.effect_data`**：在积木空位渲染「＋ 编辑内嵌效果 / ✎ <效果名>」按钮，点击入栈进入完整效果编辑页（表单 + 积木画布 + `effect_numbers` + `options`），彻底解决葛木宗一郎官卡阻断；
   - **双面卡 `faces_field.gd`**：列出每一面（含面序号、概要、复制本面、上移/下移、删除、**「编辑此面」**按钮），点击「编辑此面」入栈进入与主卡完全相同的卡面表单 + 效果列表 + 积木画布；复制面时深拷贝字段与 `effects`；
   - **`build_card.card_data`**：当 `card_type` 未填或由动态积木计算时不再锁死按钮，允许先选择编辑模板种类再打开子牌页。
2. **复合 `log_filter` 结构化构造器（R4 Top 1 偏差，影响 14 张官卡 / 32 处）**：
   - 为 `log_filter` 参数提供结构化编辑控件：顶部 `type` 下拉（含全部 32 种日志类型）+ 可增删的附加筛选条件行（`actor` / `target` / `place` / `object` / `tags` / `round` / `phase` / `data.<field>`，值支持字面量、变量 `self_var` 或常用枚举如 `actor = -1`「当前执行者」）。
3. **`dict_field.gd` 升级与 `list` 槽完整编辑（B-10 + B-17）**：
   - `dict_field.gd` 支持键名候选提示（如 `_values` 常用规则键）与多种值类型切换：**文本 / 整数 / 小数 / 布尔 / `BaseNumber` 数字对象（含 `can_change`/`is_pure_number`/`is_float`）/ 子列表 / 子字典**，满足所有 9 类 `BaseObject.values` 与 `clone_object({})` 场景；
   - `list` 槽编辑器（`_list_editor`）补齐**每项删除按钮**、上下调整与**从零新建空/多元素列表槽**入口（含在积木空位菜单一键切换为「列表」）。
4. **`option_quantity_index`（`qty` 槽）下标选择器（B-06）**：
   - 允许在 `qty` 槽点击切换对应的选项序号（从当前效果/积木的 `options` 列表动态列出「选项 1：<名>」「选项 2：<名>」…）；
   - 删除选项时自动清理其 `field_stacks` 并同步重排后续积木里受影响的 `option_quantity_index` 下标（若引用已删选项则标红报错）。
5. **卡面 `number` 控件与 `effect_numbers` 完善（R4 美狄亚阻断 + B-16）**：
   - 卡面 `control: "number"`（如技能 `cost`、攻击 `power`、事件 `score`）在数值输入旁提供可展开属性切换（`is_pure_number`、`can_change`、`is_float`），纯 UI 即可构造 [00005_medea.json:20](<data/servants/00005_medea/00005_medea.json#L20>) 的 `is_pure_number: false`；
   - `effect_numbers` 支持：① 在空位菜单中**复用已有 `number_index`**（共享引用）；② 切换/新建 `is_float: true`（动态调整 `SpinBox.step`）；③ 顶部/折叠面板查看并一键清理未被引用的孤儿数字条目；④ `_cost_editor` 允许修改 `can_change`。
6. **其余 P0/P1 控件修复**：
   - **`map_area.locations`（B-08）**：删除 `json_maker_ui.gd:1400-1404` 跳过 `location` 的硬编码分支，允许在御主自定义战区下直接增删改席位；
   - **`requirements_field.gd`（B-13）**：补充 `shown_note` 文本字段编辑；切换打出条件类型时不再无条件 `entry.clear()` 误删共有键；
   - **`select_location_field.gd`（B-20 + D9）**：槽位下拉反射自 3.1 常量；战区列表动态合并基础 `MapData.areas` 与当前御主 `specials.MAP_AREAS`，且支持输入自定义战区名；
   - **`select_cards_field.gd`（D5）**：统一服务动态 `candidates` / `mandatory_candidates` / `min` / `max`；当删除全部候选积木时删除 `candidates` 键而非留空数组 `[]`（避免短路旧静态分支）；
   - **`select_players_field.gd`（B-15 + B-23）**：关闭/删除时同步调用 `_forget` 清理 `field_stacks`；收紧 `min >= 0` 与 `min <= max`；
   - **`field_stacks` 接入 4 条主管道（B-15）**：将挑牌/挑人候选积木栈统一接入 `_fill_middle_numbers`、`_var_groups`（支持引用同串前序变量）、`_all_nodes_of_current`（防变量号碰撞）与 `_collect_issues`（必填空位拦截）；
   - **效果表单默认值与互斥模式（B-19 + D9）**：`_add_effect()` 默认不强开 `is_manual`/`once_per_game`/`source_bound`（改为全 `false` 或省略）；效果顶部提供「直接执行（`funcs`）/ 选项效果（`options`）」互斥切换，非选项模式隐藏 `max_choices`/`max_total_uses`/`reset_counts_each_round`/`consumes_source_resource`；非 `situation`/`event` 卡种隐藏 `power_query`（若已有历史内容则显示警告与清空按钮）；
   - **基础体验与安全兜底（B-23）**：`open_path` / `_new_card` 检查 `dirty` 并弹确认防误覆盖；子牌/效果/选项增加「复制」按钮与删除确认；`choice` 下拉支持清空可选项与高亮未知值；`range_field.gd` 禁止负数；积木箱与拖放严格区分 `funcs` 与 `power_query` 上下文。

---

## 8. 四期实施路线图与全量回归验收门槛

### 8.1 实施分期建议（可直接按期拆实施票）

| 期次 | 主题 | 核心交付范围 | 前置依赖 |
| :--- | :--- | :--- | :--- |
| **Phase 0** | **解耦筑底 + 4 项最小游戏侧协同改动** | ① 按第 2 章拆开 `json_maker.gd` 与 `json_maker_ui.gd`（必要时拆 `json_codec.gd`），全部脚本压入 20,000 字节钩子阈值内；<br>② 落地第 3 章 4 项最小游戏侧改动（单一常量源、`MatchDataCatalog` 加固、内嵌 `event` 统一、`move_target` 口径统一）。 | 无 |
| **Phase 1** | **P0 阻断清零 + 校验/编解码/导出核心对齐** | ① `JsonCodec`：容器单对象 `desc` 提升、普通 `desc` 回编修补、`if` 条件保留、废弃 `method`、递归 `_has_placeholder`；<br>② 校验单一真相源：接入 `EffectDescriptorCheck`/`BoardPowerQuery`/`AllOperations` 与一键大厅预检、修 `_check_effect_shape`、修 `identity_issues` 解除赫拉克勒斯与间桐樱保存阻断、全树递归校验、错误/警告分层；<br>③ 元数据与核心控件：`queue_optional_effect_for_players` 容器声明、补必填键、移除 `tag_list`、令咒子目录、`blank()` 干净化、修类型门禁 59 处误判与 `no_result` 单一真值、修 `qty` 下标/`map_area.locations`/`field_stacks`/卡面 `is_pure_number`/`pending_images`/默认 `zoom_kind`。 | Phase 0 |
| **Phase 2** | **复杂结构化控件 + 全量严格可发现枚举** | ① 面包屑子页栈承接 `build_effect.effect_data` 与双面卡 `faces`（含 `faces` 图片/校验/打包全闭环）；<br>② 复合 `log_filter` 构造器、`dict_field`（含 `BaseNumber`）与 `list` 槽增删、`effect_numbers` 共享/浮点/孤儿清理、`options`/`funcs` 互斥与折叠盒重构（保留内部名盒兼容教程）；<br>③ 全继承树扩展字段补齐 + `servant.specials.COMMAND_SPELLS` & 内联 `ATTACKS`；<br>④ 第 4.4 节全部有限规则枚举与 10 项内置效果/魔术键动态反射、屏蔽 33 操作 `context` 与 `pay_magic`、保护 4 处非字面量默认值、教程文案最小同步检查。 | Phase 1 |
| **Phase 3** | **全量自动化回归验收** | 现写临时 `godot --headless --path .` 验证脚本（按 `AGENTS.md` 跑完即删，不留常驻测试库），执行 8.2 全部验收门槛并核对 `check_file_size.py` 零超标。 | Phase 2 |

### 8.2 Phase 3 量化验收门槛（全部通过方可宣称完成）

1. **全量 69 张现网卡零误报 & 零透传盲区**：
   - 临时 headless 脚本遍历 `data/` 全部 69 张卡牌 JSON（御主 7、从者 8、攻击 24、事件 16、局势 13、令咒 1）：
     - `JsonMaker.validate()` 阻断级错误数 = **0**（7 张从者缺 `*_header.png` 仅出规范级警告，不阻断）；
     - 联机 `RoomDataValidator` 预检错误数 = **0**；
     - `types.json` 未声明未知键数 = **0**；
     - `JsonCodec` 解码 + 折叠 + 回编后 `raw` 块数 = **0**、`extra` 透传数 = **0**、容器内隐身 `desc` 数 = **0**、类型门禁合法连线误报数 = **0**。
2. **此前 8 份硬阻断文件定向逐项验收**：
   - `00006_kotomine_kirei.json`：`known_info` 与 `servant_class` 在下拉可发现，`clone_object({})` 可纯 UI 构造；
   - `00003_cu_chulainn.json` & `00008_angra_mainyu.json`：4 处容器单对象 `desc` 打开后在 C 形循环体中完整可见可改，保存后等价为规范数组；
   - `00007_kuzuki_souichirou.json`：`build_effect.effect_data` 可点击入栈完整编辑并从零新建，`cannot_gain_magic_from_workshop` 在候选可发现；
   - `00005_medea.json`：卡面技能费用可纯 UI 切换 `is_pure_number: false`；
   - `contain_third_party.json`：`queue_optional_effect_for_players` 的 `funcs` 与 `options` 均以积木/选项嘴可视化编辑；
   - `00007_heracles.json` & `00004_matou_sakura.json`：同卡 3 张 `twelve_labors` 与技能/状态同名 `corrosion` 均 0 误报正常保存；
   - `data/tag_list.json`：编辑器不再将其列为可新建/可编辑种类，卡内 `tags` 的 `tag.type` 具备 9 选 1 枚举下拉。
3. **6 类顶层卡新建 → 导出 → 游戏真实加载闭环**：
   - 用编辑器构造 6 类顶层新卡（`master` 含自定义战区+席位+内嵌事件、`servant` 含专属令咒、`attack` 含双面 `faces` 与翻面图与翻面 `effects`、`event`、`situation` 含 `power_query`、`command_spell` 子目录形态），保存到临时目录并分别跑 `LoadGame` 与 `MatchDataCatalog` + `RoomDataValidator`，全部加载通过且原通用令咒 `normal_command_spell.json` 指纹零变化。
4. **工程规范合规**：
   - `python tools/hooks/check_file_size.py` 对全部新增/修改文件 100% 通过；
   - `json_maker/` 全目录 grep 不再存在「请在右边 JSON 里改」或同类死胡同提示；
   - 教程 `artoria_pendragon.json` 在新折叠盒结构下全部步骤检查通过。
