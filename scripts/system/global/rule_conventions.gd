class_name RuleConventions
extends RefCounted

## 游戏规则内置约定与有限枚举的单一只读常量源（零运行时行为变更、零 Autoload 耦合）。
## 供游戏代码与 json_maker 动态反射共同消费，彻底消除"散落硬编码导致编辑器 0 候选"问题。

## 10 项内置规则效果名（含中文说明、适用挂载点与来源标注）：
## - 7 项对应 scripts/system/effects/*.gd 的 EFFECT_NAME 常量；
## - 3 项对应散落在操作中的系统约定名（SetLocation.gd:179、CanGainMagic.gd:15-17）。
const BUILTIN_RULE_EFFECTS: Array = [
	{"id": "cannot_play_cards", "shown": "禁止打出卡牌", "mount": "玩家/状态", "source": "CannotPlayCardsEffect.gd"},
	{"id": "counts_power_while_concealed", "shown": "暗置时依然计入威力", "mount": "攻击/技能牌", "source": "CountsPowerWhileConcealedEffect.gd"},
	{"id": "excluded_from_battle_win_determination", "shown": "不参与战斗胜负判定", "mount": "玩家/状态", "source": "ExcludedFromBattleWinEffect.gd"},
	{"id": "forbid_noble_phantasm", "shown": "禁止使用宝具", "mount": "局势/状态", "source": "ForbidNoblePhantasmEffect.gd"},
	{"id": "forbid_special_attack", "shown": "特殊属性禁止（禁止打出特殊属性牌）", "mount": "局势/状态", "source": "ForbidSpecialAttackEffect.gd"},
	{"id": "never_counts_power", "shown": "永不计入威力", "mount": "攻击/技能牌", "source": "NeverCountsPowerEffect.gd"},
	{"id": "no_location_benefit", "shown": "无视战区地点效果", "mount": "事件/局势/状态", "source": "NoLocationBenefitEffect.gd"},
	{"id": "area_locked", "shown": "战区锁定（不可进出）", "mount": "战区/事件", "source": "SetLocation.gd:179"},
	{"id": "cannot_gain_magic", "shown": "禁止获得魔力", "mount": "玩家/状态", "source": "CanGainMagic.gd:15"},
	{"id": "cannot_gain_magic_from_workshop", "shown": "禁止从工坊来源获得魔力（前缀模板 cannot_gain_magic_from_<source>）", "mount": "玩家/状态", "source": "CanGainMagic.gd:17"}
]

## 内置系统 Buff 名（对应 DefeatBuff.DEFEAT_BUFF_NAME）
const BUILTIN_BUFFS: Array = [
	{"id": "defeat", "shown": "败北（内置状态）", "source": "defeat_buff.gd"}
]

## 动态玩家数据契约键（未在 GameData.new_player_data() 预置、但在视野/状态层有专门契约）
const DYNAMIC_PLAYER_KEYS: Array = [
	{
		"id": "known_info",
		"shown": "私有情报字典（仅持有者与过滤视野可见，子键如 servant_class）",
		"value_type": "Dictionary",
		"source": "SetPlayerData.gd:41-43 / game_data_manager.gd:8-22 / view_builder.gd:61"
	}
]

## known_info 常用子键
const KNOWN_INFO_SUBKEYS: Array = [
	{"id": "servant_class", "shown": "已知从者职阶（known_info 专用子键）"}
]

## _values 常用规则魔术键
const VALUES_MAGIC_KEYS: Array = [
	{"id": "bound_upgrade_skill", "shown": "绑定的升级技能内部名（matching_filter.gd:94-102）"},
	{"id": "awaken_last_round", "shown": "觉醒持续到的回合数（AwakenSkill.gd:23-25）"}
]

## action_requirements 内置要求名（对应 ActionRules.COMMAND_SPELL_USED）
const ACTION_REQUIREMENTS: Array = [
	{"id": "command_spell_used", "shown": "本回合已使用过令咒", "source": "action_rules.gd:16"}
]

