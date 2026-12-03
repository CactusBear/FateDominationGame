# json_maker 编解码器、字段控件与纯 UI 可建性深度调研报告

> 对应调研票：GitHub #6  
> 调研口径：**纯 UI 从零可建（规则行为语义等价）+ 既有卡零透传盲区**  
> 调研范围（一手源码）：
> - `json_maker/json_codec.gd`（445 行）、`json_maker/json_maker_ui.gd`（4757 行）、`json_maker/json_style.gd`（140 行）、`json_maker/json_maker.tscn`（1032 行）
> - 关联数据层与 schema：`json_maker/json_maker.gd`（1741 行）、`json_maker/types.json`（4150 行）
> - 全部 8 个专用字段控件：`json_maker/fields/{dict,faces,range,requirements,select_cards,select_location,select_players,zoom_kind}_field.gd`
> - 游戏侧消费源码：`scripts/system/global/load_helper.gd`、`scripts/system/base_func.gd`、`scripts/system/effect_manager/{func_executor,choice_queries,choice_submissions,option_rules}.gd`、`scripts/system/global/{board_power_query,effect_descriptor_check,load_game,load_game_entities}.gd`、`scripts/system/{play_rules,regular_play_queries,area_action_rules}.gd`、`scripts/system/operations/{FlipCardFace,BuildCard,BuildEffect,AskPlayerOption,AskPlayersSecretOption,QueueOptionalEffectForPlayers,ForFunc,ForeachFunc,ScheduleEffectOnTimePoint,GetPlayerTotalPower}.gd`、`scripts/ui/text/card_desc_text.gd`
> - 全仓实测基线：`data/` 下全部 **71 份**真实卡牌/配置 JSON（共 269 条操作列表）

---

## 一、执行摘要与阻断分级总表

本次源码审查与全仓 71 份真实数据实测表明：**`json_maker` 当前已能无损打开并回编大部分既有卡牌（269 条操作列表回编比对 0 次失败、0 处 `raw` 退化、0 处块级 `extra`），但在「纯 UI 从零可建」和「既有卡零透传盲区」口径下，存在多处 P0/P1 级结构性缺口**。最突出的共性问题是：**多个控件与分支在遇到不支持的结构时提示“请在右边 JSON 里改”，但场景 `json_maker/json_maker.tscn:559-565` 中的 `JsonView` 是 `editable = false`（只读），构成事实上的编辑死胡同**。

### 阻断级别定义
- **P0（硬阻断 / 隐身黑洞 / 静默丢数据）**：既有官方卡牌打开后逻辑直接消失/完全不可编；纯 UI 从零无法造出对应游戏规则；或编辑操作会静默丢弃逻辑/无法保存。
- **P1（严重能力缺口 / 高频误导）**：游戏侧已消费的字段在 UI 中不可编或仅透传；类型门禁大面积误拒合法操作；共享数据/索引管理缺失。
- **P2（边界缺陷 / 体验与健壮性问题）**：防御性约束不足、未保存保护缺失、视觉/代码死角。

### 全部缺口分级总表

| 编号 | 级别 | 类别 | 核心问题 | 一手源码位置与真实数据影响 |
|---|---|---|---|---|
| **B-01** | **P0** | Codec + UI | **C 形容器参数收到单步 `desc` 字典时，整段循环体在 UI 中彻底隐身** | `json_codec.gd:88-107` + `json_maker_ui.gd:2101,2114,2158`；真实影响 **4 处**（库丘林 `00003_cu_chulainn.json:412-425`、安哥拉曼纽 `00008_angra_mainyu.json:431-476,972-1014`，含整段 `ask_player_option`） |
| **B-02** | **P0** | Codec | **`desc` 槽回编传入丢弃的临时数组 `[]`，在 `desc` 内嵌入积木会导致前置步骤静默丢失、`self_var` 悬空**；且 UI 无法新建 `desc` 槽 | `json_codec.gd:277-278`；`json_maker_ui.gd:2511-2512,3235`；真实数据已有 9 处 `desc` 槽 |
| **B-03** | **P0** | UI + Schema | **`build_effect` 无 `effect_data` 编辑器**：参数退化为 36 字截断按钮，纯 UI 既不能新建也不能修改动态效果 | `json_codec.gd:108`、`json_maker_ui.gd:2505,2668-2673`、`types.json:2570-2574`；真实影响木子总一郎 `00007_kuzuki_souichirou.json:670-718` |
| **B-04** | **P0** | UI + Schema | **`queue_optional_effect_for_players` 未声明 `script` 与 `options`**：其 `options` 数组退化为不可编 `lit`、`funcs` 退化为死标签 `（一串积木）` | `json_codec.gd:77,89,412-422`、`json_maker_ui.gd:2529-2531`、`types.json:2361-2365`；真实影响事件卡 `contain_third_party.json:127-169` |
| **B-05** | **P0** | Field + UI | **`faces_field.gd` 不支持编辑双面卡各面的 `effects`（且 `JsonView` 只读）**；若某面 `effects` 触发校验错误，右侧会拦截保存但 UI 无法修改 | `faces_field.gd:3-5,10-12,32,35-45`、`json_maker.tscn:559-565`、`json_maker_ui.gd:640-654,676-694`、`FlipCardFace.gd:99-103` |
| **B-06** | **P0** | UI | **`option_quantity_index`（`qty` 槽）下标写死为 `0`，UI 无任何入口可修改为第 2/3… 选项** | `json_maker_ui.gd:464,2521-2523,3367-3393`；删除选项 `1945,2225` 也不重排 `qty.i` |
| **B-07** | **P0** | UI | **`tag_list`（`shape: "array"`）完全不可用**：打开显示为空白页，新建返回 `{"items": []}` 与校验要求 `Array` 直接冲突导致永远无法保存 | `types.json:892-899`、`json_maker.gd:176-177,208-213`、`json_maker_ui.gd:880,1531` |
| **B-08** | **P0** | UI | **自定义战区 `map_area.locations` 在 UI 中被硬编码跳过**，纯 UI 无法为御主附带的自定义战区（如固有结界）创建/编辑席位 | `json_maker_ui.gd:1400-1404`（`if ... or str(inner.item) == "location": continue`） |
| **B-09** | **P0** | Codec | **`if` 块内子节点若再带行内 `cond`（仅当），回编时被外层 `forced_cond` 静默覆盖丢弃**；空 `if` 块含子积木条件时仍会吐出死代码 | `json_codec.gd:194-207,221-225` |
| **B-10** | **P0** | UI | **`list` 槽纯 UI 无法从零构造，且已有 `list` 槽只能 `＋` 追加、不能删除元素**；数组嵌套字典含占位符时 `_has_placeholder` 漏检退化为 `lit` | `json_codec.gd:91-95,412-422`、`json_maker_ui.gd:2954-2957,3013-3024` |
| **B-11** | **P1** | Type Gate | **类型门禁系统性误判：全仓真实卡牌有 59 处合法连线被 `type_fits` 拒之门外**（泛型数组取值标死 `BaseCard`、父类→子类单向拦截、`preview_hidden` 错配 `Array[BaseCard]`、`no_result` 与 `result` 16 处矛盾） | `json_maker.gd:913-998,1035-1036`、`json_maker_ui.gd:472-477,2376,2823-2874`、`types.json:1658,1693,2820,4095` |
| **B-12** | **P1** | UI + Schema | **`upgrade_skill.is_awakened` 在 7 名御主官方卡全存在但未进 `types.json`**；游戏侧 `load_game_entities.gd:26` 消费该键，UI 只能透传不能编 | `types.json:505`、`load_game_entities.gd:26`、全仓 7 份 `data/masters/*/0000*.json` |
| **B-13** | **P1** | Field | **`requirements_field.gd` 不支持 `shown_note`（卡面打出条件文案）**，且 `_reset` 切换类型会直接 `entry.clear()` 清掉 `shown_note` 与未知键 | `requirements_field.gd:89-126`、`types.json:4121`、`card_desc_text.gd:57-61` |
| **B-14** | **P1** | Field | **`select_cards_field.gd` 不支持游戏侧仍支持的声明式字段**（`source`/`owner`/`mandatory_source`/`card_type`/`exclude_source_card`/`excluded_source`/`attributes`/`property_filters`/`max_power`）；既有声明式配置在 UI 中显示为空候选框 | `select_cards_field.gd:6-64`、`choice_queries.gd:60-117` |
| **B-15** | **P1** | Field + UI | **`field_stacks`（`select_cards`/`select_players` 候选积木）脱离四大管道**：不走 `_fill_middle_numbers`、不走 `_empty_issues` 校验、不进 `_all_nodes_of_current`（变量号碰撞风险）、不进 `_var_groups`；`select_players_field` 关闭时忘调 `_forget` | `json_maker_ui.gd:770-785,806-812,2823-2831,3357-3364,3510-3521`、`select_players_field.gd:20-22` |
| **B-16** | **P1** | UI | **`effect_numbers` 缺少列表管理与共享绑定能力**：纯 UI 无法让两处空位共享同一个 `number_index`、无法清理孤儿数字、无法编辑 `is_float`/`is_pure_number` | `json_maker_ui.gd:3030-3060,3113-3120` |
| **B-17** | **P1** | Field + Schema | **`dict_field.gd` 与 `values` 范围不完整**：仅 `skill`/`buff` 声明了 `values`（游戏侧对全部 `BaseObject` 均读取 `values`），且未提供游戏侧支持的 `BaseNumber` 数字声明表单 | `dict_field.gd:6,105-138`、`load_helper.gd:376,382-387`、`types.json` |
| **B-18** | **P1** | UI + Validate | **`power_query` 与普通 `funcs` 无拖放隔离与保存校验**：任意写操作可拖入 `power_query`，威力专有积木可拖入普通 `funcs`，直到进游戏才被 `EffectDescriptorCheck` 拒收 | `json_maker_ui.gd:1614,3197-3203`、`json_maker.gd:1212-1257`、`board_power_query.gd:7-31`、`effect_descriptor_check.gd:185-210` |
| **B-19** | **P1** | UI | **「＋ 加一条效果」强行写入 `is_manual=true, once_per_game=true, source_bound=true`**，与多数被动/常驻效果默认语义相反且藏在折叠盒内 | `json_maker_ui.gd:1553-1567,1600` |
| **B-20** | **P1** | Field | **`select_location_field.gd` 仅列出启动期 `MapData.areas`，无法选择自定义战区名（如御主固有结界）**；且对 `target_slot="move_target"` 与运行时提交校验口径存在分叉风险 | `select_location_field.gd:5,49-69`、`area_action_rules.gd:195-216`、`choice_queries.gd:248-263` |
| **B-21** | **P1** | UI | **「程序用的名字」折叠盒混装了非命名功能字段**（`faces`、`values`、`alias_names`），所有 `advanced: true` 字段被统一归入该误导标题；且任何未在 `types.json` 声明的未知键均完全隐身透传 | `json_maker_ui.gd:906-921` |
| **B-22** | **P2** | Codec + UI | **`method`（`self_var`+`sub_func`）前后端状态割裂**：运行时已禁止 `sub_func`，但 codec/UI/validate 仍接收，且 UI 无创建入口；若清空 `target` 回编会写出非法 `self_var` | `json_codec.gd:55-58,229-231`、`json_maker_ui.gd:2091-2094`、`load_helper.gd:641-643,664`、`effect_descriptor_check.gd:164-165,241` |
| **B-23** | **P2** | UI + Field | **多处字段/交互边界缺陷**：打开/新建不检查 `dirty` 直接覆盖原稿；`range_field` 允许负数；`select_players_field` 允许 `min=-1` 及 `min>max`；`choice` 下拉无法清空或显示未知值；`_cost_editor` 不可改 `can_change`；`build_card` 动态 `card_type` 时 `card_data` 按钮禁用；`zoom_kind_field` 允许清成未设；`json_style.gd` 注释提 `c_top` 但未实现 | 详见第三、四节各小节 |

