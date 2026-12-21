# ADR-0002：局面禁令统一收口到 PlayRules（区分「宝具禁止」与「XX属性禁止」）

- **日期**：2026-12-03
- **状态**：已采纳
- **主参考**：[docs/rules/FAQ.md](../rules/FAQ.md)《宝具禁止》《使用卡牌与打出卡牌》、[GLOSSARY.md](../../GLOSSARY.md)

## 背景

此前局面级禁令的判断分散在两处：

1. 出牌禁令位于 `PlayRules.board_allows(card, player_data)`（拦截宝具与特殊属性牌打出）；
2. 宝具禁止对阶段能力的拦截直接硬编码在 `scripts/system/effect_manager/matching_filter.gd` 的 `ability_is_disabled` 内部；
3. 注释与规则约定表（`rule_conventions.gd`、`ForbidNoblePhantasmEffect.gd`、`ForbidSpecialAttackEffect.gd`、`reality_marble.json`）把两类禁令笼统称为「禁止发动宝具 / 禁止打出特殊攻击」，遮蔽了「禁止使用」与「仅禁止打出」的本质差别。

## 决策

1. **所有局面级出牌与能力使用禁令统一收口到 [play_rules.gd](../../scripts/system/play_rules.gd)**：
   - `PlayRules.board_allows(card, player_data)`：唯一出牌禁令入口；
   - `PlayRules.board_allows_effect(effect)`：唯一局面能力禁令入口；
   - [matching_filter.gd:28-33](../../scripts/system/effect_manager/matching_filter.gd#L28-L33) 的 `ability_is_disabled` 只做 `AbilityRestrictions` 检查并委托 `not PlayRules.board_allows_effect(effect)`，不再内联任何具体禁令规则。
2. **明确两类禁令的规则语义与命名**：
   - **宝具禁止（`forbid_noble_phantasm`）**：全局**禁止使用**宝具属性牌——同时禁止打出（`board_allows`）与发动阶段能力 / 【被动/XX阶段】能力（`board_allows_effect`）；已激活的【残留】宝具仍提供威力，非阶段纯被动（含维持费用等）不受影响。
   - **XX属性禁止（如 `forbid_special_attack` → 特殊属性禁止）**：**仅禁止打出**带有对应属性的卡牌（攻击牌与技能牌一视同仁），不影响已激活或未打出牌的能力发动；事件牌声明时仅限所在战场，局势牌声明时全局生效。

## 否决的备选方案

- **在 `matching_filter`、`PlayAttack`、`PlaySkill` 各自检查局势/事件效果**：否决。规则逻辑碎片化，后续新增「力量属性禁止」等类似禁令时极易漏改一端。
- **重命名现有 `forbid_special_attack` 效果 ID 与类名**：否决。历史事件牌 JSON 与代码引用均以 `forbid_special_attack` 为键，保持 ID 与类名不变、仅对齐显示文案与注释可做到零兼容破坏。

## 后果与约束

- 后续新增任何局面级出牌或能力使用禁令（如力量属性禁止、特定牌类禁止），一律在 `PlayRules.board_allows` / `PlayRules.board_allows_effect` 扩展，不在 `EffectManager` 子模块内联硬编码。
- 编写面向玩家的禁令文案时，严格区分「禁止使用」（涵盖打出与阶段能力）与「XX属性禁止（禁止打出 XX 属性牌）」。