## 支付用途 payment_purpose 5 项枚举
const PAYMENT_PURPOSES: Array = [
	{"id": "regular_play", "shown": "常规打出卡牌"},
	{"id": "effect_cost", "shown": "效果发动花费"},
	{"id": "move", "shown": "移动战区花费"},
	{"id": "effect_attack", "shown": "效果额外打出攻击牌"},
	{"id": "effect_skill", "shown": "效果额外发动技能"}
]

## tag.type 9 项标准枚举
const TAG_TYPES: Array = [
	{"id": "attack_tag", "shown": "攻击牌标签"},
	{"id": "buff_tag", "shown": "状态标签"},
	{"id": "effect_tag", "shown": "效果标签"},
	{"id": "event_tag", "shown": "事件牌标签"},
	{"id": "master_tag", "shown": "御主标签"},
	{"id": "situation_tag", "shown": "局势牌标签"},
	{"id": "skill_tag", "shown": "技能牌标签"},
	{"id": "servant_tag", "shown": "从者标签"},
	{"id": "others_tag", "shown": "其他标签"}
]

## select_location.target_slot 3 项枚举
const LOCATION_TARGET_SLOTS: Array = [
	{"id": "", "shown": "默认可用席位"},
	{"id": "unlimited", "shown": "无人数上限席位"},
	{"id": "move_target", "shown": "可移动目标席位"}
]

## skip_phase.phase_name 4 项短名枚举
const PHASE_NAMES: Array = [
	{"id": "prepare", "shown": "准备阶段"},
	{"id": "outpost", "shown": "前哨阶段"},
	{"id": "action", "shown": "行动阶段"},
	{"id": "battle", "shown": "战斗阶段"}
]

## restrict_abilities.phase_mids 4 项完整阶段名枚举
const PHASE_MIDS: Array = [
	{"id": "prepare_phase", "shown": "准备阶段（prepare_phase）"},
	{"id": "outpost_phase", "shown": "前哨阶段（outpost_phase）"},
	{"id": "action_phase", "shown": "行动阶段（action_phase）"},
	{"id": "battle_phase", "shown": "战斗阶段（battle_phase）"}
]

## 卡牌关键词（对应 ApplyCardKeywords.TRUE_NAME_RELEASE）
const CARD_KEYWORDS: Array = [
	{"id": "true_name_release", "shown": "真名解放（打出时自动解放真名）", "source": "ApplyCardKeywords.gd"}
]

## 玩家数据中初值为 null 但语义为数字/BaseNumber 的键
const PLAYER_NULLABLE_NUMBER_KEYS: Array = [
	"hand_limit",
	"magic_limit",
	"score_min"
]

## 已知魔力来源（动态反射 MapData._magic_source 的静态兜底）
const KNOWN_MAGIC_SOURCES: Array = [
	{"id": "workshop", "shown": "工坊（workshop）"}
]

## 运行期引擎自动注入的内部形参名（不对卡牌作者暴露）
const HIDDEN_INTERNAL_PARAMS: Array = [
	"context",
	"source_context",
	"expected_player",
	"expected_magic"
]

## 仅限引擎内部调用、不对卡牌作者暴露的操作名
const HIDDEN_INTERNAL_OPS: Array = [
	"pay_magic"
]


static func tag_type_ids() -> Array:
	return _ids_of(TAG_TYPES)


static func location_target_slot_ids() -> Array:
	return _ids_of(LOCATION_TARGET_SLOTS)


static func builtin_effect_ids() -> Array:
	return _ids_of(BUILTIN_RULE_EFFECTS)


static func payment_purpose_ids() -> Array:
	return _ids_of(PAYMENT_PURPOSES)


static func _ids_of(rows: Array) -> Array:
	var out: Array = []
	for item in rows:
		out.append(str(item.id))
	return out