---

## 二、`json_codec.gd` 编解码边界与退化点深审

`json_maker/json_codec.gd`（445 行）负责在游戏 JSON 与编辑器积木 AST 之间做无损往返转换。其总体设计采用「先逐条解码（`_decode_block`）→ 折叠单用相邻生产者与连续同条件（`_fold` / `_group_conditions`）→ 试回编并与原文 `same()` 语义比对，不一致则退回不折叠 `plain`」的安全网机制（`json_codec.gd:38-45`）。

### 2.1 Node（4 种节点类型）编解码矩阵

| Node 类型 | 识别条件（解码） | 模型字段 | 回编逻辑 | 退化/丢失/表达限制 |
|---|---|---|---|---|
| **`op`** | `raw is Dictionary and raw.has("func_name")`（`json_codec.gd:52-54`） | `t, func, params, var, cond, keys, extra`（可选 `tag_var, nested`） | `_encode_block`（`210-255`）：按 `keys` 原序回填已知键与 `extra`，新增键追加；若原 `keys` 非空且省略了 `var_index=-1` 或空 `parameters=[]`，不凭空补写（`246-250`） | 1. **`extra` 键完全透传、UI 不可见不可编**（`69-71,241-242,252-254`）；全仓现有数据 0 处触发，但一旦存在任何非 6 标准键即落入盲区。<br>2. 若 `raw.parameters` 非 `Array`（如非法数据），`63` 行静默吞成空数组 `[]`，且不会触发 `raw` 退化。 |
| **`method`** | `raw.has("self_var") and raw.has("sub_func")`（`55-58`） | `t, method, target({"s":"var","n"}), params, var, cond, keys, extra` | `_encode_block`（`213-214,229-231`）：`fields["self_var"] = int(target.self_var) if target is Dictionary and target.has("self_var") else target` | 1. **`target` 被改为非 `var` 槽时输出非法 JSON**：若在 UI 中把 `target` 清空（`lit: null`）或填字面量，`self_var` 会被写成 `null` 或字符串而非整数变量号。<br>2. **运行时已禁用 `sub_func`**：`load_helper.gd:641-643,664` 与 `effect_descriptor_check.gd:164-165,241` 均在 runtime 拒绝 `sub_func`（全仓 `data/` 实际使用 0 处）。 |
| **`if`** | 解码期由 `_group_conditions`（`129-148`）合成：要求连续非 `raw` 节点均有 `cond.s == "var"` 且引用同一变量号 `n` | `t, cond, body` | `_encode_stmt`（`194-205`）：先编 `cond`；若 `cond` 为 `null` 编为 `false`；若已在父 `if` 内（`forced_cond != null`），自动插入 `and_func` 合并；再把 `ref` 作为 `forced_cond` 传给每个子节点 | 1. **内层子节点若自带行内 `node.cond` 会被静默覆盖丢弃**：`_encode_block`（`221-225`）写 `if not has_cond and node.get("cond") is Dictionary:`，因此当 `forced_cond != null` 时直接忽略子节点自己的 `node.cond`！用户在 UI 中完全可以对 `if` 内部某积木右键“加一个「仅当」条件”（`json_maker_ui.gd:3307-3316` 未禁止），写完保存时静默丢失！<br>2. **空 `if` 块含嵌套条件积木时残留死代码**：`195` 行先对 `node.cond` 调用 `_encode_slot`（把条件积木 append 到 `out`），但 `body` 为空导致该步骤永远不被引用；若 `cond` 是字面量/变量，整个空 `if` 保存后静默消失。<br>3. **非 `var` 的 `condition` 无法折叠为 `if`**：若条件是 `lit` / `num` / `qty`，`135` 行跳过，只能保持行内 `仅当`。 |
| **`raw`** | 非 `Dictionary`，或既无 `func_name` 也无 `self_var+sub_func`（`49-50,59-60`） | `t: "raw", v: raw` | `_encode_stmt`（`192-193`）：`out.append(node.v)` 原样输出 | UI 渲染为灰色不可编积木「看不懂的一步（原样保留）」（`json_maker_ui.gd:2318-2329`），只支持删/移/复制，且在 `_group_conditions`（`135,141`）会打断条件合并。全仓现有数据 0 处触发。 |

### 2.2 Slot（10 种槽位形态，含内部 `omit`）编解码矩阵

