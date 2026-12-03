# JSON 编辑器与游戏侧加载器 / 校验链 / 导出闭环一手源码审计报告

> **调研范围**：`json_maker/types.json`、`json_maker/json_maker.gd`、`json_maker/json_maker_ui.gd`、`json_maker/json_codec.gd`、`json_maker/fields/*.gd` 与游戏侧全部加载器、校验链、目录/图片加载约定及全部 69 份正式卡牌 JSON（外加 `tag_list.json`、`selection_modes.json`）。
> **审计基线**：当前工作树一手源码（只读调研，零源码/数据修改）。

---

## 一、执行摘要与核心统计

| 维度 | 核查规模 | 核心发现统计 |
|---|---|---|
| 卡牌与子对象 Schema | 11 个 `kinds` + 7 个 `items` + 24 个游戏侧加载/实体脚本 | **① 透传盲区 10 大类**（加载器/联机读了但编辑器未声明或仅部分卡类声明）；**② required/默认值/类型不符 10 项**；**③ 编辑器声明但加载器不读/读法不同 8 项** |
| 校验口径对照 | 编辑器 `validate` / `identity_issues` / `_collect_issues` vs 大厅 `RoomDataValidator` / `MatchDataCatalog` / `RuleLoopAnalysis` / `TemplateCreationCheck` / `EffectDescriptorCheck` / `LoadHelper` | **编辑器通过但大厅/加载器拒载或崩溃 11 类（A1–A11）**；**游戏/正式卡合法但编辑器误报阻断保存 6 类（B1–B6）**（其中 B1/B2 直接阻断保存正式卡 `00007_heracles` 与 `00004_matou_sakura`） |
| 目录路径与图片导出闭环 | 7 类顶层卡 + 子牌 + 双面卡 + 自定义生成卡 | 新建保存后 **4 类存在路径/结构缺陷**（`tag_list` 死锁无法保存、`attack` 新建默认 `category=""` 算不出路径、`command_spell` 平铺模式污染联机 `MatchDataCatalog` 目录打包、`blank()` 写入 `"faces": ""` 类型污染）；图片闭环存在 **`faces` 图片完全漏复制/漏打包**、`pending_images` 同名异图冲突、`zoom_kind` 默认写死 `"card"` 等 6 项缺陷 |
| 操作目录与候选表 | 222 个 `operations/*.gd` vs `AllOperations.TABLE` (222) vs `LoadHelper._REGISTERED_SCRIPTS` (222) vs `types.json.blocks` (225) | 222 个正式操作与 `blocks` 已 100% 对齐；但 `param_names` 缺 **55 个**现存形参名且残留 **11 个**废旧名；`time_point_groups` 缺 **6 个**时点；`servant_class` 缺 `avenger` 等非七骑职阶；`log_filter` 缺 **4 类**日志；无 `keywords` 候选表 |
| 历史缺口复核（2026-10-19） | `docs/replay/设计与实施方案.md:45-47` 与 `docs/replay/历史记录.md:42`（排除 `_extra` 与逐字段存档开关） | 逐项核对 12 项历史缺口：**已补齐 1 项（`is_awakened`）、部分补齐 7 项、仍完全存在 4 项**；新发现高危问题 9 项 |

---

## 二、卡牌与子对象 Schema 逐类对照

### 2.1 `kinds` 逐类全表对照（11 类）

#### 1. `master`（御主）
- **编辑器声明**：`json_maker/types.json:4-146`
- **游戏加载器**：`scripts/system/global/load_game.gd:302-373`（`load_master_file`）、`scripts/system/global/load_game_entities.gd:190-216`（嵌套 `load_masters`）、`scripts/system/global/load_helper.gd:379-407`（`load_object_extras`）、`scripts/selection/roster_catalog.gd:50-57`、`scripts/net/content/data_catalog.gd:70,112`

| 字段/容器 | 编辑器声明（`types.json`） | 游戏侧实际读取 | 差异分类 |
|---|---|---|---|
| `master_name` / `shown_master_name` / `header_img` / `master_card_img` / `command_spell_img` | `required: true`（`:14-62`） | 直接下标硬取（`load_game.gd:309-313`），`roster_catalog.gd:53-56` 验 String | 一致 |
| `header_img_zoom_kind` / `master_card_img_zoom_kind` / `command_spell_img_zoom_kind` | 可选（`:37-68`） | `LoadHelper.resolve_zoom_kind`（`load_game.gd:319-324`、`load_helper_assets.gd:109-115`）；回退读顶层 `zoom_kind`，但 `master` 未声明顶层 `zoom_kind` | 基本一致（`blank()` 会写空串 `""`，见 §2.4） |
| `card_back_img` | 可选（`:71-76`） | `data.get("card_back_img", "")`（`load_game.gd:317`） | 一致 |
| `effects` / `tags` / `specials` | `required: true`（`:79-106`） | 直接下标硬取（`load_game.gd:326,332,367`），`roster_catalog.gd:57` 验类型 | 一致 |
| `upgrade_skill` / `other_master_things` | 可选列表（`:86-94`） | `data.get(..., [])`（`load_game.gd:333-334`） | 一致 |
| `specials.SKILLS / ATTACKS / BUFFS / MAP_AREAS / LOCATIONS / EVENTS` | 可选列表（`:108-142`） | `if specials.has(...)`（`load_game.gd:335-351`） | 一致 |
| `specials.COMMAND_SPELLS` | 声明为 `item: "text"` 的**数组**（`:124-127`） | `load_command_spell.gd:55-65` 同时支持 **String 或 Array**（单字符串或字符串数组） | **③ 读法不同**（单字符串会被编辑器 `_check_list` 报「应该是列表」，`json_maker.gd:1142-1143`） |
| `specials.NPCS / MASTERS / SERVANTS` | 未声明 | `load_game.gd:352-361` 为空语句占位，仅 `load_game_entities.gd:208` 递归调用 `load_masters`（正式数据无使用） | ① 低危遗留占位 |
| **`values`** | **未声明** | `load_game.gd:325` → `load_helper.gd:382-387` **实际读取**并写入 `master._values` | **① 透传盲区** |
| **`alias_names`** | **未声明** | `load_game.gd:325` → `load_helper.gd:388-389` **实际读取**并写入 `master._alias_names` | **① 透传盲区** |
| **`requires`** | **未声明** | `data_catalog.gd:70,112,143-173` **实际读取**联机内容依赖数组 `[{category, name|query}]` | **① 透传盲区** |

---

#### 2. `servant`（从者）
- **编辑器声明**：`json_maker/types.json:147-252`
- **游戏加载器**：`scripts/system/global/load_game.gd:376-421`、`scripts/system/global/load_command_spell.gd:28-65`、`scripts/system/global/load_helper.gd:379-407`、`scripts/selection/roster_catalog.gd:50-57`、`scripts/net/content/data_catalog.gd:70,112`

| 字段/容器 | 编辑器声明（`types.json`） | 游戏侧实际读取 | 差异分类 |
|---|---|---|---|
| `servant_name` / `shown_servant_name` / `servant_class` / `servant_card_img` | `required: true`（`:157-199`） | 直接下标硬取（`load_game.gd:383-388`）；`roster_catalog.gd:53-56` 验 String | 一致（但 `servant_class` 候选表仅列七常规职阶，缺 `avenger` 等，见 §5） |
| `header_img` | 可选（`:180-185`） | `data.get("header_img", "")`（`load_game.gd:386-387`） | 一致 |
| `header_img_zoom_kind` / `servant_card_img_zoom_kind` / `card_back_img` | 可选（`:187-212`） | `load_game.gd:391-397` | 一致 |
| `effects` / `tags` / `specials` | `required: true`（`:215-232`） | 直接下标硬取（`load_game.gd:399,405,415`），`roster_catalog.gd:57` 验类型 | 一致 |
| `specials.SKILLS / BUFFS` | 可选列表（`:234-248`） | `load_game.gd:406-411` | 一致 |
| `specials.ATTACKS` | 声明 `item: "deck_ref"`（只按引用字符串处理，`:240-243`） | `load_game.gd:408-409` → `load_game_entities.gd:37-67` **同时支持 String 引用和内联攻击牌 Dictionary** | **①/③ 盲区**：若从者 `specials.ATTACKS` 含内联攻击牌字典，编辑器不校验其字段也不复制/打包其图片（`json_maker.gd:426-428,1145-1146`） |
| **`specials.COMMAND_SPELLS`** | **未声明！**（`types.json:233-249` 仅有 `SKILLS/ATTACKS/BUFFS`） | `load_command_spell.gd:30-34,49-65` 明确对 `[master, servant]` 均读取 `_specials.COMMAND_SPELLS`（String 或 Array） | **① 透传盲区（高危）** |
| **`values`** | **未声明** | `load_game.gd:398` → `load_helper.gd:382-387` **实际读取**并写入 `servant._values` | **① 透传盲区** |
| **`alias_names`** | **未声明** | `load_game.gd:398` → `load_helper.gd:388-389` **实际读取**并写入 `servant._alias_names` | **① 透传盲区** |
| **`requires`** | **未声明** | `data_catalog.gd:70,112,143-173` **实际读取** | **① 透传盲区** |

