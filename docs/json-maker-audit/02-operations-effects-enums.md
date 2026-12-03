# JSON 编辑器（json_maker）与游戏规则实现全量对齐审计报告：操作、内置效果与有限枚举

> 对应调研票：GitHub #4  
> 审计基准：「严格可发现」标准——所有有限规则枚举与内置约定值必须由编辑器提供与源码同步的候选，仅自由业务命名允许手填。  
> 调研方式：一手源码静态核查 + 自动化全量比对（覆盖全部 222 个操作脚本、7 个内置效果类、规则全局模块、回放策略表与 `data/` 全部卡牌 JSON）。

---

## 0. 全局量化摘要

| 审计域 | 核查对象 | 游戏源码真值 | `json_maker` 现状 | 关键偏差统计 |
| :--- | :--- | :--- | :--- | :--- |
| 操作注册表 | `AllOperations.TABLE` / `LoadHelper._REGISTERED_SCRIPTS` / `operations/*.gd` / `types.json.blocks` | 222 个常规操作 + 3 个 `power_query` 专用块 = 225 | 222 反射 + 3 `_power_blocks()` = 225 | 注册表 **0 孤立/0 遗漏**；但存在 **1 个严重容器/选项声明遗漏**、**7+3+3 处返回值/无结果分裂**、**4 处非字面量默认值反射失真**、**33 个操作暴露内部 `context` 参数**、**1 个操作(`pay_magic`)在 JSON 中必败**、**61 个形参名缺中文翻译** |
| `power_query` 解释器 | `BoardPowerQuery` vs `EffectDescriptorCheck` / `RoomDataValidator` vs `json_maker` | 严格 25 项白名单（18 `READERS` + 7 `SPECIAL_DESCRIPTORS`），仅扫描 `active_situation` 与战区 `_events`，主作用域禁用 `sub_func` | 编辑器校验与拖拽**完全不隔离** `funcs` 与 `power_query` 作用域，且允许 `sub_func` | **5 处校验/作用域错位**（编辑器能拼出且零报错保存、但游戏加载/联机直接拒收的脚本） |
| 内置特殊效果 & 能力限制 | `scripts/system/effects/*.gd` + 规则硬编码查询 + `AbilityRestrictions` | 7 个内置效果类 + **3 类隐藏硬编码效果名**（`area_locked` / `cannot_gain_magic` / `cannot_gain_magic_from_<source>`）+ 1 个内置 Buff 名（`defeat`）；`RestrictAbilities` 接收阶段中段名 `phase_mids` | **0 个内置效果名候选**；`restrict_abilities.phase_mids` 无控件且缺参数译名 | **10 个规则级内置效果名全部不可发现**；`phase_mids` 纯靠手填 |
| 有限规则枚举 | 时点、属性/词条、职阶、牌区/来源、选人选牌选地、日志/事件、玩家数据键、对象属性、费用/条件/杂项枚举 | 覆盖 15+ 组有限枚举 | 多数已有反射或配置，但存在多处漂移与硬漏 | 时点分组漏 **6 项**；词条 `true_name_release` 无候选；`servant_class` 缺已实装的 `avenger`；`log_filter` 缺 **6 种**真实日志类型；`player_key_names` 含 **2 个幽灵键**且 `player_number_key` 漏掉 **3 个可空数字键**；`object_classes` 缺 `BaseFunc` 且 **70 个属性**无中文名、`SetProperty` 未过滤不可写字段；`skip_phase.phase_name` / `action_requirements` / `payment_purpose` / `create_func.func_name` / `select_cards` 多数规则字段无候选 |

---

## 一、操作注册表与参数/返回签名对齐

### 1.1 四方注册表全量比对（0 增删漂移）

通过比对以下 4 处真值源：
1. `scripts/system/global/all_operations.gd:13-330`（`AllOperations.TABLE`）：**222 项**
2. `scripts/system/global/load_helper.gd:18-262`（`_REGISTERED_SCRIPTS`）：**222 项**
3. `scripts/system/operations/*.gd` 实际脚本文件：**222 个**
4. `json_maker/types.json:1398-2663`（`blocks`）：**225 项**（上述 222 项 + `json_maker/json_maker.gd:1054-1077` `_power_blocks()` 注入的 3 个威力计算块：`power_contribution`、`attack_power_contribution`、`card_power_contribution`）

核查结论：
- **① `types.json` 有而游戏没有的操作**：**0 个**（3 个威力块在 `BoardPowerQuery.SPECIAL_DESCRIPTORS` 中真实存在，见第二节）。
- **② 游戏有而 `types.json` 缺 `blocks`/分类声明的操作**：**0 个**；所有 222 个操作的 `LoadHelper.func_name_to_class_name()`（`scripts/system/global/load_helper.gd:355`）与 `class_name` 往返转换全部吻合；所有 222 个脚本均有 `func exec(...)` 且无变参或类型化数组（`Array[T]`）参数；`blocks[x].kinds` / `accepts` / `script` 中引用不存在形参名的错误项为 **0 个**；`types.json.categories`（`json_maker/types.json:2664-2780`）共 21 类，完整覆盖 `AllOperations` 的 20 个分类 + 1 个「威力计算」分类。

### 1.2 反射机制与参数/默认值/返回签名边界问题

#### 问题 1.2.1：4 处非字面量默认参数未被 `_reflect_params()` 识别（失真为 `null` 或空值）
`json_maker/json_maker.gd:1520-1556` 通过 `script.new().get_method_list()` 提取 `exec` 的 `default_args`，且仅用单条正则 `arg.name + "\s*:\s*BaseNumber\s*=\s*BaseNumber\.new\(\s*(-?[0-9.]+)\s*\)"`（`json_maker/json_maker.gd:1541`）修复 `BaseNumber.new(...)` 默认值（命中全部 18 处 `BaseNumber` 默认值）。

但以下 **4 处常量/非空数组默认值**在 GDScript 反射中存在差异或与源码字面常量脱节：

| 操作名 | 源码位置 | 形参及默认值 | 问题说明 |
| :--- | :--- | :--- | :--- |
| `edit_card_attributes` | `scripts/system/operations/EditCardAttributes.gd:5` | `set_attributes:Array = [""]` | 非空数组默认值为 `[""]`（含一个空串哨兵表示「不替换」），而编辑器若把空数组 `[]` 当作「不填」回写，会直接清空卡牌全部属性！ |
| `hide_true_name` | `scripts/system/operations/HideTrueName.gd:11,13` | `hidden_areas:Array = DEFAULT_HIDDEN_AREAS` | 常量数组 `["servant_skills", "master_skills", "master._specials.SKILLS", "side.skills"]`，且 `blocks.hide_true_name.kinds` 把该 `Array` 参数声明为单值控件 `player_zone_path`（`json_maker/types.json:2292`）。 |
| `release_true_name` | `scripts/system/operations/ReleaseTrueName.gd:13,16` | `shown_areas:Array = DEFAULT_SHOWN_AREAS` | 常量数组（8 个区域路径），同样被声明为 `player_zone_path`（`json_maker/types.json:2284`）。 |
| `while_func` | `scripts/system/operations/WhileFunc.gd:10` | `max_iterations:int = MAX_ITERATIONS` | 依赖脚本内常量 `MAX_ITERATIONS`，正则未覆盖常量名解析（仅靠 `get_method_list()` 的运行时 `default_args` 求值兜底）。 |

#### 问题 1.2.2：`no_result.funcs` 与 `blocks[x].result` 双源分裂且与真实返回值矛盾
`json_maker/json_maker.gd:924-929` 的 `result_of()` 优先读取 `blocks[x].result`，而 `json_maker/json_maker.gd:1035-1037` 的 `has_result()` 却查 `no_result.funcs`（`json_maker/types.json:4095-4120`）。两套数据源既不统一，也与 `exec()` 真实返回值多处冲突：