| Slot 类型 (`s`) | 解码入口（`json_codec.gd`） | 回编行为（`258-312`） | 退化、盲区与表达限制 |
|---|---|---|---|
| **`lit`** | 默认兜底（`96,108`） | `return slot.get("v")`（`312`） | 任何未识别的 `Dictionary`（如 `build_effect` 的 `effect_data`、含深层占位符的普通字典）及未声明的选项 `Array`（如 `queue_optional_effect_for_players` 的 `options`）全部退化为 `lit`，UI 只能当截断按钮或原始 JSON 文本看，无法结构化编辑。 |
| **`num`** | `value is Dictionary and value.has("number_index") and value.size() == 1`（`98-99`） | `{"number_index": int(slot.i)}`（`260-261`） | 若字典除 `number_index` 外带多余键则退化为 `lit`；编解码本身不校验 `i` 是否越界 `effect_numbers`（校验在 `json_maker.gd:1269-1289`）。 |
| **`qty`** | `value.has("option_quantity_index") and value.size() == 1`（`100-101`） | `{"option_quantity_index": int(slot.i)}`（`262-263`） | 编解码支持任意下标 `i`，但 **UI 层写死只能创建 `i=0` 且无修改下标入口**（见 4.5 节）。全仓现有数据 0 处使用，但运行时 `func_executor.gd:31-37` 明确消费。 |
| **`var`** | `value.has("self_var") and value.size() == 1`（`102-103`） | `{"self_var": int(slot.n)}`（`264-265`） | 见 2.3 节变量折叠与作用域分析。 |
| **`block`** | 仅由 `_fold`（`124`）与 `_group_conditions`（`146`）折叠产生，或由 UI 拖放创建（`json_maker_ui.gd:3235`） | 先递归编内部参数到外层 `out`，若无 `var` 则 `_take_var(alloc)` 分配新号，把块 `append` 到 `out`，返回 `{"self_var": n}`（`266-276`） | **只允许在可接收 `out` 的上下文中展开**；一旦嵌进 `desc` 槽内部，`out` 是丢弃的 `[]`，前置步骤永久丢失！ |
| **`desc`** | `value is Dictionary and (value.has("func_name") or (value.has("self_var") and value.has("sub_func")))`（`104-107`） | `return _encode_block(slot.b, alloc, [])`（`277-278`） | **P0 双重致命缺陷**：<br>1. **回编丢弃前置步骤**：传给 `_encode_block` 的 `out` 是临时空数组 `[]`，`desc` 内任一子空位若是 `block` 槽（用户拖入取值积木），其编码结果会被 append 进该匿名 `[]` 后直接丢弃，留下悬空的 `{"self_var": n}`！<br>2. **触发 C 形容器隐身**：`ForFunc.gd:14` 与 `ForeachFunc.gd:17` 均兼容单字典 `body`（`body if body is Array else [body]`），`json_codec.gd` 将其解码为 `desc` 而非 `script`，导致 UI 在 `json_maker_ui.gd:2158` 直接跳过不渲染（见 B-01）。<br>3. **解码时忽略 `desc` 内部变量折叠**：`_collect_var_slots`（`159-164`）显式不进入 `desc`，因此 `desc` 内部即使引用紧邻前置变量也无法折叠。 |
| **`script`** | `value is Array` 且 `(declared and value.is_empty()) or is_block_list(value)`（`88-90`） | `return encode_list(slot.body, alloc)`（`279-280`） | 1. **依赖 `container_params` 声明**：未声明在 `types.json` `blocks[x].script` 的空数组会退化为 `lit: []`（例如 `queue_optional_effect_for_players` 的 `funcs` 参数）；非空时虽能靠 `is_block_list` 解码成 `script`，但 UI 仅对 `container_params` 画 C 形嘴，未声明的 `script` 在 UI 上只画一个不可编辑的静态文本 `（一串积木）`（`json_maker_ui.gd:2529-2531`）。<br>2. **`is_block_list`（`401-409`）全有或全无**：数组内只要混入一个非操作字典元素就整组退化为 `list` 或 `lit`。 |
| **`list`** | `value is Array and _has_placeholder(value)`（`91-95`） | 逐项 `_encode_slot` 返回数组（`284-288`） | **`_has_placeholder`（`412-422`）只检查字典自身顶层键，不递归字典内部值！** 若数组内是普通字典而字典的值含 `self_var` / `number_index` / `func_name`（如 `[{"actor": {"self_var": 0}}]`），`_has_placeholder` 返回 `false`，整组退化为不可编的 `lit`；同样，直接作为参数传入的普通字典（如 `record_log` / `query_log` 的过滤字典里夹带 `self_var`）也因 `108` 行退化为 `lit`，无法在其中引用变量或效果数字。 |
| **`options`** | `value is Array and option_params.get(func_name, []).has(index) and value.all(is Dictionary)`（`77-87`） | 逐项回编 `funcs`、保留 `opt` 其他键与原 `keys` 顺序；若 `item.has("reqs")` 且 `activation_requirements` 是数组，逐条回编 `reqs[ri]["funcs"]`（`289-311`） | 1. **只认声明不认形状**（`22,77`）：`option_params` 仅含 `ask_player_option[0]` 与 `ask_players_secret_option[1]`，遗漏了 `queue_optional_effect_for_players[4]`（`types.json:2361-2365` 未声明 `kinds.options="options"`），导致真实事件卡 `contain_third_party.json:135-168` 整段选项退化为 `lit`！<br>2. **变量表分配隔离不一致**：`item.body` 用外层 `alloc`（`293`），符合 `AskPlayerOption.gd:8` 共享变量表；但 `activation_requirements[ri].funcs` 用 `encode_effect_list(item.reqs[ri])` 独立从 `max_var+1` 分配（`308`），而解码时 `85` 行却传了外层的 `stats`！如果选项 `activation_requirements` 与外层恰好使用了相同 `var_index`（如都从 0 开始），`var_stats` 会把两边读写混为一谈，导致外层或前置条件内的合法单用变量被误判为 `writes > 1` 而**无法折叠**！<br>3. **选项内 `select_cards.candidates` / `select_players.candidates` 未由 `codec` 解码**：完全由 UI 层 `field_stack` 单独管理，导致 `var_stats` 在解码外层时若扫描到 `option` 里的 `select_cards.candidates`（`_walk_vars` 372-373 递归所有键！），其内部 `var_index: 0` 会直接污染外层 `stats.writes[0]`！ |
| **`omit`** | 不在解码产生，由 UI `_new_op` / `_render_op` 补齐可选参数时创建（`json_maker_ui.gd:501,510-517`） | 末尾连续 `omit` 截断不写（`216-218`）；中间 `omit` 若带 `loop: true` 写 `null`，否则写默认值 `slot.get("d")`（`281-283`） | 若可选参数默认值是 `BaseNumber`，需依赖 UI 层 `_fill_middle_numbers`（`json_maker_ui.gd:806-830`）把中间 `omit` 替换为 `num` 槽；但 `field_stacks`（`select_cards`/`select_players` 候选串）不走 `_fill_middle_numbers`，导致其间省略的 `BaseNumber` 参数会写出 `null`（`omit.d == null`）！ |

### 2.3 折叠规则（`_fold`）与变量统计（`var_stats`）实测与边界

- **全仓 71 份 JSON、269 条操作列表实测结果**：
  - 回编比对失败退回 `plain`：**0 / 269**（现有数据的无损往返安全网全部通过）。
  - 含「同变量号多次写入（`writes[n] > 1`）」导致该变量无法折叠的列表：**12 条**，涉及：
    - `data/attacks/basic/surveil/surveil.json`（`eff[0].opt[0].req[0]`, var `[2]`）
    - `data/events/origin/contain_third_party/contain_third_party.json`（`eff[1].funcs`, var `[0]`）
    - `data/masters/00002_tohsaka_rin/00002_tohsaka_rin.json`（`eff[1].opt[0]`, var `[0]`）
    - `data/masters/00004_matou_sakura/00004_matou_sakura.json`（`eff[0].funcs`, var `[17]`）
    - `data/masters/00006_kotomine_kirei/00006_kotomine_kirei.json`（`eff[0].funcs`, var `[12]` 与 `[0,1,2,3]`）
    - `data/servants/00004_medusa/00004_medusa.json`（`eff[0].opt[0]`, 14 个复用变量）
    - `data/servants/00007_heracles/00007_heracles.json`（3 处 `eff[0].funcs`, var `[3]`）
    - `data/servants/00008_angra_mainyu/00008_angra_mainyu.json`（2 处 `eff[0].opt[0]`, var `[28]` 及 `[0,1,2,16,3,28]`）