---

#### 3. `attack`（攻击牌：独立文件 & 内嵌御主/自定义卡）
- **编辑器声明**：`json_maker/types.json:253-383`
- **游戏加载器**：独立 `scripts/system/global/load_attack.gd:51-79`、内嵌 `scripts/system/global/load_game_entities.gd:33-67`、`load_helper.gd:379-407`、`data_catalog.gd:74-78,114-115`

| 字段/容器 | 编辑器声明（`types.json`） | 游戏侧实际读取 | 差异分类 |
|---|---|---|---|
| `attack_name` / `cost` / `power` / `attack_card_img` | `required: true`（`:262-311`） | 两套加载器均直接下标硬取（`load_attack.gd:58-62`、`load_game_entities.gd:44-48`） | 一致 |
| **`attributes`** | **未标 `required: true`！**（`:287-290`） | **两套加载器均直接下标硬取 `data["attributes"]` / `att["attributes"]`**（`load_attack.gd:60`、`load_game_entities.gd:46`），且 `load_attack.gd:93,98` 查找时也硬取 `data["attributes"]`；缺键直接运行期崩溃！ | **② required 不符（高危）**：新建内嵌子牌用 `blank_required("attack")`（`json_maker_ui.gd:1417`）根本不生成 `attributes` 键，保存后进游戏即崩 |
| **`effects`** | **未标 `required: true`！**（`:377-381`） | 独立加载 `load_attack.gd:69` 用 `data.get("effects", [])`（可选）；但**内嵌加载 `load_game_entities.gd:52` 直接硬取 `att["effects"]`**（缺键崩溃！且 `BuildCard.gd:39` 走内嵌入口） | **② required 不符（高危）**：`blank_required("attack")` 不写 `effects`，内嵌攻击牌和 `build_card` 造攻击牌若没加效果即崩 |
| `category` | 可选 `choice`（`basic/class/non_basic`，`:276-285`） | `load_attack.gd:68` 与 `load_game_entities.gd:51` 默认 `non_basic`；但编辑器路径模板 `folder_name: "{category}/{identity}"`（`:255`）又没有 `pattern_defaults`，导致新建独立攻击牌若不填 `category` 则 `suggest_path` 返回空串无法保存 | **② 语义矛盾**（见 §4） |
| `shown_attack_name` / `zoom_kind` / `card_back_img` / `play_requirements` / `shown_notes` / `need_extra_play` / `initial_zone` / `initial_count` / `keywords` / `alias_names` / `faces` | 均声明为可选（`:271-375`） | 均由 `load_attack.gd:66-76` / `load_game_entities.gd:50-64` / `load_helper.gd:388-407` 读取 | 一致（注：`initial_zone` 实际仅在 `master_manager.gd:116-127` 接受白名单 `out_of_game.attacks / out_of_game.skills / out_of_game.others`，但编辑器仅给普通 `text` 框且无候选） |
| **`values`** | **未声明！**（仅 `skill` 和 `buff` 声明了 `values`） | `load_attack.gd:76` / `load_game_entities.gd:64` → `load_helper.gd:382-387` **实际读取**并写入 `attack._values` | **① 透传盲区** |
| **`requires`** | **未声明** | `data_catalog.gd:70,112` 对独立攻击牌**实际读取** | **① 透传盲区** |

---

#### 4. `skill`（技能牌）与 `upgrade_skill`（升华技）
- **编辑器声明**：`json_maker/types.json:384-516`（`upgrade_skill` 通过 `extends: "skill"` 继承全部字段并追加 `is_awakened`，`json_maker.gd:36-50`）
- **游戏加载器**：`scripts/system/global/load_game_entities.gd:4-30`（`load_skills`）、`load_helper.gd:379-407`、`master_manager.gd:122-127`

| 字段/容器 | 编辑器声明（`types.json`） | 游戏侧实际读取 | 差异分类 |
|---|---|---|---|
| `skill_name` / `skill_card_img` / `attributes` / `cost` / `power` / `ignore_limit` / `effects` | `required: true`（`:390-502`） | 全部直接下标硬取（`load_game_entities.gd:9-17`） | 一致 |
| `shown_skill_name` / `zoom_kind` / `card_back_img` / `play_requirements` / `shown_notes` / `need_extra_play` / `keywords` / `alias_names` / `faces` / `values` | 均声明为可选（`:399-494`） | 全部由 `load_game_entities.gd:16,24-27` 与 `load_helper.gd:382-407` 读取 | 一致 |
| **`initial_zone` / `initial_count`** | **未声明！**（仅在 `attack` 中声明） | `load_game_entities.gd:27` → `load_helper.gd:396-399` 读取，且 **`master_manager.gd:122-127` 明确遍历 `["ATTACKS", "SKILLS"]` 读取 `template._initial_zone` 与 `template._initial_count`** 派发开局技能卡！ | **① 透传盲区（高危）** |
| **`is_awakened`** | 仅在 `upgrade_skill` 声明（`:508-515`），普通 `skill` 未声明 | `load_game_entities.gd:26` 对**所有技能**都读取 `bool(ski.get("is_awakened", type_name != "upgrade_skill"))` | ① 轻度盲区（普通技能默认 `true`，升华技默认 `false`） |

---

#### 5. `event`（事件牌：独立文件 & 御主内嵌 `specials.EVENTS`）
- **编辑器声明**：`json_maker/types.json:517-591`（含 `also_nested: true`）
- **游戏加载器**：独立 `scripts/system/global/load_event.gd:45-69`（`build_event`）、内嵌 `scripts/system/global/load_game_entities.gd:169-187`（`load_events`）

| 字段/容器 | 编辑器声明（`types.json`） | 游戏侧实际读取 | 差异分类 |
|---|---|---|---|
| `card_name` / `score` / `card_img` | `required: true`（`:529-555`） | 两套加载器均直接下标硬取（`load_event.gd:51-53`、`load_game_entities.gd:174-176`） | 一致 |
| **`effects`** | **未标 `required: true`**（`:585-589`） | 独立 `load_event.gd:59` 用 `data.get("effects", [])`（可选）；但**内嵌 `load_game_entities.gd:178` 直接硬取 `even["effects"]`**（缺键崩溃！） | **② required 不符（高危）**：御主 `specials.EVENTS` 新建用 `blank_required("event")` 不含 `effects`，加载即崩 |
| `shown_name` / `zoom_kind` / `card_back_img` / `alias_names` / `faces` | 均声明为可选（`:538-582`） | **独立 `load_event.gd:57-66` 全部读取**；但**内嵌 `load_game_entities.gd:169-187` 一律未读**（未赋 `_shown_name`、未调 `resolve_zoom_kind`、未调 `resolve_card_back`、未调 `load_object_extras`！） | **③ 加载器分叉/内嵌不读（高危）**：编辑器把内嵌事件当成和独立事件同一 Schema，但内嵌填了这些字段全被静默丢弃 |
| **`values` / `keywords` / `initial_zone` / `initial_count`** | **未声明** | 独立 `load_event.gd:66` → `load_helper.gd:382-399` 均读取（`BaseEvent` 继承 `BaseCard`） | **① 透传盲区** |
| **`requires`** | **未声明** | `data_catalog.gd:70,112` 对独立事件牌读取 | **① 透传盲区** |

---

#### 6. `situation`（局势牌）
- **编辑器声明**：`json_maker/types.json:592-677`
- **游戏加载器**：`scripts/system/global/load_situation.gd:35-80`、`load_helper.gd:379-407`、`data_catalog.gd:70,112`

