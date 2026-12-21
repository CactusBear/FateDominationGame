# ADR-0003：事件牌堆真消耗与耗尽时独立重洗

- **日期**：2026-12-03
- **状态**：已采纳
- **主参考**：[docs/rules/详细规则.md](../rules/详细规则.md)《准备阶段 · 牌堆用尽》、[GLOSSARY.md](../../GLOSSARY.md)

## 背景

1. 现有事件牌库共 16 张，常规 11 回合每回合抽 2 张（共 22 张，尚不含额外追加事件牌的局势），必然发生事件牌堆耗尽。
2. 此前 [AddEventFromDeck.gd](../../scripts/system/operations/AddEventFromDeck.gd) 每次从 `MapData.event_deck` 弹出模板后立即 `append` 塞回牌尾并 `CloneObject` 二次克隆上场，导致牌堆永不消耗、第二轮完全按第一轮原顺序重复出牌，违背「牌堆用尽将弃牌堆洗混重组成新牌堆」的规则。
3. 同时不能简单把 `MapData.event_discard` 中的旧事件实例直接 `append_array` 洗回 `event_deck`：
   - [effect_registry.gd:187](../../scripts/system/effect_manager/effect_registry.gd#L187) 的 `unregister_effect` 刻意不擦除 `REGISTRATION_SUBJECT_META` 也不重置 `_trigger_player_id`（防旧对象重登记洗票），直接复用会导致 `EventResolver.register_entered` 跳过注册、**第二轮事件效果全部失效**；
   - 旧实例还保留着上轮所在战场的 `from`（用于弃牌堆 UI 按战场分组）以及可能被改写过的 `_score`。

## 决策

1. **拆分单一职责 operation：[ReshuffleEventDiscard.gd](../../scripts/system/operations/ReshuffleEventDiscard.gd)**
   - 注册为 `reshuffle_event_discard`（同步登记于 `all_operations.gd`、`operation_router.gd` 及从 `load_helper.gd` 拆出的 `load_helper_scripts.gd`），只负责在 `MapData.event_deck` 为空且 `MapData.event_discard` 非空时把事件弃牌堆洗回牌堆，不负责抽牌。
   - **干净实例重建**：标准事件按 `_name` 匹配 `LoadEvent.events` 后通过 [map_data.gd:300-306](../../scripts/system/map_data.gd#L300-L306) 的 `MapData.copy_event_templates` 按印刷基线克隆本局新实例；运行时动态生成的自定义事件回退经 `CloneContext` 克隆并重置 `from = null`、`_is_concealed = false`。
   - **原子提交与对象清理**：经 `ShuffleArray`（受 `RuleRandom` 约束）洗混并全部校验通过后，再写入 `MapData.event_deck`、清空 `MapData.event_discard`、上报 `ReplayChanges.track_container`、先摘后删旧实例（`del()`），记录 `"reshuffle_event_discard"` 日志与公开提示。
2. **[AddEventFromDeck.gd](../../scripts/system/operations/AddEventFromDeck.gd) 改为真消耗**
   - 直接 `pop_front()` 消耗开局或重洗构建好的本局实例，不再塞回牌尾、不再冗余二次克隆；
   - 牌堆抽空时经 `operation_router` 调用 `reshuffle_event_discard`；若重洗后牌堆仍空（极限情况：全部事件牌都在场上或已移出游戏），安全停止循环并返回实际放置数。

## 否决的备选方案

- **把事件重洗并入玩家专用的 `ReshuffleDiscard`**：否决。`ReshuffleDiscard` 绑定 `player_id`、玩家私聊提示与 `DECK_RESHUFFLED` 玩家时点，塞入公共事件牌堆违反 operation 功能单一原则。
- **在 `unregister_effect` 中清空 `_trigger_player_id` 和 `REGISTRATION_SUBJECT_META` 以原地复用旧事件实例**：否决。会破坏既有的防旧对象重登记安全不变量，且无法还原被效果修改过的 `_score` 与 `from`。

## 后果与约束

- 事件牌堆耗尽重洗后，`MapData.event_discard` 清空，UI「公共事件弃牌」面板随之清空并重新累积（与实体桌游和玩家弃牌堆行为一致）；整局出过的事件历史仍可通过 `GameLog` 查询。
- 任何未来需要单独重洗事件弃牌堆的卡牌效果可直接复用 `reshuffle_event_discard`，无需重复造轮子。
