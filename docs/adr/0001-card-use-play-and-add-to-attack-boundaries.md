# ADR-0001：区分「使用卡牌」「打出卡牌」「加入攻击」的时点、日志与词条边界

- **日期**：2026-12-03
- **状态**：已采纳
- **主参考**：[docs/rules/FAQ.md](../rules/FAQ.md)《使用卡牌与打出卡牌》《加入攻击、创造并激活、打出》、[GLOSSARY.md](../../GLOSSARY.md)

## 背景

此前代码中三类动作的边界存在混用与缺口：

1. `AddAttack` / `AddSkill`（对应规则「加入攻击」）与 `PlayAttack` / `PlaySkill` 共用 `"play"` 日志、派发 `TimePoints.PLAYED_CARD`，并执行 `apply_card_keywords`——导致「你打出牌时」类效果和打出计数被「加入攻击」误触发，也与规则主参考「加入攻击不算打出卡牌」冲突。
2. 主动发动未打出牌上的【被动/XX阶段】能力时（经 `active_choice_and_manual.gd` 的 `submit_active_choice`），仅调用 `mark_revealed()`，未结算牌面 `true_name_release` 等词条——与规则主参考「发动被动/阶段能力属于使用卡牌，带真名解放词条须真名解放；纯被动不视为使用卡牌」冲突。

## 决策

严格拆分以下三条规则语义边界，并在代码入口、日志与时点上保持一一对应：

1. **打出卡牌（`RegularPlay` / `PlayAttack` / `PlaySkill`）**
   - 检查出牌条件与局面出牌禁令、支付费用（或暗置无费用）；
   - 写入 `"play"` 日志，结算 `apply_card_keywords`，派发 `card_revealed` 与 `TimePoints.PLAYED_CARD`。
2. **加入攻击（`AddAttack` / `AddSkill`）**
   - 直接将牌以激活状态加入本次攻击组合，不计入常规出牌上限、不视作打出卡牌；
   - 写入独立 `"add_to_attack"` 日志（tag `["add_to_attack"]`），**不**派发 `TimePoints.PLAYED_CARD`，**不**调用 `apply_card_keywords`；
   - 明置进场时仍标记 `曾暴露`（`mark_revealed()`）并派发 `card_revealed`，按 `CardCountsPower` 计入威力。
3. **使用卡牌（打出卡牌 ∪ 发动阶段/被动阶段能力，不含纯被动）**
   - 在 [active_choice_and_manual.gd:110-122](../../scripts/system/effect_manager/active_choice_and_manual.gd#L110-L122) 的 `submit_active_choice` 确认发动并 `mark_revealed()` 后，若来源 `BaseCard` 带非空 `_keywords`，经 `operation_router` 结算 `apply_card_keywords` 并复验 `_wait_origin_is_current(origin)` 后再入激活池；
   - 纯被动效果不经过 `submit_active_choice`，保持不触发真名解放。

## 否决的备选方案

- **让 `AddAttack` / `AddSkill` 继续派发 `PLAYED_CARD` 并写 `"play"`（靠 `extra: true` 区分）**：否决。主参考明确区分「打出」与「加入攻击」，保留 `PLAYED_CARD` 会让所有监听 `SELF_PLAYED_CARD` 的卡牌效果持续误触发，且逼迫每个查询方自己记着过滤 `extra`。

## 后果与约束

- 后续实现「当你打出某牌时」类效果，只能监听 `PLAYED_CARD` 或查询 `"play"` 日志；需要包含「加入攻击」时必须显式查询 `"add_to_attack"`。
- 后续扩展「创造并激活」入口时，同样不得复用 `"play"` 日志与 `PLAYED_CARD` 时点。
- 若未来新增只在「打出卡牌」触发、不在「发动能力」触发的新词条，需在 `ApplyCardKeywords` 中区分触发动作来源，不可把两类词条混写。