| 字段/容器 | 编辑器声明（`types.json`） | 游戏侧实际读取 | 差异分类 |
|---|---|---|---|
| `card_name` / `magic` / `card_img` | `required: true`（`:603-641`） | 直接下标硬取（`load_situation.gd:61-63`） | 一致 |
| `shown_name` / `is_climax` / `climax_round` / `zoom_kind` / `card_back_img` / `alias_names` / `faces` / `effects` | 均声明为可选（`:612-676`） | 全部由 `load_situation.gd:48-51,67-77` 与 `load_helper.gd:388-391` 读取（`is_climax` 同时控制进入 `climax_situations[int(climax_round)]` 与默认卡背 `climax_situation`） | 一致 |
| **`values` / `keywords` / `initial_zone` / `initial_count`** | **未声明** | `load_situation.gd:77` → `load_helper.gd:382-399` 实际读取（`BaseSituation` 继承 `BaseCard`） | **① 透传盲区** |
| **`requires`** | **未声明** | `data_catalog.gd:70,112` 实际读取 | **① 透传盲区** |

---

#### 7. `command_spell`（令咒）
- **编辑器声明**：`json_maker/types.json:678-740`
- **游戏加载器**：`scripts/system/global/load_command_spell.gd:97-123`、`load_helper.gd:379-407`、`data_catalog.gd:70,112`

| 字段/容器 | 编辑器声明（`types.json`） | 游戏侧实际读取 | 差异分类 |
|---|---|---|---|
| `card_name` | `required: true`（`:685-692`） | 直接下标硬取（`load_command_spell.gd:103`） | 一致 |
| `shown_name` / `card_img` / `zoom_kind` / `card_back_img` / `alias_names` / `faces` / `effects` | 可选（`:693-738`） | `load_command_spell.gd:104-120` 全部读取（`card_img` 额外支持 `res://` 开头路径，`:110`，但编辑器 `place_images` 见非 bare 路径时会复制到 `command_spells/` 并改写成裸文件名，`json_maker.gd:365-377`） | **③ 图片路径语义差异** |
| **`values` / `keywords` / `initial_zone` / `initial_count`** | **未声明** | `load_command_spell.gd:120` → `load_helper.gd:382-399` 实际读取（`BaseCard`） | **① 透传盲区** |
| **`requires`** | **未声明** | `data_catalog.gd:70,112` 实际读取 | **① 透传盲区** |

---

#### 8. `buff`（状态）
- **编辑器声明**：`json_maker/types.json:741-815`
- **游戏加载器**：`scripts/system/global/load_game_entities.gd:70-94`、`load_helper.gd:379-389`

| 字段/容器 | 编辑器声明（`types.json`） | 游戏侧实际读取 | 差异分类 |
|---|---|---|---|
| `buff_name` / `is_active` / `buff_level` / `effects` | `required: true`（`:747-813`） | 全部直接下标硬取（`load_game_entities.gd:73,77,78,83`） | 一致 |
| `shown_buff_name` / `buff_img` / `zoom_kind` / `related_effect_names` / `alias_names` / `values` | 均声明为可选（`:755-805`） | 全部由 `load_game_entities.gd:75-92` 与 `load_helper.gd:382-389` 读取 | 一致 |

---

#### 9. `thing`（御主附带物 `other_master_things`）
- **编辑器声明**：`json_maker/types.json:816-891`
- **游戏加载器**：`scripts/system/global/load_game_entities.gd:97-129`、`load_helper_assets.gd:126-149`、`load_helper.gd:379-407`

| 字段/容器 | 编辑器声明（`types.json`） | 游戏侧实际读取 | 差异分类 |
|---|---|---|---|
| `thing_name` / `card_img` | `required: true`（`:822-842`） | 直接下标硬取（`load_game_entities.gd:110,114`） | 一致 |
| `shown_thing_name` / `zoom_kind` / `card_back_img` / `relate_buff` / `count` / `alias_names` / `faces` / `effects` | 可选（`:830-890`） | 全部由 `load_game_entities.gd:113-125` 与 `load_helper_assets.gd:126-149` 读取（`count` 默认 1，负整数/非整数报错返回 0，`:126-133`，但编辑器不校验 `count >= 0`） | 一致（缺非负校验） |
| **`values` / `keywords` / `initial_zone` / `initial_count`** | **未声明** | `load_game_entities.gd:125` → `load_helper.gd:382-399` 实际读取（`BaseCard`） | **① 透传盲区** |

---

#### 10. `tag_list`（标签表）
- **编辑器声明**：`json_maker/types.json:892-900`（`root: "data"`, `file: "named"`, `file_name: "tag_list.json"`, `shape: "array"`, `item: "tag"`）
- **游戏加载器**：`scripts/system/global/load_game.gd:85-98`（`write_tag_list`）、`scripts/match/save_content.gd:6-8`（`GENERATED_FILES = ["tag_list.json"]`）

| 维度 | 编辑器行为 | 游戏侧实际行为 | 差异分类 |
|---|---|---|---|
| 读写方向 | 当作可编辑/可新建/可保存的顶层数据文件列出在文件种类中（`json_maker.gd:59-82`） | **游戏从不读取 `data/tag_list.json`！** `LoadGame.write_tag_list()`（`load_game.gd:85-98`）每次启动强制覆盖写入它作为缓存清单；`save_content.gd:8` 显式将其排除在游戏数据外 | **③ 根本定位冲突**（在编辑器里改了也会被游戏启动时覆写） |
| 新建与打开 | `blank("tag_list")` 返回 `{"items": []}`（Dictionary，`json_maker.gd:176-177`），`validate()` 要求 `data is Array` 必报「这一份应该是列表」（`:208-211`）；UI `_paint_card` 遇 `Array` 直接返回空白（`json_maker_ui.gd:880-882`） | — | **② 编辑器内部自相矛盾（死锁）** |

---

### 2.2 `items` 逐类全表对照（7 类）

#### 1. `tag`（`types.json:902-924`）
- **加载器**：`load_game.gd:100-200,367-371,415-419`
- **字段**：`tag`、`type`、`name_list` 均为 `required: true`，加载器全部硬取 `t["tag"]` / `t["type"]` / `t["name_list"]`（`load_game.gd:104-110`）。
- **差异**：`type` 在加载器里实际是 **9 个固定枚举值**（`attack_tag` / `buff_tag` / `effect_tag` / `event_tag` / `master_tag` / `situation_tag` / `skill_tag` / `servant_tag` / `others_tag`，`load_game.gd:104-192`），但编辑器把 `type` 声明为普通 `control: "text"`（`types.json:912-915`），既无下拉枚举也不校验合法值，填错静默失效（**② 校验缺失**）。

#### 2. `map_area`（`types.json:925-966`）
- **加载器**：`load_game_entities.gd:132-153`（`load_map_areas`）、`base_map_area.gd:28-77`
- **字段**：`area_name` / `score` / `move_cost` / `linked_map_area_name` / `locations` 均为 `required: true`（加载器全部硬取，`:136-143`）；`can_deploy` 为可选 bool（`:140`）。
- **一致性**：与 `load_map_areas` 一致。注：`load_map_areas` 未读 `score_need_win` / `can_move_to` / `magic_source`（走 `BaseMapArea` 构造默认值，`base_map_area.gd:37,51,68`），也未调 `load_object_extras`。

#### 3. `location`（`types.json:967-995`）
- **加载器**：`load_game_entities.gd:156-166`（`load_locations`）、`base_location.gd:39-73`
- **字段**：`magic` / `benefit` / `player_num_limit` / `will_move_to` 均为 `required: true`（加载器全部硬取，`:159-162`）。
- **一致性**：与 `load_locations` 完全一致（`BaseLocation._init` 第 5 参 `can_deploy:bool = true` 未被 `load_locations` 读取）。

#### 4. `effect`（`types.json:996-1144`）
- **加载器**：`load_helper.gd:474-560`（`load_effects`）、`effect_manager/payment.gd:35-68`、`board_power_query.gd:1-198`
- **字段对照**：
  - `effect_name` / `time_points` / `priority` / `is_pure_passive` / `is_residue` / `effect_numbers`：编辑器全标 `required: true`，加载器全部硬取（`load_helper.gd:497-506`）。一致。
  - `shown_effect_name` / `need_activate` / `allow_while_concealed` / `is_manual` / `source_bound` / `require_all_time_points` / `once_per_game` / `expire_time_points` / `cost` / `max_choices` / `max_total_uses` / `reset_counts_each_round` / `consumes_source_resource` / `options` / `power_query`：均声明为可选且与 `load_helper.gd:515-555` 一一对应。
  - **关键差异（② required / 条件语义不符）**：
    1. `load_helper.gd:547-555` 判断分支是 `if eff.has("options"): ... else: for f in load_funcs(eff["funcs"], effect):` —— **只要存在 `"options"` 键（哪怕是空数组 `[]`），加载器就走选项分支且不读 `funcs`；只要不含 `"options"` 键，加载器就直接硬取 `eff["funcs"]`（缺键崩溃！）**。而编辑器 `json_maker.gd:1213-1221` 的 `_check_effect_shape` 把条件写成了 `has_options = data.has("options") and not data.options.is_empty()`，并且把 `unless: "options"` 判断写反成 `if str(block.get("unless", "")) == "" and key == "funcs" and not has_options:` —— 因为 `effect` 的 `funcs` 块**恰好有 `unless: "options"`**（`types.json:1137`），导致**无 `options` 且缺失 `funcs` 时编辑器完全不报错，反而直接 `return` 跳过 `power_query` 和 `_check_number_refs` 检查**！
    2. `load_helper.gd:549-552` 只在 `eff.has("options")` 时才读取 `max_choices` / `max_total_uses` / `reset_counts_each_round` / `consumes_source_resource`，无 `options` 时填了这 4 个字段全部被静默忽略（编辑器未隐藏或提示）。
    3. `effect.cost` 为资源字典 `{"type": ..., "amount": ...}` 时，`payment.gd:56-68,158-161` 仅处理 `type == "command_spell"`（其它 `type` 均当作免费通过），编辑器 `_check_value`（`json_maker.gd:1204-1209`）只检查 `value.has("type")`，不检查 `type` 值也不检查 `amount`。