1. **在 `no_result.funcs` 中声明无结果，但 `exec()` 实际有返回值（7 项）**：
   - `deal_player_cards`（`scripts/system/operations/DealPlayerCards.gd:7`，实际返回 `-> Dictionary`）
   - `defeat`（`scripts/system/operations/Defeat.gd:7`，实际返回 `-> bool`，表示是否成功施加败北）
   - `remove_defeat`（`scripts/system/operations/RemoveDefeat.gd:6`，实际返回 `-> bool`，表示是否移除了败北）
   - `edit_lives`（`scripts/system/operations/EditLives.gd:6`，有早退 `return`，实为 `void` 风格无值返回；但签名未标 `-> void`）
   - `edit_power`（`scripts/system/operations/EditPower.gd:5`，同上，无值早退 `return`）
   - `edit_score`（`scripts/system/operations/EditScore.gd:4`，同上，无值早退 `return`）
   - `set_player_data`（`scripts/system/operations/SetPlayerData.gd:6`，同上，无值早退 `return`，注解明确「返回仍为 null」）
   > 注：其中 `deal_player_cards`、`defeat`、`remove_defeat` 是**真实带业务返回值的操作却被禁用了结果变量标签**；而 `edit_magic`（`scripts/system/operations/EditMagic.gd:5`）在 `blocks.edit_magic` 写了 `"result": "none"` 却未列在 `no_result.funcs`。
2. **`blocks[x].result == "none"` 但不在 `no_result.funcs` 中，导致 `has_result() == true` 而 `result_of() == "none"`（矛盾项，6 项）**：
   - `apply_card_keywords`（`scripts/system/operations/ApplyCardKeywords.gd:18`，实际 `-> bool`，`types.json:2553` 写 `"result": "none"`）
   - `close_card`（`scripts/system/operations/CloseCard.gd:7`，实际 `-> bool`，`types.json:2257` 写 `"result": "none"`）
   - `set_card_concealed`（`scripts/system/operations/SetCardConcealed.gd:7`，实际 `-> bool`，`types.json:2250` 写 `"result": "none"`）
   - `power_contribution` / `attack_power_contribution` / `card_power_contribution`（`json_maker/types.json:2495-2512` 均写 `"result": "none"`，`json_maker/json_maker.gd:1054-1077` 未设 `returns`，且均不在 `no_result.funcs`；导致 `has_result()` 对这 3 个威力块返回 `true`，积木末尾仍可能显示变量标签，但 `type_fits()` 因 `result == "none"` 永远拒绝把它放进任何空位）。
3. **15 个操作 `exec()` 无返回类型标注且 `blocks[x].result` 缺失**（`result_of()` 返回 `""`，导致 `type_fits()` 在 `json_maker/json_maker.gd:936` 对所有槽位无条件放行、丧失类型筛选）：
   `clone_object`（`CloneObject.gd:5`）、`for_func`（`ForFunc.gd:8`）、`foreach_func`（`ForeachFunc.gd:7`）、`get_dictionary_value`（`GetDictionaryValue.gd:6`）、`get_extreme_by_property`（`GetExtremeByProperty.gd:6`）、`get_game_data_value`（`GetGameDataValue.gd:6`）、`get_map_data_value`（`GetMapDataValue.gd:8`）、`get_pending_action_value`（`GetPendingActionValue.gd:9`）、`get_player_data_value`（`GetPlayerDataValue.gd:6`）、`get_property`（`GetProperty.gd:6`）、`if_else_func`（`IfElseFunc.gd:6`）、`set_dictionary_value`（`SetDictionaryValue.gd:7`）、`set_property`（`SetProperty.gd:9`）、`store_value`（`StoreValue.gd:6`）、`while_func`（`WhileFunc.gd:10`）。
4. **`_reflect_return()` 存在脚本缓存陈旧隐患**：
   `json_maker/json_maker.gd:1575` 调用 `load(path)` 而非 `_load_op_script(path)`（`_reflect_params` 在 `json_maker/json_maker.gd:1525` 使用的是 `_load_op_script` 强制无缓存重载），热修改操作脚本返回类型后「重新扫描积木」不会刷新反射返回类型。

#### 问题 1.2.3：33 个操作将内部运行期 `context` / `source_context` 暴露为普通积木参数，且 `pay_magic` 在卡牌 JSON 中完全不可用
- **33 个操作**在 `exec()` 末尾带有运行期会话来源参数 `context:Variant = null`（以及 `clone_object` 的 `source_context:Variant = null`，`scripts/system/operations/CloneObject.gd:5`）：
  `activate_effect`、`add_player`、`apply_card_keywords`、`awaken_skill`、`build_effect`、`can_gain_magic`、`close_card`、`deal_player_cards`、`defeat`、`deploy`、`draw_card_from_pl_deck_to_hand`、`edit_card_power`、`edit_data_number`、`edit_magic`、`edit_power`、`edit_total_rounds`、`emit_time_point`、`end_current_phase`、`hide_true_name`、`manage_buff`、`move`、`move_location`、`pay_magic`、`register_object_effects`、`release_true_name`、`remove_defeat`、`remove_from_board`、`reshuffle_discard`、`set_card_concealed`、`set_location`、`set_player_data`、`skip_phase`、`transfer_object_effects`。
- `json_maker/json_maker.gd:1520-1556` 没有过滤 `context` / `source_context`，`types.json` 也没有在 `blocks[x].hide` 中隐藏它们（仅未写入 `say`），导致展开积木「更多（`…`）」按钮时（`json_maker/json_maker_ui.gd:2110-2145`），所有这些操作都会显示未翻译的英文空位 `context` / `source_context`；用户一旦填入任意字面值，就会在运行时被 `SessionGeneration.validate_context()` 拒绝导致效果静默失效。
- **`pay_magic` 在卡牌 JSON 中实为不可用操作（P0）**：
  `scripts/system/operations/PayMagic.gd:17-22,61-70` 强制要求 `expected_player is Dictionary and expected_magic is BaseNumber`，否则直接返回 `false`；这两个内部对象引用在卡牌 JSON 中无法构造（`data/` 全库使用次数为 **0**），但 `pay_magic` 不仅在 `AllOperations.TABLE` 注册，还在 `json_maker/types.json` 作为普通「出牌与移动」类积木展示给卡牌作者，且 `expected_player` / `expected_magic` 同样裸露在「更多」面板中。

### 1.3 `container_params` 与 `option_params` 声明覆盖核查

`json_maker/json_maker.gd:654-679` 分别通过 `blocks[x].script` 和 `blocks[x].kinds[p] == "options"` 识别 C 形子脚本容器与选项数组容器。全量排查 222 个操作中接触 `load_funcs` / `load_effect_options` / `BaseFunc` / `funcs` / `options` 的 9 个操作：