- **折叠机制的 4 个结构性限制**：
  1. **严格逆序相邻折叠**（`json_codec.gd:118-124`）：从右到左扫描当前节点的变量引用，遇到第一个不在 `out.back()` 或不可折叠的变量就 `break` 停止，因此即使更左边的参数可折叠也不会继续尝试。
  2. **条件生产者不折叠**（`154` 行 `node.get("cond") != null` 返回 `false`）：带 `condition` 的步骤不能被折进后续空位。
  3. **`_walk_vars` 跨独立作用域误计数**（`361-376`）：仅跳过 `is_effect_data`（`value.has("effect_name")`，`357-358`），**未跳过**有独立 `_self_vars` 的 `activation_requirements`（`option_rules.gd:135` 每次重置 `set_self_vars([])`）、`select_cards.candidates`（`choice_queries.gd:128` 每次重置 `set_self_vars([])`）以及 `schedule_effect_on_time_point` 延迟效果体，导致子作用域复用 `var_index: 0` 时把外层 `writes[0]` 抬高到 `>= 2`，阻断外层折叠。
  4. **`read_vars` 漏看 `extra` 但 `_walk_vars` 全扫**（`334` vs `372`）：两者口径不对称。

---

## 三、8 个专用字段控件（`json_maker/fields/*.gd`）逐一深审

所有 8 个专用控件在 `json_maker/json_maker_ui.gd:10-19` 注册到 `FIELD_EDITORS`，由 `_field_row`（`1063-1067`）实例化并通过 `row.set_meta("field_editor", editor)` 保活。以下逐一对照游戏侧真实消费代码审计其覆盖范围、盲区与硬编码假设。

### 3.1 8 个专用控件能力与缺口总览

| 控件脚本 | 挂载对象/字段（`types.json`） | 游戏侧一手消费代码 | 能编什么 | 不能编什么 / 硬编码假设 / 缺陷 |
|---|---|---|---|---|
| `dict_field.gd` | `skill.values`, `buff.values` | `load_helper.gd:376,382-387`（全部 `BaseObject`） | 任意字符串键 + `bool` / `int|float` / `String` / 裸 JSON 字符串 | 1. 仅 `skill`/`buff` 声明，其余 8 种对象虽被游戏消费却无入口；<br>2. 游戏支持 `BaseNumber` 声明字典（`raw.has("number")`），控件无数字对象模式只能手敲 JSON；<br>3. 非字典异常提示“去右边 JSON 改”，但 `JsonView` 只读（`dict_field.gd:15`）。 |
| `faces_field.gd` | `attack/skill/upgrade_skill/event/situation/command_spell/thing` 的 `faces`（全部标 `advanced: true`） | `load_helper.gd:390-391`、`FlipCardFace.gd:18,64-103` | 增删其他面、编辑每面的普通卡面 `fields` | 1. **P0：不渲染也不复制各面的 `effects`**（`faces_field.gd:3-5,10-12,32,35-45`），注释和提示称“在右边 JSON 改”但 `JsonView` 只读；<br>2. 仅复制 `fields` 不初始化 `effects: []`，而 `FlipCardFace.gd:18` 走 `BuildCard`→`load_effects` 需要合法结构；<br>3. 藏在标题误导的「程序用的名字」折叠盒内。 |
| `range_field.gd` | `option.quantity_range` | `load_helper.gd:577-578`、`battle_board_v2.gd:3668-3705`、`view_mirror.gd:33` | 设置/清除 `[min, max]` 两个整数，自动维护 `min <= max` | 1. `_spin` 默认 `min_value = -9999`（`json_maker_ui.gd:4076`），允许输入负数量范围；<br>2. 格式异常时提示“去右边 JSON 改”，但 `JsonView` 只读（`range_field.gd:30`）。 |
| `requirements_field.gd` | `attack/skill/upgrade_skill` 的 `play_requirements` | `play_rules.gd:17-25,55-61`、`regular_play_queries.gd:6-17`、`card_desc_text.gd:57-61` | 按 `types.json` `requirement_types` 增删 `min_magic`、`extra_with_batch` 的数值/属性参数 | 1. **P1：漏掉 `shown_note` 文本字段**（`card_desc_text.gd:60-61` 实际消费并显示在卡面），且 `_param_control`（`89-111`）压根不支持 `text` 控件；<br>2. 切换类型调用 `_reset`（`121-125`）会 `entry.clear()` 直接销毁已有 `shown_note` 或其他键；<br>3. 未知 `type` 只读透传不可编。 |
| `select_cards_field.gd` | `option.select_cards` | `load_helper.gd:583-584`、`choice_queries.gd:33-143,182-198`、`choice_submissions.gd:122-145` | 开关挑牌、`min`(≥0)、`max`(≥-1)、`candidates` 积木串、可选 `mandatory_candidates` 积木串 | 1. **P1：完全漏掉游戏侧声明式选牌 9 键**（`source`, `owner`, `mandatory_source`, `card_type`, `exclude_source_card`, `excluded_source`, `attributes`, `property_filters`, `max_power`），既有声明式配置打开后显为空槽；<br>2. 允许设置 `min > max`（如 min=3, max=1）；<br>3. `field_stack` 脱离 `_fill_middle_numbers` / `_empty_issues` / `_all_nodes_of_current` / `_var_groups`。 |
| `select_location_field.gd` | `option.select_location` | `load_helper.gd:586-587`、`choice_queries.gd:248-263`、`choice_submissions.gd:79-105`、`option_rules.gd:53,73-89`、`area_action_rules.gd:176-216` | 开关挑席位、`target_slot`（`""`/`"unlimited"`/`"move_target"`）、`allowed_origin_areas` 与 `forbidden_target_areas` 多选 | 1. **P1：区域候选写死取 `MapData.areas`**（`49-52`），无法输入/选择御主自定义战区名（如固有结界）；<br>2. `target_slot="move_target"` 仅在 `area_action_rules.gd:195` 的候选查找 `first_effect_location_target` 特殊处理，提交校验 `choice_queries.gd:263` 调用 `effect_slot_accepts`（`area_action_rules.gd:210-216`）并未单独判断 `"move_target"`（仅按容量放行）；<br>3. 非字典值提示“去右边 JSON 改”，但 `JsonView` 只读（`25` 行）。 |
| `select_players_field.gd` | `option.select_players` | `load_helper.gd:590-591`、`choice_queries.gd:200-236`、`choice_submissions.gd:25-47`、`option_rules.gd:57-60` | 开关挑玩家、`min`、`max`、`candidates` 积木串 | 1. **关闭挑人时忘记调用 `_forget` 清理 `ui.field_stacks`**（`20-22`，对比 `select_cards_field.gd:25,67-71`）；<br>2. `_count_spin`（`36-46`）对 `min` 也允许 `-1` 且允许 `min > max`，并硬上限 `max_value = 99`；<br>3. 同样受 `field_stacks` 脱离四大管道影响；且不支持单字典/字符串形式 `candidates`（`choice_queries.gd:203`）。 |
| `zoom_kind_field.gd` | 各卡种 `zoom_kind` 及御主/从者的 `*_zoom_kind` | `load_helper_assets.gd:109-112`、`load_game.gd:319-324,393-397`、`base_object.gd:29-42` | 下拉选择 `zoom_kinds`（`card`/`avatar`/`token`）或「未设」删键，未知值保留显示 | 1. `card_back_img` 在 `types.json` 中无对应 `card_back_img_zoom_kind`；<br>2. 允许用户将已选图卡的 `zoom_kind` 改回「未设」，按 `base_object.gd:29` 会导致该图在游戏中失去放大能力，而保存校验 `json_maker.gd` 未对此告警。 |

### 3.2 各字段控件关键源码细节补充

1. **`json_maker/fields/dict_field.gd:1-164`**：
   - 第 33 行新增空行时默认类型为 `false`（是否）；修改键名（`81-95`）在重复时显示警告并不覆盖，逻辑稳妥。
   - 第 117-118 行数字控件将整数值压成 `int`，小数留 `float`；第 127-137 行「JSON」类型仅提供单行 `LineEdit`，输入合法 JSON（含嵌套数组/字典）可写回。
   - 对照 `scripts/system/global/load_helper.gd:382-387`：`values` 支持 `raw is Dictionary and raw.has("number")` 自动转为 `BaseNumber`，并且 `load_object_extras` 对所有卡种（master/servant/attack/skill/event/situation/command_spell/buff/thing）均生效；全仓 71 份数据中当前 `values` 仅用到 5 项（2 bool、2 str、1 number），但未来任意卡种若需在 `values` 里写命名 `BaseNumber`，在 `attack/master/servant/event/situation/thing/command_spell` 上连入口都没有。