#### 5. `option`（`types.json:1145-1210`）
- **加载器与运行时消费**：`load_helper.gd:566-606`（`load_effect_options`）、`choice_queries.gd:11-263`、`option_rules.gd:43-184`、`area_action_rules.gd:182-216`
- **字段对照**：`shown_option_name` / `max_uses` / `allow_cancel` / `quantity_range` / `tags` / `select_cards` / `select_location` / `select_players` / `activation_requirements` / `funcs` 顶层键全部一致。
- **关键差异（① 透传盲区 + ③ 控件破坏旧数据风险）**：
  - **`select_cards` 子字段盲区**：`choice_queries.gd:48-117` 实际支持两套写法：
    - 动态积木写法：`candidates`、`mandatory_candidates`、`min`、`max`（`select_cards_field.gd:3-64` 只支持这 4 个键）；
    - 静态声明写法：`source`、`owner`（`"target_player"` / `"event_player"`）、`mandatory_source`、`card_type`（`"hand_card"` / `"servant_skill"`）、`exclude_source_card`、`excluded_source`、`attributes`、`property_filters`、`max_power`（`choice_queries.gd:60-117`）。
    - **隐藏风险**：`select_cards_field.gd:47` 对所有 `select_cards` 字典无条件调用 `ui.field_stack(spec, "candidates")`；若对旧静态写法卡拖入并再删除积木，只要 `spec` 出现 `"candidates": []`，`choice_queries.gd:58`（`if spec.has("candidates"): return _evaluate_candidate_cards(...)`）会**直接短路整个 `source` 静态分支并返回空候选**。
  - **`select_location` 子字段**：`choice_queries.gd:257-263` 与 `area_action_rules.gd:64,193-216` 读取 `allowed_origin_areas`、`forbidden_target_areas`、`target_slot`（`""` / `"unlimited"` / `"move_target"`），与 `select_location_field.gd:5-6` 一致。
  - **`select_players` 子字段**：`choice_queries.gd:200-223` 与 `choice_submissions.gd:25-44` 读取 `candidates`、`min`、`max`，与 `select_players_field.gd:3-46` 一致（但 `select_players_field.gd:20-22` 删除 `select_players` 时忘记像 `select_cards_field.gd:25` 那样调用 `_forget` 清理 `ui.field_stacks`；且 `select_players_field.gd:41` 允许将 `min` 设为 `-1`）。

#### 6. `requirement`（`types.json:1211-1226`）
- **加载器**：`load_helper.gd:597-604`、`option_rules.gd:122-159`
- **字段**：`message`（可选 String）、`funcs`（操作列表）。与加载器一致。
- **注**：`types.json:1211` 的 `items.requirement` 是**选项发动前置条件**（`option.activation_requirements`）；而卡牌打出条件（`play_requirements`）定义在顶层 `types.json:4121-4149` 的 `requirement_types`（`min_magic` 由 `play_rules.gd:57-59` 读取，`extra_with_batch` 由 `regular_play_queries.gd:5-17` 读取，两类均与源码一致）。

#### 7. `number`（`types.json:1227-1254`）
- **加载器**：`load_helper.gd:367-372`（`load_number`）
- **字段**：`number` / `can_change` / `is_pure_number` 均为 `required: true`（加载器全部硬取），`is_float` 可选（默认 `false`）。完全一致。

---

### 2.3 特殊专题字段汇总核查

| 专题字段 | 游戏侧真实支持范围 | 编辑器 `types.json` 声明范围 | 缺口结论 |
|---|---|---|---|
| `values` | **所有 9 类对象**（`load_helper.gd:382-387`，除内嵌 `event` 漏调） | 仅 `skill`/`upgrade_skill`/`buff`（3 类） | **缺 7 个 kind**：`master`、`servant`、`attack`、`event`、`situation`、`command_spell`、`thing` |
| `alias_names` | **所有 9 类对象**（`load_helper.gd:388-389`，除内嵌 `event` 漏调） | `attack`/`skill`/`upgrade_skill`/`event`/`situation`/`command_spell`/`buff`/`thing` | **缺 2 类**：`master`、`servant` |
| `keywords` | **所有 `BaseCard`**（`load_helper.gd:393-395`，含 7 类卡） | 仅 `attack`/`skill`/`upgrade_skill` | **缺 4 类**：`event`、`situation`、`command_spell`、`thing`（且缺 `keywords` 候选列表） |
| `initial_zone` / `initial_count` | **所有 `BaseCard`**（`load_helper.gd:396-399`）；开局派发读取御主 `specials.ATTACKS` 与 `specials.SKILLS`（`master_manager.gd:122-127`） | 仅 `attack`（1 类） | **缺 `skill`/`upgrade_skill`（高危，直接影响开局派发）** 及 `event`/`situation`/`command_spell`/`thing`；且无白名单下拉 |
| `is_awakened` | `load_game_entities.gd:26` 对所有 `load_skills` 均读 | 仅 `upgrade_skill` | 基本合理（普通 `skill` 缺省 `true`），但普通 `skill` 存在轻度盲区 |
| `COMMAND_SPELLS`（从者专属令咒） | `load_command_spell.gd:30-34,49-65` 对 `master` 和 `servant` 均读，接受 String 或 Array | 仅 `master.specials.COMMAND_SPELLS`（且只接受 Array） | **`servant.specials` 完全缺失 `COMMAND_SPELLS`** |
| `faces`（双面卡） | `load_helper.gd:390-391` 对所有 `BaseCard` 均读；`FlipCardFace.gd:9-103` 按同卡类 `BuildCard` 重建卡面与效果 | 7 类 `BaseCard` 均声明了 `faces` | 1) `blank()` 对新建顶层卡把 `faces` 写成 `""`（String）；2) `faces_field.gd:5,32` 不复制也不编辑 `effects` 且诱导去只读 `JsonView` 修改；3) `images_of`/`place_images`/`card_files` **完全不扫描 `faces` 内图片**；4) `validate()` **完全不校验 `faces` 内字段与效果** |
| `card_back_img` | 所有 8 类卡/角色（除 `buff`）均调 `LoadHelper.resolve_card_back`（除内嵌 `event` 漏调） | 除 `buff` 外 8 类均声明 | 内嵌 `event` 加载器漏读（`load_game_entities.gd:169-187`） |
| `zoom_kind` | `load_helper_assets.gd:109-115` 支持 `<img_field>_zoom_kind` 并回退 `zoom_kind`，允许 `card/avatar/token` | `master`/`servant` 声明分字段 `*_zoom_kind`；单图卡声明 `zoom_kind` | 1) `blank()` 写入 `""` 与控件注释“未设=删键”矛盾；2) UI 选图一律默认设 `"card"`（`json_maker_ui.gd:3916`），导致头像/状态图标误成 `"card"`；3) `validate()` 不校验 `zoom_kind` 取值合法性 |
| `category` | `load_attack.gd:68` / `load_game_entities.gd:51` 读 `basic/class/non_basic`（默认 `non_basic`） | `attack` 可选 `choice` | 独立新建攻击牌未填 `category` 时 `suggest_path` 失败 |
| `is_climax` / `climax_round` | `load_situation.gd:48-51,75` | `situation` 可选字段 | 一致（但编辑器不校验 `is_climax: true` 时 `climax_round` 应为正整数，也不校验与其他高潮局势回合冲突） |
| `requires` | `data_catalog.gd:70,112,143-173` 对 6 类顶层卡均读取 | **全部 6 类顶层卡均未声明** | **全量透传盲区** |
| `specials`（对象内部） | 御主读 `SKILLS/ATTACKS/BUFFS/MAP_AREAS/LOCATIONS/EVENTS/COMMAND_SPELLS`（另占位 `NPCS/MASTERS/SERVANTS`）；从者读 `SKILLS/ATTACKS/BUFFS` + `COMMAND_SPELLS`（在 `load_command_spell.gd`） | 从者缺 `COMMAND_SPELLS`；从者 `ATTACKS` 只认 `deck_ref` 不认内联攻击字典 | 见上文 `servant` 小节 |