| 操作名 | 源码位置 | 实际接收的嵌套脚本/选项参数 | `types.json` 当前声明 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| `for_func` | `ForFunc.gd:8` | `body:Array`（子脚本） | `script: ["body"]` | 正常 |
| `foreach_func` | `ForeachFunc.gd:7` | `body:Array`（子脚本） | `script: ["body"]` | 正常 |
| `while_func` | `WhileFunc.gd:10` | `body:Array`（子脚本） | `script: ["body"]` | 正常 |
| `schedule_effect_on_time_point` | `ScheduleEffectOnTimePoint.gd:7` | `funcs:Array`（子脚本） | `script: ["funcs"]` | 正常 |
| `ask_player_option` | `AskPlayerOption.gd:11` | `options:Array`（选项数组） | `kinds: {"options": "options"}, hide: ["options"]` | 正常 |
| `ask_players_secret_option` | `AskPlayersSecretOption.gd:13` | `options:Array`（选项数组） | `kinds: {"options": "options"}, hide: ["options"]` | 正常 |
| **`queue_optional_effect_for_players`** | **`scripts/system/operations/QueueOptionalEffectForPlayers.gd:12,67-82`** | **`funcs:Array`（子脚本）AND `options:Array`（选项数组，走同一套 `LoadHelper.load_effect_options`）** | **既无 `script: ["funcs"]`，也无 `kinds: {"options": "options"}`！** | **严重遗漏（P0）** |
| `build_effect` | `BuildEffect.gd:9` | `effect_data:Dictionary`（整条效果 JSON，内含 `funcs` / `options`） | 无专用 `effect_data` 控件（退回普通字典输入） | 体验/结构缺口（P2） |
| `create_func` | `CreateFunc.gd:7` | `func_name:String`（操作名）、`parameters:Array` | 无 `func_name` 操作名候选控件，且 `say` 中两个参数全漏 | 缺口（P1） |

> **关键发现**：`queue_optional_effect_for_players`（`QueueOptionalEffectForPlayers.gd:12`）明确支持 `funcs`（单一动作子脚本）和 `options`（互斥分支选项数组）二选一，但 `json_maker/types.json` 对该块未写任何 `script` 或 `kinds.options` 声明，导致编辑器无法将其渲染为 C 形积木或挂载选项编辑器，只能当成空数组/手写 JSON！

### 1.4 `param_names` 缺失清单（61 个形参名无中文名）与 `say` 句式覆盖

- `types.json.param_names`（`json_maker/types.json:1261-1390`）共缺 **61 个**在 222 个操作 `exec()` 中真实存在的形参名（展开「更多」或渲染槽位时会直接裸露英文标识符）：
  - **运行期内部参数（4 个，应隐藏而非翻译）**：`context`（33 个操作）、`source_context`（`clone_object`）、`expected_player` / `expected_magic`（`pay_magic`）。
  - **常规业务形参（57 个，应补齐中文名）**：`add_attributes`、`add_buff`、`add_event`、`add_situation`、`all_players`、`allow_magic_overdraft`、`allow_overdraft`、`anchor_player_id`、`area_name`、`benefit`、`buff`、`buff_id`、`buff_img`、`buffs`、`can_change`、`check_area_lock`、`controller_id`、`countered_func`、`del_attributes`、`dispatch_time_points`、`event`、`expire_round`、`expire_source`、`expire_time_points`、`from_pl_id`、`func_name`、`hidden_areas`、`ignore_battle`、`names`、`number`、`op`、`overrides`、`parameters`、`params`、`payment_purpose`、`payment_source`、`phase_mids`、`phase_name`、`pl_num_limit`、`place`、`preview_cards`、`preview_hidden`、`preview_power`、`required_attributes`、`required_category`、`results`、`round_num`、`set_attributes`、`shared_keys`、`shown_areas`、`situation`、`skip_null`、`tag`、`time_point`、`time_points`、`title`、`will_move_to`。
- **`say` 句式未覆盖的必填/核心参数**：共有 **81 个**操作的 `say` 未列出全部 `exec()` 形参。大多数为合理收纳进「更多」按钮（`json_maker_ui.gd:2110-2145`）的可选参数或 C 形容器参数，但存在以下 **3 处必填/核心参数漏写于 `say` 的异常**：
  - `create_func`（`CreateFunc.gd:7`）：`say` 为 `"新建操作"`，两个必填参数 `func_name`、`parameters` 均未放在主句式中。
  - `location`（`Location.gd:4`）：`say` 未含 `magic`、`benefit`、`pl_num_limit`、`will_move_to` 任何占位符。
  - `get_eff_source_card`（`GetEffSourceCard.gd:6`）：可选参 `effect` 未在 `say` 中（属正常收纳，但 `queue_optional_effect_for_players` 的必填参 `funcs` 因未标为 `script` 容器，也落入了「更多」区）。

---

## 二、`power_query` 只读解释器对齐

### 2.1 游戏侧真实白名单与校验体系

游戏侧共有 4 处形成严格闭环的只读隔离防线：
1. **`scripts/system/global/board_power_query.gd:7-31`**：
   - `READERS`（18 个只读操作）：`get_property`、`get_map_area_by_name`、`get_players_in_map_area`、`merge_arrays`、`calculate_number`、`match_func`、`if_func`、`if_else_func`、`is_null`、`not_func`、`and_func`、`get_rank_by_data_number`、`get_shared_attack_attribute`、`get_player_played_cards`、`get_effective_location_benefit`、`get_player_location_benefit`、`get_attack_printed_power`、`is_true_name_released`。
   - `SPECIAL_DESCRIPTORS`（7 个专用操作）：`foreach_func`、`store_value`、`get_eff_source_card`、`log_exists`、`power_contribution`、`attack_power_contribution`、`card_power_contribution`。
   - 合计 **25 个**允许操作（`BoardPowerQuery.supports_descriptor()`），其余全部 fail-closed。
   - 宿主范围硬限定（`board_power_query.gd:57-66`）：`BoardPowerQuery.breakdown()` **仅遍历 `MapData.active_situation`（明置局势牌）和 `MapData.areas[i]._events`（明置战区事件牌）上的 `eff._power_query`**；写在御主、从者、攻击牌、技能牌、状态、令咒上的 `power_query` 永远不会被执行！
   - 实证统计：`data/` 中全部 19 处 `power_query` 均位于 `data/events/origin/`（12 张）与 `data/situations/origin/`（7 张）。
2. **`scripts/system/global/load_helper.gd:478-481,520`**：加载时显式跳过对 `power_query` 的主解释器解析，原样深拷贝到 `effect._power_query`。
3. **`scripts/system/global/effect_descriptor_check.gd:81-82,133-134,164-167,186-205,210,241-281`**：
   - `funcs` 作用域只允许 `AllOperations.TABLE`（222 项），若出现 `power_contribution` / `attack_power_contribution` / `card_power_contribution` 直接报「威力类操作只能写在 power_query（威力计算）里」（`:210`）。
   - `power_query` 作用域只允许 `BoardPowerQuery.supports_descriptor()`（25 项），其余 200 个常规操作一律拒绝。
   - 主作用域明确拒绝 `sub_func`（`:164-165, 241-242`：「不支持 sub_func」）。
4. **`scripts/net/validation/room_data_validator.gd:99-120`**：联机房主自定义数据校验与 `EffectDescriptorCheck` 严格同口径（`query_scope ? BoardPowerQuery.supports_descriptor(fn) : AllOperations.TABLE.has(fn)`）。

### 2.2 编辑器侧的 5 处严重错位