2. **`json_maker/fields/faces_field.gd:1-46`**：
   - 第 12 行明确只渲染 `spec.fields`（且过滤掉 `faces` 自身），第 22 行只调用 `ui._paint_fields(fold, face, spec)`，**完全跳过 `spec.lists`（即 `effects`）**。
   - 第 35-45 行点「＋ 加一面」只把本体的 `spec.fields` 浅/深复制到新面，不写 `effects`，也不初始化任何列表。
   - 对照 `scripts/system/operations/FlipCardFace.gd:18,64-103`：翻面时直接用 `BuildCard.new().exec(card._faces[index], _card_type(card), ...)` 重建整张卡并替换 `_effects`、`_play_requirements`、`_shown_notes`、`_need_extra_play`、`_cost`、`_power`、`_score`、`_magic`、`_ignore_limit` 等。**没有效果编辑能力，双面卡在纯 UI 下无法做出“翻面后换一组新效果”的核心规则！**
   - 联动隐患：`json_maker_ui.gd:640-654` 的 `_all_effects()` 会递归扫描 `data` 里每一个键值为 `"effects"` 的数组（包括 `faces[i].effects`）并送入 `_collect_issues()`（`3497-3509`），而 `_sub_entries()`（`676-694`）又不列出各面。因此一旦某张双面卡的背面效果里存在未填参数，编辑器会阻止保存，而界面上找不到任何地方可以打开并修复它。
3. **`json_maker/fields/requirements_field.gd:1-130`**：
   - `types.json:4121-4148` 仅声明了 `min_magic(value:int)` 和 `extra_with_batch(attributes:attributes, count:int)`，与 `play_rules.gd:55-61`（`min_magic`）及 `regular_play_queries.gd:6-17`（`extra_with_batch`）的规则类型一致。
   - 但 `scripts/ui/text/card_desc_text.gd:57-61` 明确读取每条 `play_requirements` 字典上的 `"shown_note"` 字段拼进卡面描述。`requirements_field.gd:89-111` 的 `_param_control` 只分支判断 `control == "attributes"` 与默认 `SpinBox`（整数），**缺少字符串输入分支与 `shown_note` 项**。
4. **`json_maker/fields/select_cards_field.gd:1-71` & `select_players_field.gd:1-46`**：
   - 全仓 71 份真实数据实测显示，当前所有 `select_cards`（8 处）与 `select_players`（4 处）均已迁移为 `candidates` 积木串写法（`select_cards` 含 1 处 `mandatory_candidates`，0 处旧 `source`）。
   - 但游戏侧 `choice_queries.gd:60-117` 依然完整保留了 `source` / `owner` / `mandatory_source` / `card_type` / `exclude_source_card` / `excluded_source` / `attributes` / `property_filters` / `max_power` 路径，若打开含这些键的外部/旧卡，`select_cards_field.gd` 会直接展示空的 `candidates` 槽，完全掩盖既有配置且无法修改。
   - 更关键的是架构级漏接：这两个控件调用 `ui.field_stack(spec, "candidates")` 把解码后的积木缓存到 `ui.field_stacks`（`json_maker_ui.gd:770-778`），但：
     - `_fill_middle_numbers`（`806-812`）未遍历 `field_stacks`；
     - `_var_groups`（`2823-2831`）未收集 `field_stacks` 内的变量，在挑牌/挑人候选积木串里点选空位下拉时，**主下拉里根本看不到同一串前面步骤产生的「结果 N」变量！**（只能手动拖拽「结果 N」胶囊，或因为不知道变量号无法在下拉中选择）；
     - `_all_nodes_of_current`（`3357-3364`）未包含 `field_stacks`，导致给候选串里积木分配 `tag_var`（`2379`）或右键「保存结果」（`3348`）时未计入候选串自己已用变量号，可能与同一串内前面已分配的变量号冲突；
     - `_collect_issues`（`3510-3521`）未对 `field_stacks` 调用 `_empty_issues`，候选积木里有必填空位留空也不会提示错误，保存直接放行！
     - 同样，`select_players_field.gd:20-22` 删除 `select_players` 时未清理 `ui.field_stacks` 中残留的 `sp` 项。

---

## 四、`json_maker_ui.gd`、`json_maker.tscn` 与 `json_style.gd` 纯 UI 可建性深审

### 4.1 文件入口、保存导出与只读 `JsonView` 矛盾

1. **「右边 JSON 可改」是假逃生舱（全局结构性矛盾）**：
   - `json_maker/json_maker.tscn:559-565` 明确将 `JsonView`（`TextEdit`）设为 `editable = false`，且 `json_maker_ui.gd` 全文仅在 `859, 866` 行写入 `json_view.text`，没有任何反向解析 `json_view.text` 回写 `data` 的逻辑。
   - 然而，`dict_field.gd:15`、`faces_field.gd:4,5,32`、`range_field.gd:4,30`、`select_location_field.gd:25` 以及 `json_maker_ui.gd:1069` 均把「右边 JSON」当作未覆盖功能的兜底编辑入口，导致所有降级路径实质上都是**不可编辑的死胡同**。
2. **`tag_list`（标签表）完全无法通过 UI 新建或编辑（P0）**：
   - `types.json:892-899` 将 `tag_list` 定义为顶层数组文件（`"shape": "array"`, `"file": "named"`, `"file_name": "tag_list.json"`）。
   - 新建时，`json_maker.gd:176-177` `blank("tag_list")` 返回 `{"items": []}`（`Dictionary`），而 `validate()`（`208-211`）检查 `if not data is Array: issues.append("这一份应该是列表")`，且 `_paint_card()`（`json_maker_ui.gd:880`）仅处理 `Dictionary` 且 `tag_list` 没有声明 `fields/lists`，结果新建后表单空白且永久被校验拦住无法保存。
   - 打开已有 `data/tag_list.json` 时，`data` 是 `Array`，`json_maker_ui.gd:880,1531` 判断 `if not data is Dictionary:` 直接显示「先在上面选一张卡 / 还没打开卡」。
3. **打开/新建无未保存修改确认**：
   - `return_to_main_menu()`（`3105-3110`）会检查 `if dirty:` 并弹二次确认；但 `open_path()`（`557-580`）和 `_new_card()`（`599-607`）在非教程练习模式下不检查 `dirty`，直接覆盖 `data` 并清空 `history`（`574,619`）。
4. **打开保存的目录识别依赖 `_kind_of_path`（`583-596`）**：仅匹配 `types.json` 已声明的 `root` 路径；另存到项目外路径后重新打开会退回当前下拉栏选中的 `kind_id`。

### 4.2 左侧积木面板分类、过滤与缺失积木入口

- **执行/取值双页签分流逻辑**（`json_maker_ui.gd:255-270,370-411,3932-3943`）：
  - 面板按 `_shape_of(node, {"palette": true}) != "stack"` 把所有积木分为「取值积木」（`reporter` / `boolean` + 3 个变量槽 `var` / `loop_item` / `option_qty`）与「执行积木」（`stack` + `if`）。
  - 注意：搜索框 `Search`（`308-323`）**只在当前激活的页签（执行 或 取值）内过滤**！如果用户在「执行积木」页签搜索一个取值积木（如搜「魔力」找 `get_data_number`），结果为空且无跨页签命中提示。
- **无法从左侧面板创建的合法 JSON 节点/槽位**：
  1. **无法创建 `method`（`self_var`+`sub_func`）积木**：面板无入口（虽游戏运行时已关闭 `sub_func`，但编解码与校验仍支持）。
  2. **无法创建 `desc` 槽（单步操作描述字典作为参数）**：拖入空位永远生成 `{"s": "block", "b": node}`（`3235`），选下拉积木也生成 `block`（`2918`）。对于 `array_length`、`foreach_func` 等真实数据里存在的 `desc` 参数，纯 UI 无法造出（虽然把操作作为前置 `block` 变量传入在多数场景规则语义等价，但一旦有操作需要「接收未执行的单步描述对象」就会受阻）。
  3. **无法从零创建 `list` 槽（含占位符/变量的数组参数）**：在数组空位里打字走 `_apply_typed`（`2954-2957`）会直接存入 `{"s": "lit", "v": parsed_array}`，不会自动转为 `{"s": "list", "items": [...]}`；且无法在 UI 里把数组元素拖入变量胶囊，导致「构建包含动态变量的数组字面量参数」纯 UI 不可直建（必须绕道 `add_to_array` / `merge_arrays`）。
  4. **`power_query` 专用积木与普通积木未做作用域隔离**：`_power_blocks()` 的 3 块积木（`json_maker.gd:1054-1077`）混在普通「执行积木 → 威力计算」分类中，拖放校验 `_accepts`（`json_maker_ui.gd:3197-3203`）完全忽略 `drop.context`（`"funcs"` / `"power_query"` / `"option"` / `"requirement"` / `"candidates"`），既允许把威力积木拖入普通 `funcs`，也允许把写操作（如 `edit_magic`）拖入 `power_query`，且 `json_maker.gd:1212-1257` 保存校验不拦截，直到进游戏才被 `EffectDescriptorCheck._scan_power_query`（`scripts/system/global/effect_descriptor_check.gd:185-210`）拒绝。