---

### 2.4 三类 Schema 问题总归类表

1. **① 加载器/系统读了但编辑器没声明（透传盲区）**：
   - `servant.specials.COMMAND_SPELLS`（`load_command_spell.gd:30,55`）
   - `master` / `servant` / `attack` / `event` / `situation` / `command_spell` / `thing` 的 `values`（`load_helper.gd:382-387`）
   - `master` / `servant` 的 `alias_names`（`load_helper.gd:388-389`）
   - `skill` / `upgrade_skill` / `event` / `situation` / `command_spell` / `thing` 的 `initial_zone` 与 `initial_count`（`load_helper.gd:396-399`，其中 `skill` 直接被 `master_manager.gd:122-127` 使用）
   - `event` / `situation` / `command_spell` / `thing` 的 `keywords`（`load_helper.gd:394-395`）
   - 全部 6 类顶层卡（`master` / `servant` / `attack` / `event` / `situation` / `command_spell`）的 `requires`（`data_catalog.gd:70,112,143-173`）
   - `servant.specials.ATTACKS` 中的内联攻击牌 Dictionary 形态（`load_game_entities.gd:37-67`）
   - `option.select_cards` 的静态字段 `source` / `owner` / `mandatory_source` / `card_type` / `exclude_source_card` / `excluded_source` / `attributes` / `property_filters` / `max_power`（`choice_queries.gd:60-117`）
   - 普通 `skill` 的 `is_awakened`（`load_game_entities.gd:26`）
   - `master.specials.MASTERS`（`load_game_entities.gd:208`，低频占位）

2. **② 编辑器标了 required/可选或默认值/类型与加载器不符**：
   - `attack.attributes` 未标 `required: true`，但 `load_attack.gd:60,93,98` 和 `load_game_entities.gd:46` 均硬取下标（缺键崩溃）
   - `attack.effects` 未标 `required: true`，但内嵌 `load_game_entities.gd:52`（含 `BuildCard`）硬取下标（缺键崩溃）
   - `event.effects` 未标 `required: true`，但内嵌 `load_game_entities.gd:178` 硬取下标（缺键崩溃）
   - `effect.funcs` 在无 `options` 时被 `load_helper.gd:554` 硬取，但编辑器 `_check_effect_shape`（`json_maker.gd:1218-1221`）漏判缺失 `funcs`
   - `effect.options` 为空数组 `[]` 时，加载器走选项分支忽略 `funcs`（`load_helper.gd:547`），编辑器却当作无选项（`json_maker.gd:1213`）
   - `blank()`（`json_maker.gd:174-180,1080-1111`）把 `faces` 默认写成 `""`（应为 Array 或省略）、把 `zoom_kind` / `*_zoom_kind` 写成 `""`、把 `tag_list` 写成 `{"items": []}`（而 `validate` 要 Array）
   - `tag.type` 实际是 9 选 1 枚举（`load_game.gd:104-192`），编辑器当自由文本且不校验
   - `attack.category` 声明为可选，但 `folder_name: "{category}/{identity}"` 又没有 `pattern_defaults` 导致未填时无法推导保存路径
   - `thing.count` 要求非负整数（`load_helper_assets.gd:130-133`），编辑器不校验非负
   - `option.select_players.min` 控件允许 `-1`（`select_players_field.gd:41`）

3. **③ 编辑器声明了但加载器不读或读法不同**：
   - `tag_list`：游戏从不读取 `data/tag_list.json`，反而在每次启动时覆盖写入它（`load_game.gd:85-98`）
   - 内嵌 `event`（`master.specials.EVENTS`）：编辑器复用 `event` 全量字段，但 `load_game_entities.gd:169-187` **完全不读** `shown_name`、`zoom_kind`、`card_back_img`、`alias_names`、`faces`、`values`、`keywords`、`initial_zone`、`initial_count`
   - `master.specials.COMMAND_SPELLS`：加载器支持 String 或 Array（`load_command_spell.gd:55-65`），编辑器仅认 Array
   - `command_spell.card_img`：加载器支持 `res://` 绝对资源路径（`load_command_spell.gd:108-112`），编辑器 `place_images` 会强行复制并改成裸文件名
   - `effect.max_choices / max_total_uses / reset_counts_each_round / consumes_source_resource`：无 `options` 时加载器不读（`load_helper.gd:547-552`），编辑器始终展示
   - `effect.cost` 含任意 `{"type": ...}` 时编辑器放行，游戏只认 `type == "command_spell"`（`payment.gd:58,159`）
   - `self_var + sub_func` 块：编辑器当作合法“对象方法”放行（`json_maker.gd:1253-1255`、`json_codec.gd:55-58`），但加载器与校验器全线禁止（`effect_descriptor_check.gd:164-165,241-242`、`load_helper.gd:641-643`）
   - 控件提示「请在右边 JSON 里改」（`faces_field.gd:32`、`dict_field.gd:15`、`range_field.gd:30`、`select_location_field.gd:25`），但 `JsonView` 在 `json_maker.tscn:565` 是 `editable = false` 且 `json_maker_ui.gd` 无写回逻辑

---

## 三、校验口径对照（编辑器 vs 大厅/系统校验链/加载器）

### 3.1 双方校验链全景
- **编辑器侧**：
  1. `JsonMaker.validate(data, kind_id)`（`json_maker/json_maker.gd:205-218,1114-1290`）：检查必填键、`number`/`image`/`choice`/`time_points`/`cost` 值形状、内部名正则、同列表 `effect_name`/`buff_name` 唯一性、效果 `funcs`/`power_query` 块操作名存在性与必填参数个数、`number_index` 上界。
  2. `JsonMaker.identity_issues(data, path)`（`json_maker/json_maker.gd:88-163`）：扫描 `res://data` 全部 JSON 建全库身份名索引，检查卡内及跨文件重名。
  3. `JsonMakerUI._collect_issues()`（`json_maker/json_maker_ui.gd:3487-3551`）：合并上述两项，另查当前聚焦效果“有 `funcs` 但无 `time_points`”以及积木必填空位未填（`_empty_issues`）。
- **游戏/大厅侧（多层递进）**：
  1. **目录与路径层**：`MatchDataCatalog.scan / accept / verify_content / dependencies`（`scripts/net/content/data_catalog.gd:12-198`）与 `RoomDataAssembler.validate / _portable_path`（`scripts/net/content/room_data_assembler.gd:160-198`）。
  2. **静态安全校验层（阻断整份数据）**：`RoomDataValidator.validate / check_value`（`scripts/net/validation/room_data_validator.gd:27-126`）—— 验 JSON 语法、嵌套深度 `<= 128`、文件大小 `<= 64MB`、哈希、操作白名单（普通域只认 `AllOperations.TABLE`，`power_query` 域只认 `BoardPowerQuery.supports_descriptor`）。
  3. **静态循环分析层**：`RuleLoopAnalysis.inspect`（`scripts/net/validation/rule_loop_analysis.gd:11-186`）—— 查深度/访问预算（超预算进 `report.errors` 阻断）、死循环风险、`constant_while` / `large_while` 告警。
  4. **真实加载层（非阻断单卡拒载进 `card_problems`；角色全空或目录错误进 `report.errors`）**：`LoadGame.reload_game` → 各 `load_*.gd` → `LoadHelper.load_effects` → `EffectDescriptorCheck.runtime_supported / describe_effects_problem`（`scripts/system/global/effect_descriptor_check.gd:11-281`），加上 `RosterCatalog._valid`（`scripts/selection/roster_catalog.gd:50-57`）。
  5. **模板初始表重建预检层（阻断）**：`TemplateCreationCheck.inspect`（`scripts/net/validation/template_creation_check.gd:10-34`）—— 对全部加载后的模板捕获 `fate-initial` 初始表并做私有创建检查。

### 3.2 差异矩阵 A：编辑器通过，但大厅校验 / 加载器拒绝或崩溃（漏检）