| # | 错位项 | 编辑器源码位置 | 具体表现与后果 |
| :--- | :--- | :--- | :--- |
| 1 | **校验器不区分 `funcs` 与 `power_query` 作用域** | `json_maker/json_maker.gd:1212-1258`（`_check_effect_shape` / `_check_block`） | 只查 `operations.has(func_name)`（225 项大合集）：① 把 3 个威力块拖进普通 `funcs` / `options.funcs`，编辑器**零警告放行**，但游戏加载直接拒收；② 把 200 个非白名单操作（如 `edit_magic`、`or_func`、`compare_number`、`get_player_data_value` 等）拖进 `power_query`，编辑器**零警告放行**，游戏加载/联机直接拒收。 |
| 2 | **拖拽面板与放置判定不按作用域过滤** | `json_maker/json_maker_ui.gd:3197-3202`（`_accepts`） | 积木箱始终把全部 225 块混在一起，且 `_accepts()` 只查槽位类型和防循环嵌套，不检查目标脚本容器是不是 `power_query`。 |
| 3 | **允许在任意卡种的效果上填写 `power_query`** | `json_maker/types.json`（`items.effect.fields`） | 所有卡种共用同一个 `effect` 表单，御主/从者/攻击/技能/状态/令咒都能填 `power_query`，但 `board_power_query.gd:57-66` 仅扫描局势牌与事件牌，填写在其他卡种上完全不生效且无提示。 |
| 4 | **`sub_func` 校验与运行时策略冲突** | `json_maker/json_maker.gd:1253-1255` vs `effect_descriptor_check.gd:164-165,241-242` | 编辑器把 `{"self_var": N, "sub_func": "..."}` 视为合法方法调用块（甚至在 UI 有 `node.t == "method"` 专用渲染 `json_maker_ui.gd:2091-2094`），但 `EffectDescriptorCheck` 与 `BoardPowerQuery` 都明确拒绝 `sub_func`。 |
| 5 | **3 个威力块结果标记分裂** | `json_maker/json_maker.gd:1054-1077` & `json_maker/types.json:2495-2512,4095-4120` | `blocks[x].result` 为 `"none"`，但既未写入 `_power_blocks().returns` 也未加入 `no_result.funcs`，造成 `has_result() == true` 与 `result_of() == "none"` 冲突。 |

---

## 三、内置特殊效果与能力限制对齐

### 3.1 内置特殊效果全量清单（7 个类 + 3 类隐藏硬编码名 + 1 个内置 Buff）

核查 `scripts/system/effects/*.gd` 全部 7 个类文件，并全局 grep 所有 `PlayerBuffsHaveEffect` / `BoardHasEffect` / `MapAreaHasEffect` / `CardHasEffect` 消费点，共发现 **10 项规则级内置效果名**与 **1 项内置 Buff 名**：

| # | 规则约定标识 | 定义位置 | 游戏侧查询/消费点 | 挂载对象 | `data/` 实际使用 | 编辑器候选现状 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| 1 | `cannot_play_cards` | `scripts/system/effects/CannotPlayCardsEffect.gd:11` | `regular_play_rules.gd:168`、`regular_play_queries.gd:99`、`play_affordance_query.gd:23`、`PlaySkill.gd:25`（`PlayerBuffsHaveEffect`） | 玩家 Buff（`DefeatBuff` 内置） | 暂无直接 JSON 写法 | **无候选** |
| 2 | `counts_power_while_concealed` | `scripts/system/effects/CountsPowerWhileConcealedEffect.gd:10` | `scripts/system/operations/CardCountsPower.gd:41`（`CardHasEffect`） | 卡牌自身 | 暂无 | **无候选** |
| 3 | `excluded_from_battle_win_determination` | `scripts/system/effects/ExcludedFromBattleWinEffect.gd:11` | `scripts/system/global/battle_resolver_ops.gd:14,128`（`PlayerBuffsHaveEffect`） | 玩家 Buff（`DefeatBuff` 内置） | 暂无直接 JSON 写法 | **无候选** |
| 4 | `forbid_noble_phantasm` | `scripts/system/effects/ForbidNoblePhantasmEffect.gd:10` | `play_rules.gd:33`、`effect_manager/matching_filter.gd:45`（`BoardHasEffect`） | 局势/事件/战区 Buff | 3 张安哥拉曼纽局势牌（如 `curse_of_angra_mainyu.json:101`） | **无候选** |
| 5 | `forbid_special_attack` | `scripts/system/effects/ForbidSpecialAttackEffect.gd:10` | `play_rules.gd:38,42`（`MapAreaHasEffect` & `active_situation._effects`） | 战区事件/战区 Buff/局势 | `reality_marble.json:22` | **无候选** |
| 6 | `never_counts_power` | `scripts/system/effects/NeverCountsPowerEffect.gd:9` | `scripts/system/operations/CardCountsPower.gd:37`（`CardHasEffect`） | 卡牌自身 | 暂无 | **无候选** |
| 7 | `no_location_benefit` | `scripts/system/effects/NoLocationBenefitEffect.gd:9` | `GetEffectiveLocationBenefit.gd:23,47`（`MapAreaHasEffect`） | 战区事件/战区 Buff | `ground_zero.json:12` | **无候选** |
| 8 | **`area_locked`**（隐藏硬编码，不在 `effects/` 目录） | `scripts/system/operations/SetLocation.gd:179` | `SetLocation.gd:186`（`MapAreaHasEffect`），被移动/落位/选地/UI/AI 共用 | 战区事件/战区 Buff | `reality_marble.json:12`、`surveil.json:57,97`、`00006_kotomine_kirei.json:604,621` | **无候选**（仅依赖卡库用过兜底） |
| 9 | **`cannot_gain_magic`**（隐藏硬编码） | `scripts/system/operations/CanGainMagic.gd:15` | `CanGainMagic.gd:15`（`PlayerBuffsHaveEffect`） | 玩家 Buff | 暂无 | **无候选** |
| 10 | **`cannot_gain_magic_from_<source>`**（隐藏硬编码模板，如 `cannot_gain_magic_from_workshop`） | `scripts/system/operations/CanGainMagic.gd:17` | `CanGainMagic.gd:17`（`PlayerBuffsHaveEffect`） | 玩家 Buff | `00007_kuzuki_souichirou.json:385`（`cannot_gain_magic_from_workshop`） | **无候选** |
| 11 | **`defeat`**（内置系统 Buff 名） | `scripts/system/buffs/defeat_buff.gd:17` | `DefeatBuff.DEFEAT_BUFF_NAME`，用于 `get_buff_by_name_fr_arr` 等查询 | 玩家 `buffs` | 规则按名检查 | **无候选**（`internal_name_sources.buff_name` 仅扫当前卡，`kinds: []`） |

### 3.2 编辑器对内置效果名的可发现性缺口

- **定义侧（给牌/状态/事件/局势声明该内置效果）**：`json_maker/types.json` 的 `items.effect.fields` 中 `effect_name` 仅为纯 `"control": "text"`（且标了 `"advanced": true`），**没有任何下拉或预设按钮提示上述 10 个内置效果名**。卡牌作者必须背诵或翻源码才能写出 `"effect_name": "no_location_benefit"` / `"area_locked"` / `"forbid_noble_phantasm"`。
- **查询侧（`card_has_effect` / `board_has_effect` / `player_buffs_have_effect` / `map_area_has_effect`）**：`json_maker/types.json:2802` 将 `effect_name` 映射为 `internal_name`，但 `json_maker/types.json:3933-3938` 的 `internal_name_sources.effect_name` 为 `{"fields": ["effect_name"], "kinds": []}`——即只扫描**当前正在编辑的这一张卡**里已写的 `effect_name`，既不包含内置特殊效果名，也不跨卡收集！

### 3.3 能力限制（`AbilityRestrictions` / `RestrictAbilities`）对齐

- **源码真值**：
  - `scripts/system/ability_restrictions.gd:1-41`：`AbilityRestrictions.register(players, phase_mids, source, expire_round, expire_source)`。
  - `is_disabled()`（`scripts/system/ability_restrictions.gd:32-41`）检查效果的 `_time_points` 是否包含 `mid`、`"self_" + mid` 或 `"others_" + mid`。
  - `scripts/system/operations/RestrictAbilities.gd:5-7` 透传上述 5 个参数。
  - `scripts/system/global/game_progress.gd:40-65` 定义全部 4 个阶段的 `mid` 时点名：**`prepare_phase`、`outpost_phase`、`action_phase`、`battle_phase`**（实证：`data/servants/00006_sasaki_kojirou/00006_sasaki_kojirou.json:368-376` 传入 `["action_phase", "battle_phase"]`）。
