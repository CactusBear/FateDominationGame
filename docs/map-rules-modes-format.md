# 地图、规则集与对局模式 JSON 格式与兼容说明

本文档说明 `data/maps/`、`data/rulesets/`、`data/game_modes/` 三类配置文件的正式结构、校验边界、内置样例与旧档兼容策略。三类文件均可直接在游戏内「JSON 编辑器」通过图形界面新建、校验、保存、导出与重新打开，无需手写 JSON。

## 1. 通用约定

- **版本与身份**：每类定义均须声明 `"version": 1`、合法标识符 `"id"`（字母/数字/下划线且不以数字开头）和非空显示名 `"name"`。保存文件名必须为 `<id>.json`。
- **同源校验**：编辑器、本地开局、联机房主与专服预检共用同一套校验器（`MapDefinition.validate`、`InitialMatchResources.validate_definition`、`MatchModeDefinition.resolve`）。校验失败不得覆盖原文件，也不得静默回退到默认模式。
- **无任意脚本**：三类 JSON 仅引用引擎已注册的时点、只读查询与受控操作，不支持加载任意外部脚本或动态表达式。

## 2. 地图定义（`data/maps/<id>.json`）

| 字段 | 类型 | 说明 |
|---|---|---|
| `version` / `id` / `name` | int / string / string | 版本固定为 `1`，标识与显示名 |
| `areas` | Array | 战区顺序数组，至少 1 个战区 |
| `areas[].id` / `name` | string | 战区唯一标识与显示名 |
| `areas[].aliases` | Array\<string\> | 原版兼容名（如 `["魔术工房"]`、`["深山町"]`、`["新都"]`、`["侦察"]`），供原版卡牌按名解析 |
| `areas[].score` / `move_cost` | int / int≥0 | 战区战果与默认离开费用 |
| `areas[].score_need_win` / `can_deploy` / `can_move_to` | bool | 获胜领奖、允许部署、允许移入 |
| `areas[].magic_source` | string | 魔力来源标识（如 `"workshop"`，可留空） |
| `areas[].locations` | Array | 席位列表，每席含 `id`、`magic`、`benefit`、`capacity`（`-1` 不限、`0` 无空位）、`can_deploy`、`will_move_to` |
| `edges` | Array | 有向边列表，每条含 `id`、`from`、`to`；可选 `cost`（省略继承起点 `move_cost`，`0` 为免费）、`step_forward`、`step_reverse` |

## 3. 规则集定义（`data/rulesets/<id>.json`）

| 字段 | 类型 | 说明 |
|---|---|---|
| `initial_resources` | Object | 10 项开局整数：`magic`、`score`（可负）、`lives`、`command_spell_count`（≤limit）、`command_spell_limit`、`magic_limit`、`hand_limit`、`skill_zone_magic_limit`、`play_limit`、`regular_play_min`（≤play_limit） |
| `card_deal_rules` | Array | 发牌计划，每项含 `special_key`（`ATTACKS`/`SKILLS`）、`area`（`deck`/`servant_skills`，不重复）、`shuffle`、`concealed` |
| `refill_reshuffle_discard` | bool | 抽牌不足时是否重洗弃牌堆 |
| `route_mode` / `route_max_steps` | string / int | `"player"` 或 `"auto"`；步数上限 `0` 表示禁止重复经过同区，`1..4096` 允许有限步绕圈 |
| `total_rounds` | int≥1 | 对局总轮数 |
| `event_placements` | Array | 事件放置位 `[{area_id, concealed}]` |
| `climax_schedule` / `climax_keep_counts` | Object | 以轮次字符串（`"1".."N"`）为键的高潮局势模板名与轮末淘汰保留人数 |
| `battle_scoring` | Object | `{competition_min_players: int≥1, tie_rounding: "ceil"\|"floor"}` |
| `victory_tiebreak_area_id` | string | 决胜战区标识（空串表示并列全负，可被模式 `area_roles.tiebreak` 覆盖） |
| `phases` | Array | 阶段顺序数组，每项含 `name`、`label`、`start`、`mid`、`end`（须为 `TimePoints.shown_time_points` 已登记时点），可选 `reveal_events`、`resolve_battle`、`player_window`（默认 `true`） |
| `phase_flow` | Object（可选） | 轮内流程图 `{"entry": "<node_id>", "nodes": {...}}`，支持 6 类节点：`stage`、`operation`（`edit_score` / `edit_magic` 带整数 `amount`，`draw_card_from_pl_deck_to_hand` 不带 `amount`；目标 `all_active` / `first_active`）、`condition`（`round` / `active_players` >= `minimum`）、`loop`（`count` 0..4096、`body`、`next`）、`choice`（`prompt`、`options:[{id,label,next}]`）、`end`。所有节点须从入口可达，无声明 `loop` 边界的回路会被预检拒绝。 |

## 4. 对局模式定义（`data/game_modes/<id>.json`）

- 组合 `map`、`ruleset`、`selection`（引用 `data/selection_modes.json` 中已登记模式）、`card_pool`（`"all"` 或 `data/card_pools/<id>.json`）、`players: {min, max}` 和 `area_roles`（如 `{"tiebreak": "miyama"}`）。
- 预检会核验地图可部署容量 ≥ `players.max`、卡池选人容量 ≥ `players.max`、高潮局势唯一存在以及卡池中所有卡牌引用的战区兼容名均可解析。
- 御主和从者牌库中的攻击牌引用、显式指定的令咒都要在所选卡池内提供。模式编辑器的「导出内容包」使用当前编辑内容，打包所选地图、规则、选人声明、卡池声明（如有）、卡牌及相关图片。导出不会保存或覆盖源模式，若要保留编辑改动，请另点「保存模式」。

## 5. 内置四组样例

| 样例 | 模式标识 | 地图 × 规则 | 验证目标 |
|---|---|---|---|
| A 原版 | `standard` | `fuyuki` × `standard` | 原版 4 区 13 席与 69 份卡牌兼容，11 轮基线一致 |
| B 换图 | `harbor_standard` | `harbor_loop` × `standard` | 不改规则换 5 区分支环形图（同费双路径、双向边、零费回环） |
| C 换规则 | `fuyuki_short` | `fuyuki` × `short_loop` | 不换图改 3 轮短局（自定义阶段、条件分支、有限循环、等待选择） |
| D 完整组合 | `harbor_short` | `harbor_loop` × `short_loop` | 分支环形图 × 短局规则 × 非默认模式，显式开放 3 步有限绕圈 |

## 6. 兼容与旧档策略

- **原版卡牌兼容**：自定义地图若需使用原版全量卡池，须在 `areas[].aliases` 中提供原版 4 区兼容名（`魔术工房`、`深山町`、`新都`、`侦察`）；缺失时预检会定位到具体卡牌与字段并在开局前拒绝。
- **存档与回放**：新档在存档头记录当局选中的模式、地图、规则与内容清单摘要，续局与回放只使用档内固定副本，不受当前机器默认目录改动影响。旧档经校验且可明确判定原版身份时走兼容路径；无法判定或内容缺失时明确拒绝并保留原件，绝不静默改用默认模式。