| # | 差异场景 | 编辑器行为（放行原因） | 大厅 / 加载器行为（拒绝/崩溃原因） | 严重度 |
|---|---|---|---|---|
| **A1** | **`power_contribution` / `attack_power_contribution` / `card_power_contribution` 放进普通 `funcs`（或 `options` / `activation_requirements`）** | `json_maker.gd:1048-1050,1435-1438` 把这 3 个威力块混进 `operations`，`_check_block` 不区分所在区域直接通过 | `room_data_validator.gd:109`（`query_scope == false` 查 `AllOperations.TABLE`）**整份拒绝**；`effect_descriptor_check.gd:174-175,209-210` 拒载该卡并报「威力类操作只能写在 power_query 里」 | **极高** |
| **A2** | **普通修改类操作放进 `power_query`** | `_check_block`（`json_maker.gd:1236`）只查 `operation_of`，不区分 `power_query` 只读白名单，全部放行 | `room_data_validator.gd:109`（`query_scope == true` 查 `BoardPowerQuery.supports_descriptor`）**整份拒绝**；`effect_descriptor_check.gd:197-198,273-274` 拒载该卡 | **极高** |
| **A3** | **`self_var` + `sub_func` 对象方法块** | `json_maker.gd:1253-1255` 把 `block.has("self_var")` 且 `sub_func != ""` 视为合法通过 | `load_helper.gd:641-643,684-686` 与 `effect_descriptor_check.gd:164-165,241-242` **直接拒载该卡**（报「不支持 sub_func」） | **高** |
| **A4** | **未登记到 `AllOperations.TABLE` 的新操作脚本** | `json_maker.gd:1395-1434` 扫目录自动把未登记脚本列为「新操作」，`operation_of` 能找到，`validate()` 放行（当前 222 个脚本均已登记，但只要新增脚本未登记就会触发） | `room_data_validator.gd:109` 查 `AllOperations.TABLE` **整份拒绝**；`load_helper.gd:243-246,625-627` 查 `registered_script` **拒载** | **高** |
| **A5** | **缺失 `attack.attributes` / 内嵌 `attack.effects` / 内嵌 `event.effects`** | `types.json:287,377,585` 均未标 `required: true`，编辑器放行（且 `blank_required` 新建子牌就不带这些键！） | `load_attack.gd:60` / `load_game_entities.gd:46,52,178` 直接下标取值 **GDScript 运行期报错崩溃** | **极高** |
| **A6** | **无 `options` 且缺失 `funcs` 的效果，或缺少 `power_query` 之后的校验短路** | `json_maker.gd:1218-1221`：`effect.funcs` 带 `unless: "options"`，导致 `if str(block.get("unless","")) == ""` 恒为假不报错，还直接 `return` 跳过 `power_query` 和 `_check_number_refs` | `load_helper.gd:554` 硬取 `eff["funcs"]` **崩溃** | **高** |
| **A7** | **`option.select_cards.candidates` / `mandatory_candidates` / `select_players.candidates` 里的非法操作** | `json_maker.gd:1114-1267` 的 `_check_object` / `_check_value` **完全不递归校验** `select_cards` / `select_players` 里的积木块（`_check_number_refs` 也没扫描它们，仅 `_walk_refs` 扫了 `option.funcs`，`:1273-1275`） | `room_data_validator.gd:119-125` 与 `effect_descriptor_check.gd:136,155-182` 全树递归扫描 `func_name`，发现未知/威力操作立即**拒载/整份拒绝** | **高** |
| **A8** | **`faces` 数组内的字段、必填项、操作名与 `number_index`** | `json_maker.gd:1184-1210` 对 `control: "faces"` 没有任何校验分支，`faces` 内任意错误全部放行 | `room_data_validator.gd:119-125` 全树扫 `func_name`；运行时 `FlipCardFace.gd:18` 调 `BuildCard` 重建失败返回 `null` | **高** |
| **A9** | **`number_index` 为负数或非整数、`effect_numbers` 内部结构不合法** | `json_maker.gd:1283` 仅查 `int(node.number_index) >= count`，允许负数如 `-1`；`_check_value` 只查 `number` 有三个键，不查值类型（如 `number` 为字符串、`can_change` 非 bool） | 运行期越界/类型异常；`load_helper.gd:368-371` 构造 `BaseNumber` 类型出错 | **中** |
| **A10** | **操作参数过多（超形参数量）或 `parameters` 嵌套数组深层非法操作** | `json_maker.gd:1247` 只查 `given < required_count`（不查上限）；`_check_param`（`:1260-1266`）只查一层参数（不递归字典内的非 `func_name` 值，如 `ask_player_option` 的选项数组内 `funcs` 不会被 `_check_param` 检查！） | `room_data_validator.gd:119-125` 与 `effect_descriptor_check.gd:155-182` 任意深度全树扫描，非法操作即拒绝 | **高** |
| **A11** | **跨平台非法文件名 / 深度超 128 / 大小超 64MB / 联机 `requires` 缺失依赖 / 静态循环预算超限** | 编辑器无路径保留字检查（如 Windows `CON/PRN/AUX/NUL`、尾随空格/点）、无深度/大小限制、不检 `requires` 依赖 | `room_data_assembler.gd:186-198` 拒非法路径；`room_data_validator.gd:6,100` 拒超深/超大；`data_catalog.gd:143-173` 报缺依赖；`rule_loop_analysis.gd:37,51,128` 报预算不足 | **中** |

### 3.3 差异矩阵 B：大厅 / 加载器合法，但编辑器误报或阻止保存（误报）

| # | 差异场景 | 游戏 / 大厅侧实际行为（合法） | 编辑器行为（误报 / 阻断原因） | 严重度 |
|---|---|---|---|---|
| **B1** | **同一张卡内多份同名技能/附带物（如正式卡赫拉克勒斯 3 张 `twelve_labors`）** | `load_game_entities.gd:8-30` 完全合法；甚至 `types.json:3828` 命名指南明写「技能牌、附带物可以同名，同名的几张表示同一张牌的多份」 | `json_maker.gd:122-141` 把 `skill_name`/`thing_name` 纳入 `identity_issues` 查重，直接对正式卡 `data/servants/00007_heracles/00007_heracles.json:11,309,607` 报错**阻止保存**！ | **极高（现网正式卡已中招）** |
| **B2** | **不同对象种类共用同名内部名（如正式卡间桐樱技能 `corrosion` 与状态 `corrosion`）** | 游戏侧按类型/字段完全隔离，`data/masters/00004_matou_sakura/00004_matou_sakura.json:625,871` 完全合法 | `json_maker.gd:104-109` 的 `identity_conflicts` 遍历**所有 `identity_key`** 而非仅限同类 `key`，直接对间桐樱报错「与 data 中已有对象重复」**阻止保存**！ | **极高（现网正式卡已中招）** |
| **B3** | **`master.specials.COMMAND_SPELLS` 写成单字符串（如 `"my_cs"`）** | `load_command_spell.gd:56-57` 显式支持 `declared is String` | `json_maker.gd:1142-1143` 的 `_check_list` 要求必须是 Array，报错「专属令咒名 应该是列表」 | **中** |
| **B4** | **`name_rules` 正则 `^[a-z][a-z0-9_]*$` 强阻断保存** | 加载器与大厅校验均不限制内部名字符集（只要非空 String，如含大写字母或中文均可加载，`data_catalog.gd:22,96`、`roster_catalog.gd:55`） | `json_maker.gd:1160-1168` 对 `master_name / servant_name / attack_name / skill_name / card_name / buff_name / thing_name / effect_name` 强制正则检验并阻断保存（作为规范提示合理，但与加载器口径不同） | **低（规范严格度差异）** |
| **B5** | **自定义动态时点或非全局常量时点** | `TimePointChecker` 支持自定义字符串时点，`room_data_validator.gd` 也不限制 `time_points` 字符串值 | `json_maker.gd:1201-1203` 查 `_time_point_known`，凡不在 `time_points.gd` 常量里的字符串一律报「有未登记时机」阻断保存 | **低** |
| **B6** | **空 `options: []` 与 `funcs` 并存的语义分歧** | 若效果含 `options: []`（空数组），`load_helper.gd:547` 走选项分支完全不读 `funcs` | `json_maker.gd:1213` 认为 `has_options = false` 仍校验并要求 `funcs` 选时机（与 A6 对称） | **低** |

---

## 四、目录路径与图片导出闭环核查

### 4.1 逐类新建 → 保存 → 游戏扫描加载全链路核查