- **编辑器现状**：
  - `json_maker/types.json` 的 `blocks.restrict_abilities` **没有任何 `kinds` 声明**，`param_kinds` 也没有 `phase_mids`；
  - `phase_mids`、`expire_round`、`expire_source` 三个形参甚至**全部缺失于 `param_names`**；
  - 作者必须手填 `["action_phase", "battle_phase"]`，极易与 `skip_phase` 的短阶段名（`"action"` / `"battle"`）混淆！

---

## 四、全部有限规则枚举候选对齐

### 4.1 时点（`TimePoints`）

- **源码真值**：`scripts/system/time_points.gd` 共声明 **221 个**非 `_PREFIX` 常量，`shown_time_points` 完整覆盖 **221 / 221**（0 缺失）。`data/` 中全部时点均在 221 个常量内。
- **编辑器实现**：`json_maker/json_maker.gd:1589-1603` 通过 `_load_time_points()` 动态反射 `time_points.gd` 常量并自动映射中文名，**反射本身完全同步**。
- **发现的偏差**：`json_maker/types.json:3507-3793` 的 `time_point_groups`（14 个分组）覆盖 215 项，**漏掉 6 个新增时点**（会掉入「未分类」分组，虽然可选但失去分组归属）：
  - `player_number_changed`、`self_player_number_changed`、`others_player_number_changed`
  - `skill_awakened`、`self_skill_awakened`、`others_skill_awakened`

### 4.2 属性与关键词（`Attributes` / `ApplyCardKeywords`）

- **属性（同步良好）**：`scripts/system/attributes.gd` 定义 5 个内置属性（`strength`、`agility`、`magic`、`special`、`noble_phantasm`）+ 运行时 `custom_attributes`；`json_maker/json_maker.gd:1633-1636` 直接调用 `Attributes.get_all_attributes()`，与 `data/` 实际使用的 5 个属性完全一致。
- **关键词 / 词条（违反严格可发现，P1）**：
  - 源码真值：`scripts/system/operations/ApplyCardKeywords.gd:15,51-57` 显式声明内置规则词条常量 `TRUE_NAME_RELEASE := "true_name_release"`（在 `data/` 中被 7 张从者卡及 `foreigner_class.json` 共 8 处使用）。
  - 编辑器现状：`json_maker/types.json` 中 `kinds.attack.keywords` 与 `kinds.skill.keywords` 均为 `"control": "lines"`（自由多行文本框，仅在 `help` 文案中口头举例 `true_name_release`），**未提供任何与 `ApplyCardKeywords` 同步的词条候选控件**；且 `upgrade_skill` / `event` / `situation` / `command_spell` 未核对是否需要词条字段。

### 4.3 职阶（`servant_class`）

- **源码真值**：
  - `data/selection_modes.json:8-10` 定义 7 个常规职阶 `regular_classes`（`saber`、`archer`、`lancer`、`rider`、`caster`、`assassin`、`berserker`）+ `special_count: 1`；`scripts/selection/class_pool_selection.gd:20,42-50` 将不在 `regular_classes` 中的任意从者归入特殊职阶池。
  - `data/servants/` 已实装 **8 种** `servant_class` 值：上述 7 个常规职阶 + **`avenger`**（`data/servants/00008_angra_mainyu/00008_angra_mainyu.json`）；同时 `data/attacks/class/` 目录下已有 `avenger_class`、`foreigner_class`、`mooncancer_class` 等特殊职阶专属攻击牌！
- **编辑器现状**：`json_maker/types.json:2859-2888` 的 `kind_choices.servant_class` **仅列出 7 个常规职阶**，**漏掉了已实装的 `avenger`**（以及已存在职阶攻击牌的 `foreigner` / `mooncancer`），迫使作者在 `search_choice` 里手动输入英文标识。

### 4.4 牌区与来源（`CardZones` / `card_zones` / `card_sources` / `card_back_type`）

| 枚举项 | 游戏源码真值 | `json_maker` 配置与实现 | 偏差分析 |
| :--- | :--- | :--- | :--- |
| 牌区移动监听（`CardZones`） | `scripts/system/card_zones.gd`：`ENTER_POINTS` 覆盖 7 个区（`hand_cards`、`discard`、`deck`、`master_skills`、`servant_skills`、`played_cards`、`out_of_game`）；`GameData.new_player_data()` 共 52 顶层键 + 16 二级键（`out_of_game.*` 7 项、`side.*` 9 项）+ `extra_zones` | `types.json:3856-3862` `card_zones` 仅 5 项（`hand_cards`、`deck`、`discard`、`played_cards`、`command_spell`），仅用于「生成牌向导」放牌（`json_maker_ui.gd:1748`） | 「生成牌向导」无法将新生成的技能牌直接放入 `master_skills` / `servant_skills` 或 `out_of_game.*` / `side.*`。 |
| 开局所在区（`initial_zone`） | `data/masters/00002_tohsaka_rin/00002_tohsaka_rin.json` 实际使用 `"initial_zone": "out_of_game.attacks"` | `types.json` `kinds.attack.initial_zone` 为纯 `"control": "text"` | **无 `player_zone_path` 候选**，违反严格可发现。 |
| 区域路径（`player_zone_path`） | `ReleaseTrueName.DEFAULT_SHOWN_AREAS`（8 项）与 `HideTrueName.DEFAULT_HIDDEN_AREAS`（4 项）均为 `Array`；`regular_play_zones` 为 `Array` | `types.json:3991-4001` 正确包含数组型键 + `extra` 3 项（`master._specials.SKILLS/ATTACKS/BUFFS`） | 候选集本身齐备，但 `ReleaseTrueName.shown_areas` 与 `HideTrueName.hidden_areas` 是 `Array` 参数却配了单值 `kind`，且 `servant._specials.*` 未列在 `extra` 中。 |
| 卡库来源（`card_sources` / `card_type`） | `CreateCard.gd:14` 支持 `attack`、`event`、`situation`、`command_spell`（空串按序查全库） | `types.json:3833-3855` `card_sources` 与 `types.json:2956-2978` `kind_choices.card_type`（含 `""`） | **完全对齐**。 |
| 自定义建牌种类（`custom_card_types`） | `BuildCard.gd:37-51` 支持 8 种：`attack`、`skill`、`upgrade_skill`、`buff`、`thing`、`event`、`situation`、`command_spell` | `types.json:3863-3905` `custom_card_types` 与 `types.json:2995-3029` `kind_choices.custom_card_type` | **完全对齐**（8/8）。 |
| 卡背类型（`card_back_type`） | `scripts/system/global/load_helper_assets.gd:3-13` `CARD_BACK_FILES`（9 项，含 `climax_situation`） | `json_maker/json_maker.gd:704-712` `card_back_groups()` 直接反射 `LoadHelper.CARD_BACK_FILES` | **完全同步**（注：`climax_situation` 无对应中文名时会显示英文原名，可补中文）。 |

### 4.5 选人 / 选牌 / 选地模式

1. **开局选人模式（`data/selection_modes.json`）**：
   - 仅用于对局开局界面（`scripts/selection/class_pool_selection.gd`），`json_maker` 不编辑该文件；但其 `regular_classes` 与 `special_count` 间接暴露了 4.3 节所述 `servant_class` 缺少特殊职阶候选的问题。
2. **选项级选地（`select_location`）**：
   - 源码消费点：`scripts/system/area_action_rules.gd:193-216`（`target_slot` 仅认 `""`、`"unlimited"`、`"move_target"`）、`scripts/system/effect_manager/option_rules.gd:88-89`（`allowed_origin_areas`）、`forbidden_target_areas`。
   - 编辑器实现：`json_maker/fields/select_location_field.gd:5-6` **硬编码** `SLOTS := ["", "unlimited", "move_target"]` 和 `AREA_LISTS := ["allowed_origin_areas", "forbidden_target_areas"]`。目前与源码字段一致，但属于双份硬编码（非从配置/源码同步）。