### 4.3 中间表单、子牌嵌套、`advanced` 显隐与未知键处理

1. **`advanced` 折叠盒标题与内容严重错位**（`json_maker_ui.gd:906-921`）：
   - 所有在 `types.json` 里标了 `"advanced": true` 的字段都会被收进标题写死为 **「程序用的名字」** 的折叠盒里。
   - 这导致双面卡 `faces`、自定义数值 `values`、别名 `alias_names` 全被隐藏在「程序用的名字」下面，极难发现。
2. **未知键完全隐身透传，且官方卡已存在 1 项真实漏声明字段**：
   - `_paint_fields`（`906-921`）只遍历 `spec.fields`，对 `obj` 中存在但未声明在 `types.json` 的键**既不展示也不告警**（只靠原地修改 `obj` 透传保留）。
   - 全仓 71 份 JSON 扫描实测发现：**7 名御主的 `upgrade_skill` 均带有 `"is_awakened": false`**，且游戏侧 `scripts/system/global/load_game_entities.gd:26`（`skill._is_awakened = bool(ski.get("is_awakened", type_name != "upgrade_skill"))`）及 `AwakenSkill.gd` 均实际消费该字段；但 `types.json:505` 的 `upgrade_skill`（继承自 `skill`）并未声明 `is_awakened`，因此 UI 无法显示或修改初始觉醒状态。
3. **自定义战区 `map_area.locations` 在 UI 中被硬编码屏蔽（P0）**：
   - `json_maker_ui.gd:1400-1404` 在渲染嵌套非独立页子列表（如御主 `specials.MAP_AREAS`）时写死：
     ```gdscript
     if str(inner.key) == "effects" or str(inner.item) == "location":
         continue
     ```
   - 尽管 `types.json` 已完整声明 `item map_area`（`lists: [locations: location]`）与 `item location`（`magic, benefit, player_num_limit, will_move_to`），但这一行 `continue` 使自定义战区的席位列表永远不渲染，纯 UI 无法为自定义战区添加任何席位。
4. **子牌列表仅限一层，不递归子牌再嵌套子牌**：
   - `_sub_entries()`（`676-694`）只遍历本体 `data` 的 `groups`/`lists` 和全局 `maker.custom_cards(data)`。若未来子牌再挂子牌（或双面卡 `faces` 带效果），左侧「子牌」列表不会列出。
5. **`_add_effect()` 写入误导性默认值**（`1553-1567`）：
   - 新建效果时硬编码 `effect["is_manual"] = true`、`effect["once_per_game"] = true`、`effect["source_bound"] = true`，同时这些设置藏在默认折叠的「发动方式与限制」里（`1600`），与最常见的自动触发被动效果语义冲突。
6. **子牌/效果列表无「复制」按钮，且删除子牌无二次确认**：
   - `_paint_sub_list`（`1375-1413`）和 `_effect_script`（`1596-1599`）均只有「删掉」与「＋ 加一个」，缺少整张子牌/整条效果/整个选项的复制入口。

### 4.4 动态对象构造（`build_card` / `create_card` / `build_effect` / `queue_optional_effect_for_players`）审计

| 操作 | 游戏侧期望参数 | UI 当前编辑支持 | 缺口与判定 |
|---|---|---|---|
| **`create_card`** | `card_name:String, card_type:String, owner=null` | 生成牌向导（`1739-1896`）的「卡库里现成的牌」模式可一键拼出 `create_card` + `add_to_array` + 可选 `register_object_effects` + 多张 `for_func` 包装；积木参数可下拉选卡库内部名 | **纯 UI 可建**。注：向导生成后若放进有选项的效果，固定追加到 `options.back()`（`1839`），无法指定放进第几个选项。 |
| **`build_card`** | `card_data:Dictionary, card_type:String, owner=null, image_dir="", card_back_type=""` | 1. 生成牌向导「自定义新牌」可生成并立即跳转到子牌编辑页（`1813-1823`）；<br>2. 手动拖出 `build_card` 积木时，`card_data` 空位通过 `_card_data_editor`（`2561-2585`）点击「＋ 写一张牌 / ✎ …」打开独立子牌页编辑卡面与效果；左侧「子牌」列表也收录 `maker.custom_cards(data)`（`689-693`） | **基本可建，但有 2 个边界缺口**：<br>1. 若 `card_type` 未先填字面量（或由变量/积木动态计算），`_sibling_value`（`2589-2600`）返回空串，`card_data` 按钮被 `disabled = true`（`2578`），无法新建或打开；<br>2. `_paint_card` 聚焦自定义牌时，若从该自定义牌再次返回本体，会回到根节点，多层嵌套自定义牌缺乏面包屑导航。 |
| **`build_effect`** | `effect_data:Dictionary, owner=null, context=null`（`BuildEffect.gd:9`） | `types.json:2570-2574` 未声明 `effect_data` 的特殊控件，`json_maker_ui.gd` 也无对应编辑器 | **P0 完全不可建也不可改**：打开木子总一郎 `00007_kuzuki_souichirou.json:670-718` 时，`build_effect` 的整条内嵌效果（含 `time_points`、`cost`、`options` 与 8 步 `funcs`）只显示为一个 36 字符截断按钮，点击无法编辑内部积木，纯 UI 也无法从零构造。 |
| **`queue_optional_effect_for_players`** | `players:Array, funcs:Array, shown_name="", effect_name=..., options:Array=[]`（`QueueOptionalEffectForPlayers.gd:12`） | `types.json:2361-2365` 既未声明 `"script": ["funcs"]`，也未声明 `"kinds": {"options": "options"}` | **P0 完全不可建也不可改**：打开 `contain_third_party.json:127-169` 时，`options`（第 4 参）收在「更多」折叠里且退化为 `lit` 截断 JSON；若 `funcs`（第 1 参）非空，也只会显示为死标签 `（一串积木）`（`2529-2531`），无 C 形嘴也无选项嘴。 |

### 4.5 `options`、`number_index`、`option_quantity_index`、变量与条件块交互审计

1. **效果级 `options` vs 积木级 `options`（`ask_player_option` / `ask_players_secret_option`）**：
   - 两者均复用了 `maker.item_spec("option")` 表单与 `_requirements_view`（`1959-1960` vs `2237-2240`），支持编辑 `shown_option_name`、`max_uses`、`allow_cancel`、`quantity_range`、`tags`、`select_cards`、`select_location`、`select_players` 与 `activation_requirements`。
   - **差异与缺口**：
     - `option` 项在游戏侧虽不消费选项级 `cost`（`load_helper.gd:571-605` 仅支持上述 9 键，`cost` 在效果级 `530-534`），但若选项对象内带任意扩展键同样无 UI 展示；
     - `ask_player_option` 的选项体里 `_option_mouths` 删除选项（`2225`）与 `_options_view` 删除选项（`1945-1946`）**均未清理 `field_stacks`，也未修正后续积木中引用已移位下标的 `option_quantity_index`**；
     - 在 `ask_player_option` 积木被嵌套在 `for_func` 单字典 `desc` 内时（如安哥拉曼纽 `00008_angra_mainyu.json:972-1014`），整块 `ask_player_option` 连同其所有选项因 B-01 彻底隐身。
2. **`number_index` 与 `effect_numbers` 绑定缺口**：
   - 在 `BaseNumber` 空位直接输入数字或点击下拉「效果数字」均调用 `_new_number_slot(value, eff)`（`3113-3119`），永远在 `effect_numbers` 末尾追加新项并写死 `{"can_change": true, "is_pure_number": true}`。
   - **无法做到的事**：
     - 无法在 UI 里让两个参数空位**共享同一个 `number_index`**（只能读取既有卡里已经共享的，不能新建共享引用）；
     - 无法把新建的效果数字设为 `is_float: true`（输入小数时 `_number_editor` 第 `3039` 行仅看 `num.get("is_float", false)`，新建数字 `SpinBox.step` 锁定为 `1.0`，连小数都填不进去！）；
     - 无法查看或删除 `effect_numbers` 中已不再被引用的孤儿数字条目（删掉引用积木后 `effect_numbers` 数组只增不减）。