| 卡牌种类 | 编辑器新建数据（`blank()`） | 编辑器建议路径（`suggest_path` / `folder_for`） | 游戏侧实际扫描加载方式 | 联机目录扫描（`MatchDataCatalog`） | 闭环结论 |
|---|---|---|---|---|---|
| **`master`** | `json_maker.gd:174-180` 填满全部字段，含 `*_zoom_kind: ""`、`card_back_img: ""` | `data/masters/{serial}_{master_name}/{serial}_{master_name}.json`（5 位补零，`types.json:6-10`） | `LoadGame.load_masters_from_jsons` → `RosterCatalog._scan` 递归扫 `data/masters/**/*.json`（`roster_catalog.gd:9-23`）；图片相对 JSON 所在目录拼接（`load_game.gd:311-313`） | `data_catalog.gd:87-116` 递归扫 `masters/**/*.json`，将同目录所有扩展名文件打成一条 entry | **基本可用**；但 `blank()` 写入空 `*_zoom_kind: ""` 冗余键，且选头像后 `header_img_zoom_kind` 被误设为 `"card"`（应为 `"avatar"`） |
| **`servant`** | 同上，含 `header_img: ""`、`*_zoom_kind: ""` | `data/servants/{serial}_{servant_name}/{serial}_{servant_name}.json`（`types.json:149-153`） | `LoadGame.load_servants_from_jsons` → `RosterCatalog._scan` 递归扫 `data/servants/**/*.json`；图片相对 JSON 所在目录（`load_game.gd:387-388`） | `data_catalog.gd:87-116` 同上 | **基本可用**；同 `master` 有 `zoom_kind` 默认值与空键冗余问题；注：正式从者 `00008_angra_mainyu` 未用 `{folder}_cd` 命名而是 `angra_mainyu.png`（游戏只按 JSON 字段值找，不受命名限制） |
| **`attack`** | `blank("attack")` 写入 `category: ""`、**`faces: ""`（类型错！）**、`initial_zone: ""`、`initial_count: 0`、`zoom_kind: ""` | `data/attacks/{category}/{attack_name}/{attack_name}.json`（`types.json:255-257`）；**无 `pattern_defaults`** | `LoadAttack.load_all` 递归扫 `data/attacks/**/*.json`（`load_attack.gd:18-35`）；现有子目录为 `basic/`（15 张）和 `class/`（9 张），无 `non_basic/`（但递归扫描能读任意子目录） | `data_catalog.gd:87-116` 递归扫 `attacks/**/*.json`，要求 `power` 为字典 | **存在阻断与污染**：① 新建默认 `category=""` 时点保存直接失败（「先填好内部名等决定文件夹的字段」，`json_maker_ui.gd:3580-3582`）；② 保存出去带 `"faces": ""` 非法类型键；③ `initial_count: 0` 被写入独立攻击牌无意义 |
| **`event`** | `blank("event")` 写入 **`faces: ""`（类型错！）**、`zoom_kind: ""`、`card_back_img: ""` | `data/events/origin/{card_name}/{card_name}.json`（`pattern_defaults.pack = "origin"`，`types.json:519-524`） | `LoadEvent.load_all` 递归扫 `data/events/**/*.json`（`load_event.gd:14-30`），现有 16 张全在 `data/events/origin/<name>/<name>.json` | `data_catalog.gd:87-116` 递归扫 `events/**/*.json` | **路径与加载匹配**，但保存出去带 `"faces": ""` 类型污染；`event` 未声明 `pack` 字段，界面无法切自定义卡包目录，恒进 `origin/` |
| **`situation`** | `blank("situation")` 写入 **`faces: ""`（类型错！）**、`is_climax: false`、`climax_round: 0` | `data/situations/origin/{card_name}/{card_name}.json`（`types.json:594-599`） | `LoadSituation.load_all` 递归扫 `data/situations/**/*.json`（`load_situation.gd:18-32`），现有 13 张全在 `data/situations/origin/<name>/<name>.json` | `data_catalog.gd:87-116` 递归扫 `situations/**/*.json` | **路径与加载匹配**，同上有 `"faces": ""` 污染与无法在界面改 `pack`；`climax_round: 0` 在非高潮卡里冗余 |
| **`command_spell`** | `blank("command_spell")` 写入 `card_img: ""`、**`faces: ""`（类型错！）** | **平铺文件**：`data/command_spells/{card_name}.json`（`types.json:680-681` `"file": "file"`） | `LoadCommandSpell.load_all` 递归扫 `data/command_spells/**/*.json`（`load_command_spell.gd:14,68-79`），单机加载正常；现有 1 张 `normal_command_spell.json` 确为平铺 | **致命冲突！** `data_catalog.gd:101-112` 按 `relative.get_base_dir()` 收该目录下**全部文件**进单张卡的 `entry.files`！平铺放第 2 张令咒 `foo.json` 时，`normal_command_spell` 与 `foo` 会互相把彼此的 JSON 和图片打进自己的条目，并改变原令咒内容指纹 `entry.hash`！ | **单机可加载，联机目录协议严重冲突（高危）**；若改子文件夹 `data/command_spells/<name>/<name>.json`，`LoadCommandSpell` 递归扫描同样能加载且不污染 `MatchDataCatalog` |
| **`tag_list`** | `blank("tag_list")` 返回 `{"items": []}`（Dictionary） | `data/tag_list.json`（`types.json:893-898`） | **游戏不读 `data/tag_list.json`**，每次启动由 `LoadGame.write_tag_list()`（`load_game.gd:85-98`）强制覆写 | `data_catalog.gd:5` 不扫描；`save_content.gd:8` 显式跳过 | **完全闭环断裂**：新建无法保存（`validate` 报非数组）、打开无法渲染（UI 要求 Dictionary）、即使手工改也会被游戏启动覆写 |

### 4.2 图片放置、命名与打包闭环缺陷（`place_images` / `images_of` / `card_files` / `zip_files`）

1. **双面卡 `faces` 里的图片彻底脱离导出与打包闭环（高危）**：
   - `json_maker.gd:401-430` 的 `images_of` / `_images_walk` 只遍历 `spec.fields`、`spec.lists`、`spec.groups` 和 `custom_cards(data)`，**完全不遍历 `obj["faces"]` 数组**！
   - 后果：用户在 `faces_field.gd` 里为第 2 面选图后，字段值停留在 `res://json_maker/pending_images/xxx.png`（未复制进卡牌目录、未改写成相对文件名）；保存后 `place_images` 忽略它、`card_files` 漏打包它、`zip_files` 缺失它；进游戏后 `FlipCardFace.gd:18` → `BuildCard` 拼出 `<card_dir>/res://json_maker/pending_images/xxx.png`，**翻面后图片必裂**！
2. **`pending_images` 暂存区同名异图冲突导致选图失败（高危）**：
   - `json_maker_ui.gd:3906-3910` 选图时先调 `maker.copy_image(source, PENDING_IMAGES)`，把图按原文件名（如 `card.png`）拷进公共目录 `res://json_maker/pending_images/`。
   - `json_maker.gd:609-611` 遇到同名但字节不同的图片直接拒绝并返回 `"同名图片内容不同，没有覆盖"`！只要暂存区里已有 `card.png`（哪怕是之前做别的卡留下的），用户从其他文件夹再选任意同名图 `card.png` 就会**直接选图失败**。
3. **选图自动填充 `zoom_kind` 一律写死 `"card"`**：
   - `json_maker_ui.gd:3914-3916`：`if zoom != "" and str(image_target.obj.get(zoom, "")) == "": image_target.obj[zoom] = "card"`。
   - 导致御主/从者选 `header_img`（头像应为 `"avatar"`）、状态选 `buff_img`（图标应为 `"token"`）时默认都被填成 `"card"`。
4. **令咒引用共享 `res://` 路径图片被 `place_images` 改写破坏**：
   - `load_command_spell.gd:106-112` 专门允许令咒 `card_img` 写 `res://...` 路径来借用其他目录图片；
   - 编辑器 `place_images`（`json_maker.gd:365-377`）把任何非 bare 路径都视为“新选图”，将其强行复制到 `data/command_spells/` 并改写成裸文件名。
5. **从者 `specials.ATTACKS` 中的内联攻击卡图片被完全跳过**：
   - `types.json:242` 声明 `item: "deck_ref"`，`export_spec("deck_ref")` 为空（`json_maker.gd:426-427`），导致从者内联攻击牌图片不复制、不打包。
6. **`MatchDataCatalog.scan` 扩展名大小写敏感与 `card_backs/` 范围边界**：
   - `data_catalog.gd:103` 检查 `path.get_extension() not in EXTENSIONS`（未 `.to_lower()`），若已有卡目录含 `.PNG` / `.JPG`，联机扫描会静默漏掉图片（`json_maker.gd:446` 复制新图时已转小写，但另存为原名搬运分支 `:378-381` 保留原扩展名大小写）。
   - 游戏全局卡背目录 `data/card_backs/`（9 张，`load_helper_assets.gd:3-13`）不在编辑器管理范围（符合设计，各卡 `card_back_img` 仅存同目录特殊卡背）。