3. **选项级选牌（`select_cards`）——存在大面积规则字段未暴露/无控件（P1）**：
   - 源码消费点（`scripts/system/effect_manager/choice_queries.gd:47-117`）实际支持 **12 个规则字段**：
     - 积木式：`candidates`、`mandatory_candidates`、`min`、`max`
     - 声明式：`source`（牌区路径或路径数组）、`mandatory_source`、`excluded_source`、`owner`（有限枚举：**`""` / `"target"` / `"event_player"`**，见 `choice_queries.gd:65-68`）、`card_type`（有限枚举：**`""` / `"hand_card"` / `"servant_skill"`**，见 `choice_queries.gd:86,93`）、`exclude_source_card`（`bool`，`:88`）、`attributes`（属性数组，`:98`）、`property_filters`（对象属性等值字典，`:103`）、`max_power`（`int`，`:110`）。
   - 编辑器实现（`json_maker/fields/select_cards_field.gd`）：仅支持 `candidates`、`mandatory_candidates`、`min`、`max` 四个字段，对上述声明式字段（尤其是有限枚举 `owner` 与 `card_type`）**完全未提供编辑界面或候选**（只能靠「原样保留」维持老数据不丢）。
4. **选项级选人（`select_players`）**：
   - 源码消费点（`choice_queries.gd:175,233`、`option_rules.gd:57-60`）支持 `candidates`、`min`、`max`，与 `json_maker/fields/select_players_field.gd` 对齐。

### 4.6 日志类型、事件名与查询字段（`GameLog` / `EventJournal`）

全量扫描全仓库 39 处 `GameLog.record()`、`GameLog.record_resource_change()`（`game_log.gd:342-347`）、`GameLog.record_resource_payment()`（`game_log.gd:352-357`）以及 `QueryLog.gd` / `RecordLog.gd` / `LogExists.gd` / `LogFieldValues.gd` / `SumLogData.gd`：

1. **日志类型（`log_filter`，`json_maker/types.json:3069-3225`）**：
   - 编辑器内置 **26 种**（其中 `magic_add` / `magic_decrease` / `score_add` / `score_decrease` 经核实均由 `record_resource_change` / `record_resource_payment` 动态拼接生成，均为有效类型）。
   - **源码真实记录但编辑器 `log_filter` 缺失的 6 种日志类型**：
     1. `player_number_changed`（`scripts/system/operations/EditDataNumber.gd:45`）
     2. `skill_awakened`（`scripts/system/operations/AwakenSkill.gd:33`）
     3. `servant_assigned`（`scripts/main_menu/game_start.gd:97`、`scripts/system/operations/SetPlayerData.gd:29`——注意 `master_assigned` 在表里，`servant_assigned` 漏了！）
     4. `phase_skipped`（`scripts/match/phase_skip_fact.gd:8,14`）
     5. `root_rolled_back`（`scripts/match/root_rollback_fact.gd:8,15`）
     6. `room_management`（`scripts/match/match_replay_commands.gd:112`、`scripts/net/authority/match_authority_lifecycle.gd:275`，房间管理审计事实）
   - **`RecordLog` 操作本身无候选**：`blocks.record_log`（`RecordLog.gd:5-8`）的 `type` 参数未绑定 `log_filter`/日志类型候选，`place` 未绑定 `area_name` 候选！
2. **日志字段（`log_field`，`json_maker/types.json:3227-3295`）与数值字段（`log_number_key`，`json_maker/types.json:3297-3335`）**：
   - `LogFieldValues.gd:8-16` 先读条目顶层键（`round`、`phase`、`type`、`actor`、`target`、`place`、`object`、`tags`、`data`），再读 `data` 子字典键。
   - 源码 `GameLog.record()` 与 `record_resource_payment()` 共写入 **50+ 个 `data` 键**，而 `log_field` 仅列了 17 个，漏掉了多组高频规则查询字段：
     - 资源支付与变化：`spent`、`purpose`（`game_log.gd:357`）、`now`（`game_log.gd:347,357`）、`key`、`before`、`after`（`EditDataNumber.gd:45`）
     - 出牌/抽牌/补牌：`extra`、`concealed`（`PlayAttack.gd:64` / `PlaySkill.gd:75` / `regular_play.gd:174`）、`forced`（`regular_play.gd:146,246`）、`from_index`（`DrawCardFromPlDeckToHand.gd:35`）、`limit`、`drawn`、`hand_before`、`deck_before`（`RefillHand.gd:79`）、`count`（`ReshuffleDiscard.gd:36`）
     - 战斗与威力：`powers`、`has_out`、`out_players`（`battle_resolver.gd:288`）、`field`、`source_name`（`power_sources.gd:41`）
     - 选项/时点/真名/移动/展示：`option_index`（`option_rules.gd:181`）、`time_points`（`time_point_checker.gd:46,142`）、`is_move`（`SetLocation.gd:72`）、`shown_count` / `hidden_count`（`ReleaseTrueName.gd:81` / `HideTrueName.gd:70`）、`card_names` / `viewers`（`ShowCards.gd:16`）
   - `log_number_key` 漏掉了常见数值 `data` 键：`spent`（支付魔力量，`game_log.gd:357`）、`before` / `after`（`EditDataNumber.gd:45`）、`limit` / `hand_before` / `deck_before`（`RefillHand.gd:79`）。
3. **支付用途（`payment_purpose` / `purpose`）无枚举候选**：
   - 源码真实写入 5 个有限约定值：`"regular_play"`（`regular_play.gd:156`）、`"effect_cost"`（`effect_manager/payment.gd:156`）、`"move"`（`Move.gd:42`）、`"effect_attack"`（`PlayAttack.gd:43`）、`"effect_skill"`（`PlaySkill.gd:56`）。编辑器在 `edit_magic.payment_purpose`、`pay_magic.purpose` 及日志筛选中均无候选。

### 4.7 玩家数据键（`GameData.new_player_data()`）

- **源码真值**：`scripts/system/global/game_data.gd:68-160` 共声明 **52 个顶层键** + **16 个二级路径键**（`out_of_game.*` 7 项、`side.*` 9 项），与 `scripts/match/replay_state_policy.gd:29` `PLAYER_FIELDS`（52 项）完全一致；此外 `scripts/system/operations/SetPlayerData.gd:41-43` 显式校验动态扩展键 **`known_info`**（且在 `data/` 卡牌 JSON 中被 `get_player_data_value` / `set_player_data` 实际读写）。
- **编辑器实现**：`json_maker/json_maker.gd:1639-1651`（`_load_player_keys()`）动态读取 `GameData.new_player_data()` 的顶层与二级键，并记录 `player_key_types[key] = _value_type(data[key])`，然后按 `types.json.player_key_filters`（`json_maker/types.json:3970-4002`）筛选。
- **发现的 3 处偏差**：
  1. **2 个幽灵键残留在 `player_key_names`**：`json_maker/types.json:3492-3493` 保留了 `"current_time_points"` 与 `"dynamic_time_points"`，二者在 `GameData.new_player_data()` 中均已不存在。
  2. **`player_number_key` 过滤器误排除了 3 个初值为 `null` 的玩家级数字覆盖键（P1）**：
     `GameData.new_player_data()` 中 `hand_limit`（`:136`）、`magic_limit`（`:137`）、`score_min`（`:139`）的初始默认值为 `null`（表示回退全局值，写入时为 `BaseNumber`）。由于 `_load_player_keys()` 记录它们的类型为 `"Nil"`，而 `types.json:3975-3980` 定义 `player_number_key.values = ["BaseNumber"]`，导致在 `edit_data_number`、`get_rank_by_data_number`（以及 `get_data_number` 的 `player_countable_key`）的下拉候选中，**完全看不到 `hand_limit`、`magic_limit`、`score_min` 这 3 个核心数字字段**！
  3. **动态契约键 `known_info` 缺失**：`SetPlayerData.gd:41` 显式将其纳入六类正式值契约之一，且被真实卡牌 JSON 使用，但因不在 `new_player_data()` 初始字典中，`player_key` 下拉中不可见。