3. **`option_quantity_index`（`qty` 槽）下标锁定为 0（P0）**：
   - 从左侧「变量」分类拖出的「选项数量」积木在 `json_maker_ui.gd:464` 固定生成 `{"s": "qty", "i": 0}`。
   - 在 `_slot_widget`（`2521-2523`）渲染时，只显示静态标签 `"选项 " + str(int(slot.i) + 1) + " 选的数量"` + 通用 `_slot_picker`，而 `_slot_groups`（`2747-2770`）与 `_open_slot_menu`（`3367-3393`）里**根本没有选择 `option_quantity_index` 或切换 `i` 的入口**！当多选效果的第 2 个或第 3 个选项设置了 `quantity_range` 时，纯 UI 无法读取 `option_quantity_index: 1` 或 `2`。
4. **变量拖放与引用**：
   - 积木末尾的「结果 N」胶囊（`_result_tag`，`2373-2421`）使用预分配 `tag_var`，仅当被 `read_vars` 读到时才写出 `var_index`（`json_codec.gd:316-323`），设计巧妙。
   - **缺口**：
     - 若从左侧变量栏拖出通用「结果」胶囊（`460` 行固定 `n: 0`）或右键空位选「改成引用结果」（`3389` 行固定 `n: 0`），用户必须再点开 `var_button` 下拉切换成其他已存在变量号；**不能手动输入未在当前 `effects_view` 扫描到的变量号**（例如在 `field_stacks` 候选积木串内部，`_var_groups` 根本扫描不到同串前序步骤的变量，导致下拉里找不到自己刚建的结果！）；
     - 拖出「展开数组 → 第 N 项」（`2393-2421`）会生成包装了 `get_card_by_index_fr_arr` 的 `block` 槽，但仅对 `maker.operation_of(fn).get("returns") == "Array"` 出现（注意这里查的是反射到的 `returns` 而非 `result_of(fn)`！对于反射返回 `Variant` 但在 `types.json` 声明了 `result: "Array[...]"` 的操作，**不会出现「展开数组」按钮**！）。
5. **条件块 `if` 与单步 `condition` 创建**：
   - `if` 块可从左侧「执行积木 → 控制流」拖出，支持嵌套 `if`（回编自动插入 `and_func`，`json_codec.gd:199-203`）；单步 `condition` 可通过右键语句积木「加一个「仅当」条件」（`3313-3316`）创建。
   - 但如 2.1 节所示，若在 `if` 内部对某步再加「仅当」，保存时该「仅当」会被静默丢弃（`json_codec.gd:221-225`）。

### 4.6 类型门禁（`param_accept` / `type_fits` / `result_of` / `no_result`）系统性误判审计

类型门禁由 `json_maker/json_maker.gd:913-998,1035-1036` 实现，在 `json_maker_ui.gd:2730-2770,2823-2874` 中驱动空位下拉菜单的主列表与「类型不符（兜底）」分流（注：拖放函数 `_accepts` `3197-3203` 并未调用 `type_fits`，因此拖放不受硬阻断，但下拉菜单会把大量合法操作与结果变量藏进折叠的「▸ 显示其他所有字段」底部，对作者造成严重误导）。

对全仓 71 份真实卡牌 JSON 与全部 `scripts/system/operations/*.gd` 交叉扫描，发现 **4 类系统性误判（累计命中 59 处官方卡牌真实连线 + 16 处元数据自相矛盾）**：

1. **`get_card_by_index_fr_arr` 被标死为 `Array[BaseCard] -> BaseCard`，导致 40+ 处真实连线误判**：
   - `types.json:1693` 声明 `get_card_by_index_fr_arr` 的 `result: "BaseCard"`，`param_accepts` 把 `cards` 声明为 `Array[BaseCard]`。
   - 实际上它是全项目通用的数组按索引取值操作（连 UI 自己的 `_array_item_slot` `json_maker_ui.gd:472-477` 都对所有数组复用它！）。
   - 全仓实测：
     - 传入端：`get_objects_by_name_fr_arr`（`Array[BaseObject]`）和 `get_player_ids_by_data_value`（`Array[player]`）传给 `get_card_by_index_fr_arr.cards` 在 **7 张官方卡** 中被 `type_fits` 判为不符；
     - 传出端：`get_card_by_index_fr_arr` 返回值传给 `manage_buff.buff`（`BaseBuff`）、`add_attack.attack`（`BaseAttack`）、`add_skill_to_skill_zone.skill`（`BaseSkill|String`）、`activate_effect.effect`（`BaseEffect`）、`set_location.setted_location` / `get_pls_in_location.location`（`BaseLocation`）、`get_player_discard.player_id`（`player`）、`calculate_number.b`（`number`）、`array_difference` / `foreach_func` / `is_in_array`（`Array`）在 **12 张官方卡** 中全部被判为不符。
2. **父类返回 → 子类形参单向拒收（缺少向下兼容）**：
   - `_is_subclass(got, want)`（`json_maker.gd:986-998`）只允许子类填入父类空位，不允许父类填入子类空位。
   - `get_eff_source_card` 声明 `result: "BaseCard"`（`types.json:1658`），但当手牌/技能牌把自身传给 `close_card.card`（`BaseHandCard`）、`card_counts_power.card`（`BaseHandCard`）、`add_skill_to_skill_zone.skill`（`BaseSkill|String`）时，均被判为不符（命中 `avenger_class`、`00001_emiya_shirou`、`00002_tohsaka_rin`、`00002_emiya`、`00006_sasaki_kojirou`、`00007_heracles`）。
3. **`param_accepts` 全局按参数名覆盖引入错误类型**：
   - `types.json:2820` 写死 `"preview_hidden": "Array[BaseCard]"`，而 `GetPlayerTotalPower.gd:18,26,44` 与 `board_power_query.gd:56` 明确消费的是**布尔数组**（每张预览牌是否暗置，应为 `Array[bool]`）。
4. **`no_result.funcs` 与 `blocks[x].result` 及 `exec` 实际返回三方矛盾（16 处）**：
   - **误判为无结果（3 处）**：`deal_player_cards`（`exec -> Dictionary`）、`defeat`（`exec -> bool`）、`remove_defeat`（`exec -> bool`）都在 `types.json:4095` 的 `no_result.funcs` 中，导致 `maker.has_result()` 返回 `false`，UI 既不在积木末尾画「结果 N」标签（`json_maker_ui.gd:2376`），也不在空位下拉中列出它们（`2867`）。
   - **标为 `result: "none"` 却未进 `no_result`（13 处）**：`apply_card_keywords`、`close_card`、`close_time_point`、`draw_card_by_card`、`draw_card_by_index`、`draw_card_from_pl_deck_to_hand`、`emit_time_point`、`move`、`register_object_effects`、`set_card_concealed`、`set_location_pl_num_limit`、`set_map_area_can_move_to`、`sync_power`、`unregister_object_effects`。由于 `_result_tag`（`2376`）只查 `has_result` 不查 `result_of == "none"`，这些无返回值操作仍会画出可拖动的「结果 N」胶囊，拖入空位后运行时只得到 `null`。

### 4.7 `json_style.gd` 与 `json_maker.tscn` 界面层核查补充

- **`json_maker/json_style.gd`（140 行）**：
  - 注释第 5 行声明支持 `c_top`，但 `_outline`（`62-97`）未实现 `c_top` 分支，C 形积木顶部退回默认 `stack`（带下凸起）。
  - `_draw`（`47-54`）在尺寸过小（宽 < 44 或高 < 18）或三角化失败时降级为纯色矩形，能避免绘制崩溃，但无描边与高亮黄框（`highlight` 仅在多边形分支第 58 行绘制）。
- **`json_maker/json_maker.tscn`（1032 行）**：
  - `JsonView`（`559-565`）设置了 `editable = false`，与 5 处界面提示「在右边 JSON 里改」直接冲突。
  - 左侧 `FileList`（`346-350`）仅列出当前 `kind_id` 目录下的已有卡；无搜索框，卡多时需滚动查找。

---

## 五、「能打开保存（靠透传）」vs「纯 UI 从零可建并修改」能力矩阵