---

## 五、对照 2026-10-19 历史缺口清单核查

依据 `docs/replay/设计与实施方案.md:45-47` 与 `docs/replay/历史记录.md:42`（D53）及 `:46`（D57 订正），剔除明确 Out of scope 的「`_extra` 额外字段容器」与「逐字段存档开关」，逐项复核现状如下：

| # | 历史缺口（2026-10-19 原文摘录） | 现状判定 | 一手源码核验证据 |
|---|---|---|---|
| 1 | **各卡类型的 `values`** | **部分补齐（大部仍缺）** | 仅 `skill`（含 `upgrade_skill`，`types.json:489-494`）和 `buff`（`:800-805`）已加 `dict` 控件（`dict_field.gd`）；**`master` / `servant` / `attack` / `event` / `situation` / `command_spell` / `thing` 7 类仍缺失** |
| 2 | **各卡类型的 `alias_names`** | **部分补齐** | `attack`/`skill`/`upgrade_skill`/`event`/`situation`/`command_spell`/`buff`/`thing` 8 类已加；**`master` 与 `servant` 仍缺失**（`load_helper.gd:388-389` 对二者均读取） |
| 3 | **各卡类型的 `keywords`** | **部分补齐** | `attack`/`skill`/`upgrade_skill` 3 类已加；**`event`/`situation`/`command_spell`/`thing` 4 类仍缺失**（`load_helper.gd:393-395` 对所有 `BaseCard` 均读取） |
| 4 | **各卡类型的 `initial_zone`、`initial_count`** | **部分补齐（高危缺失仍在）** | 仅 `attack` 已加（`types.json:344-354`）；**`skill`/`upgrade_skill` 仍缺失**（`master_manager.gd:122-127` 实际读取 `SKILLS` 的这两个字段！），`event`/`situation`/`command_spell`/`thing` 亦缺 |
| 5 | **`is_awakened`** | **已补齐** | `upgrade_skill` 已通过 `fields_extra` 声明（`types.json:509-514`）；普通 `skill` 默认 `true` 未显式暴露（影响较小） |
| 6 | **从者专属 `COMMAND_SPELLS` 声明** | **仍完全存在** | `types.json:229-250` `servant.groups[specials].lists` 仍只有 `SKILLS`/`ATTACKS`/`BUFFS`，无 `COMMAND_SPELLS`；而 `load_command_spell.gd:30-34,49-65` 明确读取从者的 `_specials.COMMAND_SPELLS` |
| 7 | **参数中文名与旧名（`param_names`）** | **仍存在大量缺口** | 对比 222 个 `operations/*.gd` 的 `exec()` 形参：**55 个现存形参名在 `types.json:1261-1390` 缺失中文名**（如 `add_attributes`、`allow_overdraft`、`area_name`、`buff`、`check_area_lock`、`context`、`expire_round`、`expire_time_points`、`from_pl_id`、`ignore_battle`、`overrides`、`phase_name`、`preview_cards`、`round_num`、`source_context`、`time_points` 等），同时残留 **11 个已不再出现的旧形参名**（`after`、`area`、`data`、`exclude_attack`、`extra`、`has_out`、`is_round_up`、`name`、`score`、`text`、`times`） |
| 8 | **时点 / 职阶 / 区域 / 日志 / 词条候选** | **部分补齐（5 项中仅 1 项基本齐，4 项均有缺口）** | - **时点**：`_load_time_points` 动态读 `time_points.gd`（221 个），但 `time_point_groups`（`types.json:3507-3793`）漏了 **6 个**（`player_number_changed`、`skill_awakened` 及其 `self_`/`others_` 变体），落入「未分类」；<br>- **职阶**：`kind_choices.servant_class` 只有 7 常规职阶，**缺正式卡已用的 `avenger` 及职阶牌对应的 `foreigner`/`mooncancer`**；<br>- **区域**：`_area_groups()`（`json_maker_ui.gd:2964-2968`）动态读 `MapData.areas`（已补齐）；<br>- **日志**：`kind_choices.log_filter` 含 26 项，**缺代码中实际写入的 `player_number_changed`、`skill_awakened`、`servant_assigned`、`room_management`** 4 种日志类型；<br>- **词条**：`kind_choices` **完全没有 `keyword` 候选表**，`keywords` 字段只是裸 `lines` 文本框（`types.json:356-360,469-473`），未列出 `ApplyCardKeywords.TRUE_NAME_RELEASE`（`"true_name_release"`） |
| 9 | **双面卡字段编辑与翻面复制** | **部分补齐（存在严重半成品缺陷）** | 已有 `json_maker/fields/faces_field.gd`，但：① 明确写有 `# shortcut` 注释（`:5`），「＋ 加一面」**只复制 `fields`，不复制 `effects` 等子列表**；② 提示去右边 JSON 改效果，但右边 `JsonView` 是 `editable = false`（`json_maker.tscn:565`）；③ `images_of`/`place_images`/`card_files` 不处理 `faces` 图片；④ `validate()` 不校验 `faces`；⑤ `blank()` 误初始化 `"faces": ""` |
| 10 | **未知键提示** | **仍完全存在** | 全搜 `json_maker.gd` 与 `json_maker_ui.gd`，**无任何未知键/拼错键检测或提示逻辑**（`types.json:2` 仅注释“不在此表的键保存时原样保留”） |
| 11 | **JSON 格式重排** | **仍完全存在** | `json_maker.gd:221-247` 仅保留原文件缩进/换行样式，UI 无“重排/格式化键顺序”功能，且 `JsonView` 只读 |
| 12 | **编辑器侧威力操作放错位置拦截（原 B-3，D53/D57⑤）** | **仍完全存在** | 读卡侧已于 D55/D56 修复（`effect_descriptor_check.gd:209-210`），但**编辑器侧仍未拦截**：`json_maker.gd:1048-1050,1435-1438` 仍把 `power_contribution`/`attack_power_contribution`/`card_power_contribution` 混入通用 `operations`，`_check_block` 不区分 `power_query` 与普通 `funcs`（见差异 A1、A2） |

### 5.1 本次调研新发现的重大缺口（历史清单未记录）

1. **`identity_issues` / `identity_conflicts` 误报直接阻止保存正式卡**（`json_maker.gd:104-109,122-141`）：赫拉克勒斯 3 张同名 `twelve_labors`、间桐樱技能与状态同名 `corrosion` 均在编辑器内报错无法保存（差异 B1、B2）。
2. **`attack.attributes`、内嵌 `attack.effects`、内嵌 `event.effects` 未标 `required: true`**（`types.json:287,377,585`）：`blank_required` 新建子牌缺键，进游戏被 `load_attack.gd:60` / `load_game_entities.gd:46,52,178` 直接硬取崩溃（差异 A5）。
3. **`_check_effect_shape` 条件写反 + 提前 `return` 导致缺失 `funcs` 漏检与后续校验短路**（`json_maker.gd:1213-1228`，差异 A6）。
4. **编辑器放行 `self_var + sub_func` 块，但加载器/校验器全线拒载**（`json_maker.gd:1253-1255` vs `effect_descriptor_check.gd:164-165,241-242`，差异 A3）。
5. **`command_spell` 平铺路径与联机 `MatchDataCatalog.scan` 冲突**（`types.json:681` vs `data_catalog.gd:101-112`）：新增第 2 张令咒会互相污染 `entry.files` 与内容哈希。
6. **`tag_list` 全链路死锁且与游戏只写覆盖语义矛盾**（`json_maker.gd:176-177,208-211`、`json_maker_ui.gd:880` vs `load_game.gd:85-98`）。
7. **顶层 `requires` 依赖声明字段 6 类顶层卡全量缺失**（`data_catalog.gd:70,112,143-173`）。
8. **`JsonView` 只读但 4 个字段控件诱导用户去右边 JSON 编辑**（`json_maker.tscn:565` vs `faces_field.gd:32`、`dict_field.gd:15`、`range_field.gd:30`、`select_location_field.gd:25`）。
9. **内嵌 `event` 加载器（`load_game_entities.gd:169-187`）与独立 `load_event.gd:45-69` 行为分叉**：内嵌事件不读 `shown_name`、`zoom_kind`、`card_back_img` 和 `load_object_extras` 全部字段；同时 `pending_images` 暂存目录同名异图冲突会直接阻断选图（`json_maker_ui.gd:3907`、`json_maker.gd:609-611`）。