### 4.8 对象可读/可写属性（`GetProperty` / `SetProperty` / `FilterByProperty` / `GetExtremeByProperty`）

- **源码真值**：
  - `GetProperty.gd:6-21`、`FilterByProperty.gd:6-15`、`GetExtremeByProperty.gd:6-28` 可读任意对象 `get_property_list()` 上的属性。
  - `SetProperty.gd:9-29` 写入后强制调用 `Schema.declaring_owner(object, property)`（`scripts/match/replay_state_policy.gd:4-20,40-130`）上报变更——若写入未声明在 `TYPES` 中的属性，或写入 `RUNTIME_FIELDS` / `birth_only` 只读属性，会触发 `ReplayChanges.report_unrecorded()` 报错或破坏回放一致！
- **编辑器实现**：`json_maker/json_maker.gd:852-883` 反射 `types.json.object_classes.scripts`（14 个类，`json_maker/types.json:4024-4041`）的全部 `PROPERTY_USAGE_SCRIPT_VARIABLE` 属性；`property_names`（`json_maker/types.json:4043-4094`）提供 50 个中文名。
- **发现的 4 处偏差**：
  1. **缺 `BaseFunc` 类**：`scripts/system/base_*.gd` 共 15 个文件，`object_classes.scripts` 覆盖 14 个，漏掉了 `scripts/system/base_func.gd`（操作对象，`create_func` / `counter` 可操作）。
  2. **70 个反射属性缺中文名（含 3 个真实卡牌 JSON 正在读取的属性）**：
     - 卡牌 JSON 已通过 `get_property` 实际读取却无中文名的 3 个属性：**`_ignore_limit`**（`base_skill.gd`）、**`_printed_benefit`**（`base_location.gd`）、**`_self_vars`**（`base_buff.gd` / `base_effect.gd`）。
     - 其余 67 个无中文名属性分散在 `base_object`(7)、`base_card`(5)、`base_handcard`(5)、`base_buff`(2)、`base_master`(4)、`base_servant`(3)、`base_effect`(25)、`base_location`(6)、`base_map_area`(7)、`base_number`(2) 中。
  3. **未区分可读属性与 `SetProperty` 可写属性（P1）**：`set_property` 与 `get_property` 共用同一套 `object_property` 控件（`types.json:2798`），会把 `_from_ref`、`_from_value`（非持久化弱引用内部字段，`replay_state_policy.gd` 未声明，写入必报 `report_unrecorded`）、`_runtime_context`（`RUNTIME_FIELDS`）、`_servant_class`（`birth_only`）等全部暴露在 `set_property` 下拉中。
  4. **`property_sources`（`game_data_key` / `map_data_key`）暴露内部 `_model` 字段**：`json_maker/types.json:3961-3969` 反射 `game_data.gd`（17 vars）与 `map_data.gd`（24 vars）时，会把两者的底层容器 `var _model` 一并反射进下拉，且这 41 个字段在 `property_names` 中几乎全无中文名。

### 4.9 其余有限枚举与完全缺控件的参数总表

| 枚举项 / 操作参数 | 游戏源码真值 | 编辑器现状（`types.json` / `json_maker`） | 对齐结论 |
| :--- | :--- | :--- | :--- |
| `cost_types`（效果费用类型） | `scripts/system/effect_manager/payment.gd:56-68,158-161`：仅数字（魔力）与 `{"type": "command_spell", "amount": N}` | `types.json:1391-1397`：`[{"type": "command_spell", "shown": "令咒", "amount": true}]`，`json_maker_ui.gd:1304-1322` 消费 | **完全对齐** |
| `requirement_types`（打出条件） | `scripts/system/play_rules.gd:55-61`（`min_magic`）+ `scripts/system/regular_play_queries.gd:6-7`（`extra_with_batch`） | `types.json:4121-4149`：`min_magic`（`value:int`）、`extra_with_batch`（`attributes` + `count:int`），`requirements_field.gd:24` 消费 | **完全对齐** |
| `zoom_kinds`（卡图放大方式） | `scripts/system/global/load_helper_assets.gd:22-25`：`["card", "avatar", "token"]` | `types.json:1256-1260`：`["card", "avatar", "token"]`，`zoom_kind_field.gd:6` 消费 | **完全对齐**（注：属双份维护，非反射自 `LoadHelper.ZOOM_KINDS`） |
| `value_sources`（卡库文字值收集） | `data/tag_list.json` + 御主/从者 `tag` 字段 | `types.json:4013-4023`：`card_tag` 扫 `tag_list` / `master` / `servant` 的 `tag` 键 | **对齐**（注：未包含 `tags` 复数数组键中的标签，且 `get_cards_by_tag_fr_arr` / `get_by_tag` 的 `tag` 形参未列在 `param_kinds`，只有 `tag_name` 列了 `card_tag`——**`get_by_tag.tag` 漏绑 `card_tag` 控件！**） |
| `internal_name_sources` | 卡名、状态名、效果名、对象名 | `types.json:3915-3960` | **缺口**：`effect_name` 与 `buff_name` 均设 `kinds: []` 且不含内置特殊效果名（10 项）和内置 `defeat` 状态名（见 3.2 节） |
| `magic_source`（`can_gain_magic.source`） | `CanGainMagic.gd:17` 查 `cannot_gain_magic_from_<source>`；`base_map_area.gd` 存在 `_magic_source` 字段（如 `"workshop"`） | `types.json:3030-3036`：`""`、`"workshop"` | 基本对齐（目前规则仅用 `workshop`，建议从地图配置反射 `_magic_source` 保持同步） |
| `pending_key` / `pending_number_key` | 全仓库 `begin_pending_action()` 写入的键：`amount`（`EditMagic`/`EditScore`/`payment`）、`card`（`CloseCard`/`card_zones`）、`effect`（`effect_activation`）、`situation`（`situation_resolver`）、`from_zone`、`to_zone`（`card_zones`） | `types.json:3037-3068`：`pending_number_key` 仅 `amount`；`pending_key` 完整列齐 6 项 | **完全对齐** |
| `battle_mode`（`set_battle_result.mode`） | `scripts/system/operations/SetBattleResult.gd:13`：`["replace", "add", "losers_only"]` | `types.json:2979-2994`：`replace`、`add`、`losers_only` | **完全对齐** |
| `card_category` | `basic`、`class`、`non_basic`（`""` 表示不限） | `types.json:2938-2955` & `kinds.attack.category` | **完全对齐** |
| `op`（`calculate_number.op`） | `scripts/system/operations/CalculateNumber.gd:12-30`：`+`/`add`、`-`/`sub`、`*`/`mul`、`/`/`div`、`%`/`mod`、`min`、`max` | `types.json:2908-2937`：`+`、`-`、`*`、`/`、`%`、`min`、`max` | **功能对齐**（符号形式已全覆盖 7 种运算，别名无需重复） |
| `dict_key` | `_specials` 的 `SKILLS`/`ATTACKS`/`BUFFS`/`COMMAND_SPELLS` + 地图结构键 `MAP_AREAS`/`LOCATIONS`/`EVENTS` | `types.json:3336-3364`：7 项 | 基本对齐（注意 `get_dictionary_value`/`set_dictionary_value` 亦用于自由键名的 `_values`/`extra_zones`，此表作为常用候选合理） |
| `power_source_tag` | `scripts/system/power_sources.gd:11-13,37-39` & `GetPlayerPowerBreakdown.gd:9-12,35-38`：10 对象类型 + `self`/`others` + `board`/`location_benefit` + 3 个 `field` 标签（`power`、`total_power_bonus`、`card_power`） | `types.json:3365-3422`：列齐前 14 项，**缺 3 个 `field` 标签**（`power`、`total_power_bonus`、`card_power`，源码 `power_sources.gd:37` 实际写入 `tags`） | **小幅缺口（P2）** |
| **`skip_phase.phase_name`** | `scripts/system/operations/SkipPhase.gd:17,48-52` & `game_progress.gd:40-65`：严格校验必须是 **`"prepare"` / `"outpost"` / `"action"` / `"battle"`** | **完全无 `kind` 控件**（`blocks.skip_phase` 无 `kinds`，`phase_name` 甚至不在 `param_names`） | **严重缺口（P1）** |
| **`restrict_abilities.phase_mids`** | `scripts/system/ability_restrictions.gd:38-40` & `game_progress.gd:40-65`：**`"prepare_phase"` / `"outpost_phase"` / `"action_phase"` / `"battle_phase"`** | **完全无 `kind` 控件**，且不在 `param_names` | **严重缺口（P1）** |
| **`action_requirements` 要求名** | `scripts/system/action_rules.gd:16-20`：内置常量 **`"command_spell_used"`** | **完全无候选**（效果通过 `add_to_array` 写入玩家 `action_requirements` 时只能手填字符串） | **缺口（P1）** |
| **`create_func.func_name`** | `scripts/system/operations/CreateFunc.gd:7`：必须是 `AllOperations.TABLE` 中的 222 个操作名之一 | **完全无操作名候选控件**，且不在 `say` 与 `param_names` 中 | **缺口（P1）** |
| **`get_by_tag.tag`** | `scripts/system/operations/GetByTag.gd`：形参名为 `tag`（而非 `tag_name`） | `param_kinds` 只声明了 `"tag_name": "card_tag"`（`types.json:2803`），**漏了 `"tag": "card_tag"`** | **缺口（P1）** |