| 规则 / 数据能力 | 打开既有卡保存（无损透传） | 纯 UI 从零新建并修改 | 关键原因与代码位置 |
|---|---|---|---|
| 普通卡面基础字段（名、图、属性、费用、威力、词条） | ✅ 正常 | ✅ 可建 | `_paint_fields`（`json_maker_ui.gd:906-1071`） |
| 常规顺序 `funcs`、嵌套取值积木、`if`、单步 `cond` | ✅ 正常 | ⚠️ 条件受限 | `if` 内再加单步 `cond` 静默丢失（`json_codec.gd:221-225`）；`_add_effect` 强写 `is_manual/once_per_game/source_bound=true`（`1564-1566`） |
| 效果级 `options` 与 `ask_player_option` / `ask_players_secret_option` | ✅ 正常 | ✅ 基本可建 | 删选项不重排 `qty.i` / 不清 `field_stacks`（`1945,2225`）；`qty` 只能用下标 0（`464,2521`） |
| `foreach_func` / `for_func` 的 `script`（数组循环体） | ✅ 正常 | ✅ 可建 | `container_params` 覆盖了 4 个循环/延迟操作 |
| `foreach_func` / `for_func` 的单步 `desc`（字典循环体） | ✅ 透传保留 | ❌ **彻底隐身不可编** | 官方卡 4 处受影响（库丘林、安哥拉曼纽），UI `2101,2114,2158` 三重跳过 |
| 非容器参数的 `desc` 槽（如 `array_length`、`foreach_func.arr`） | ✅ 透传保留 | ❌ **无法新建，内嵌积木会丢代码** | `json_codec.gd:277-278` 丢弃 `out`；UI 无法建 `desc` |
| `queue_optional_effect_for_players` 的 `funcs` / `options` | ✅ 透传保留 | ❌ **不可建也不可改** | `types.json:2361` 漏声明 `script` 与 `options`；事件卡 `contain_third_party.json:127-169` 受影响 |
| `build_card` 自定义牌（字面量 `card_type`） | ✅ 正常 | ✅ 可建 | `_card_data_editor`（`2561-2585`）；但动态 `card_type` 时按钮禁用 |
| `build_effect` 动态效果 | ✅ 透传保留 | ❌ **不可建也不可改** | 无 `effect_data` 编辑器；木子总一郎 `00007_kuzuki_souichirou.json:670-718` 受影响 |
| 双面卡 `faces`（仅换卡面数值/名称/图片） | ✅ 正常 | ⚠️ 隐藏在「程序用的名字」里 | `faces_field.gd:22` |
| 双面卡 `faces`（换面同时换 `effects`） | ✅ 透传保留 | ❌ **完全不可建也不可改** | `faces_field.gd:3-5,12,32` 跳过 `effects` 且 `JsonView` 只读 |
| `play_requirements` 规则条件 + `shown_note` 文案 | ✅ 透传保留 | ⚠️ **缺 `shown_note`** | `requirements_field.gd:89-125` 不支持文本参数，切换类型清空 `shown_note` |
| `select_cards`（`candidates` 积木串） | ✅ 正常 | ⚠️ 缺变量下拉/校验/中间数字补齐 | `field_stacks` 未接入 4 条主管道（`json_maker_ui.gd:783,806,2823,3357,3510`） |
| `select_cards`（旧声明式 `source/owner/attributes/...`） | ✅ 透传保留 | ❌ **不可见也不可改** | `select_cards_field.gd` 未实现旧字段 UI |
| `select_location`（常规战区） | ✅ 正常 | ✅ 可建 | 自定义战区（固有结界）无法选择（`select_location_field.gd:49-52`） |
| `select_players` | ✅ 正常 | ⚠️ 同 `select_cards` + `min` 可填 `-1` | `select_players_field.gd:20-22,41` |
| `quantity_range` + `option_quantity_index`（多选项读数量） | ✅ 透传保留 | ❌ **仅能读选项 1（`i=0`）** | UI 无 `qty.i` 编辑器（`json_maker_ui.gd:464,2521`） |
| `effect_numbers` 共享引用 / 浮点 / 清理孤儿 | ✅ 透传保留 | ❌ **不可共享、不可新建浮点、不可删孤儿** | `json_maker_ui.gd:3030-3060,3113-3119` |
| `upgrade_skill.is_awakened` | ✅ 透传保留 | ❌ **不可见也不可改** | `types.json:505` 漏声明，7 名御主官方卡均存在 |
| 御主自定义战区 `specials.MAP_AREAS[*].locations` | ✅ 透传保留 | ❌ **完全不可建也不可改** | `json_maker_ui.gd:1402` 硬编码跳过 `location` |
| `values` 命名数据（全卡种 + `BaseNumber` 形态） | ✅ 透传保留 | ⚠️ 仅 `skill/buff` 可编原始值 | 其余 8 种卡无入口；无 `BaseNumber` 表单（`dict_field.gd`） |
| `power_query` 威力计算 | ✅ 正常 | ⚠️ 无白名单隔离与校验 | 普通写积木可拖入，威力积木可拖出（`json_maker_ui.gd:3197`） |
| `list` 含占位符数组参数 | ✅ 透传保留 | ❌ **不可从零建、不可删元素** | `json_codec.gd:91,412` + `json_maker_ui.gd:2954,3013` |
| `tag_list.json` 标签表 | ❌ **打开为空白** | ❌ **新建即校验失败** | `json_maker.gd:176-177,208` + `json_maker_ui.gd:880,1531` |

---

## 六、修复优先级路线图建议（供后续立项拆票）

1. **第一批（立即消除 P0 隐身黑洞与静默丢数据）**：
   - 修复 `json_codec.gd` + `json_maker_ui.gd` 对容器参数单字典 `desc` 的统一归一化（解码容器参数时将单字典包裹为 `script`，或允许 `_render_op` 渲染 `desc` 嘴），并修复 `desc` 槽回编丢弃 `out` 的致命缺陷（禁止向 `desc` 内嵌需外提变量的 `block`，或将 `out` 正确传导/转换）；
   - 修复 `if` 内部子节点 `node.cond` 回编被 `forced_cond` 覆盖的问题（与 `if` 嵌套 `if` 一致，用 `and_func` 合并）；
   - 为 `queue_optional_effect_for_players` 补齐 `types.json` 的 `script: ["funcs"]` 与 `kinds.options: "options"`；
   - 为 `build_effect` 新增 `effect_data` 编辑器（复用独立子页或内嵌效果编辑器，与 `build_card` 同范式）；
   - 为 `faces_field.gd` 补齐「进入该面完整编辑页（含 `effects`）」能力，并在「子牌」列表中收录各面；
   - 取消 `json_maker_ui.gd:1402` 对 `location` 子列表的跳过，使自定义战区席位可建；
   - 为 `qty`（`option_quantity_index`）增加选项下标选择下拉，并在删除选项时维护引用一致性；
   - 修复 `tag_list` 的数组根对象编辑与 `blank()` / `validate()` 一致性；
   - 修复 `list` 槽的元素删除按钮与「在空位中新建动态数组」入口，并让 `_has_placeholder` 递归检查字典值。
2. **第二批（打通 P1 漏字段、`field_stacks` 管道与类型门禁）**：
   - 将 `field_stacks` 统一纳入 `_fill_middle_numbers`、`_var_groups`、`_all_nodes_of_current`、`_collect_issues`，并补齐 `select_players_field` 的 `_forget`；
   - 补齐 `types.json` 中 `upgrade_skill.is_awakened`、全卡种 `values`（支持 `BaseNumber`）、`requirements_field` 的 `shown_note` 文本字段、`select_location` 自定义战区自由输入；对 `select_cards` 旧声明式字段决定「补 UI 展示」或「提供一键迁移至 `candidates`」；
   - 治理类型门禁：修正 `get_card_by_index_fr_arr` 为泛型 `Array -> Variant`、修正 `preview_hidden` 为 `Array[bool]`、统一 `no_result` 与 `blocks[x].result == "none"` 唯一真相源、在合理范围内支持父类向子类空位的向下转型推荐；
   - 为 `effect_numbers` 增加共享引用选择、`is_float` 开关与孤儿清理；修正 `_add_effect` 误导默认值；增加 `power_query` 与普通 `funcs` 的拖放/校验作用域隔离；将 `faces`/`values`/`alias_names` 移出「程序用的名字」折叠盒。
3. **第三批（P2 健壮性与清理）**：
   - 给 `open_path` / `_new_card` 补上 `dirty` 确认提示；修正 `range_field` / `select_players_field` 的 `min/max` 合法性约束；清理所有虚假的“请在右边 JSON 里改”提示（或按需提供带校验的只读/受控高级视图）；明确废弃或屏蔽 `method`（`sub_func`）节点在编解码与校验中的残留。