---

## 五、优先级分级整改建议清单

### P0（阻断 / 编辑器产出会被游戏拒收或静默失效）
1. **补齐 `queue_optional_effect_for_players` 的容器声明**：在 `json_maker/types.json` 为其补充 `"script": ["funcs"]` 与 `"kinds": {"options": "options"}`（核对 UI 能否同时兼容 C 形 `funcs` 与 `options` 切换），否则该操作无法通过积木可视化编辑。
2. **严格隔离 `funcs` 与 `power_query` 作用域**：
   - 校验器 `json_maker/json_maker.gd:_check_effect_shape()` / `_check_block()` 与拖拽 `json_maker/json_maker_ui.gd:_accepts()` 需接入 `BoardPowerQuery.supports_descriptor()`（25 项）与 `AllOperations.TABLE`（222 项）双作用域隔离；
   - 在非局势/事件卡种的效果表单中隐藏或警告 `power_query`；
   - 同步 `EffectDescriptorCheck` 对 `sub_func` 的拒绝策略，避免编辑器产出不合法的 `method` 块。
3. **处理 `pay_magic` 与 33 个操作的内部运行期参数**：
   - 在 `_reflect_params()` 或 `types.json` 全局黑名单中屏蔽运行期内部参数（`context`、`source_context`、`expected_player`、`expected_magic`）；
   - 将 `pay_magic` 移出卡牌作者可见积木箱（或在规则层明确卡牌作者只使用 `edit_magic`）。

### P1（违反「严格可发现」标准——有限规则枚举缺少与源码同步的候选）
4. **建立内置特殊效果名与内置 Buff 名候选**：反射/同步 `scripts/system/effects/*.gd`（7 项）+ `SetLocation.AREA_LOCKED` + `CanGainMagic` 规则名（共 10 项效果名）以及 `DefeatBuff.DEFEAT_BUFF_NAME`，同时接入 `items.effect.effect_name` 与 `card_has_effect` / `board_has_effect` / `player_buffs_have_effect` / `map_area_has_effect`。
5. **补齐完全缺失控件的有限枚举参数**：
   - `skip_phase.phase_name`（从 `GameProgress.phases[i].name` 反射：`prepare` / `outpost` / `action` / `battle`）；
   - `restrict_abilities.phase_mids`（从 `GameProgress.phases[i].mid` 反射：`prepare_phase` / `outpost_phase` / `action_phase` / `battle_phase`）；
   - 卡牌 `keywords`（同步 `ApplyCardKeywords.TRUE_NAME_RELEASE`）；
   - 卡牌 `initial_zone`（绑定 `player_zone_path`）；
   - `get_by_tag.tag`（绑定 `card_tag`）；
   - `create_func.func_name`（绑定 222 个常规操作名）；
   - `record_log.type`（绑定日志类型）与 `record_log.place`（绑定 `area_name`）；
   - `action_requirements` 内置要求名（反射 `ActionRules.REASONS`）与 `payment_purpose`（5 个约定值）。
6. **修复现有枚举的缺项与误筛**：
   - `servant_class` 补充已实装的 `avenger`（或直接从 `data/selection_modes.json` + 已加载从者目录动态收集特殊职阶）；
   - `log_filter` 补充 6 种缺失日志类型（`player_number_changed`、`skill_awakened`、`servant_assigned`、`phase_skipped`、`root_rolled_back`、`room_management`），同步补全 `log_field` / `log_number_key` 高频字段；
   - `player_key_filters` 修正 `player_number_key` / `player_countable_key`（把 `hand_limit`、`magic_limit`、`score_min` 纳入，勿因初值 `null` 被筛掉），并纳入 `known_info`、删除 2 个幽灵键 `current_time_points` / `dynamic_time_points`；
   - `set_property` 拆出独立 `object_writable_property` 控件，按 `replay_state_policy.gd` 过滤掉不可写/运行期内部字段（如 `_from_ref`、`_from_value`、`_runtime_context`、`_servant_class`）；
   - `select_cards_field.gd` 补齐 `choice_queries.gd` 已支持的声明式筛选字段（尤其 `owner`、`card_type` 有限枚举）。

### P2（元数据漂移、类型精度与体验完善）
7. **统一 `no_result` 与 `blocks[x].result` 单一真值**：消除 `has_result()` 与 `result_of()` 分裂；纠正 `deal_player_cards` / `defeat` / `remove_defeat` 等真实有返回值的操作，补齐 15 个无返回类型操作的标注，并把 `_reflect_return()` 的 `load()` 改为 `_load_op_script()`。
8. **修复非字面量默认值反射**：重点保护 `edit_card_attributes.set_attributes = [""]` 不被编辑器保存成空数组 `[]`，并支持常量数组默认值的读取。
9. **补齐中文名与分组缺口**：
   - `time_point_groups` 补入 6 个落入「未分类」的时点；
   - `param_names` 补齐 57 个业务形参中文名；
   - `object_classes` 补入 `base_func.gd`，`property_names` 补齐常用属性中文名（优先 `_ignore_limit`、`_printed_benefit`、`_self_vars`），`property_sources` 过滤 `_model` 内部字段；
   - `power_source_tag` 补齐 `power` / `total_power_bonus` / `card_power` 三个 `field` 标签；
   - `card_zones` 扩展以支持「生成牌向导」放入技能区或 `out_of_game.*` / `side.*`。
