class_name AllOperations
extends RefCounted

#JSON里的func_name(下划线) -> 本表的键。加载时由LoadHelper.func_name_to_class_name转成类名。
#分类只用于查阅，不参与运行。效果结算仍按文件名动态load。

const QUERY_PLAYER := "query_player"
const QUERY_ZONE := "query_zone"
const QUERY_CARD := "query_card"
const QUERY_MAP := "query_map"
const QUERY_EFFECT := "query_effect"
const QUERY_LOG := "query_log"
const QUERY_COLLECTION := "query_collection"
const QUERY_COMPARE := "query_compare"
const EDIT_PLAYER := "edit_player"
const EDIT_CARD := "edit_card"
const EDIT_MAP := "edit_map"
const TRANSFER := "transfer"
const ACTION := "action"
const BUFF := "buff"
const EFFECT := "effect"
const CONSTRUCT := "construct"
const CONTROL := "control"
const MATH := "math"
const MESSAGE := "message"

const CATEGORY_SHOWN := {
	QUERY_PLAYER : "查询/玩家字段",
	QUERY_ZONE : "查询/玩家区域",
	QUERY_CARD : "查询/卡牌对象",
	QUERY_MAP : "查询/地图",
	QUERY_EFFECT : "查询/效果与时点",
	QUERY_LOG : "查询/历史日志",
	QUERY_COLLECTION : "查询/集合",
	QUERY_COMPARE : "查询/判断",
	EDIT_PLAYER : "改写/玩家数值",
	EDIT_CARD : "改写/卡牌",
	EDIT_MAP : "改写/地图",
	TRANSFER : "转移/区域",
	ACTION : "行动/出牌部署移动",
	BUFF : "状态/Buff败北",
	EFFECT : "效果/登记反制时点",
	CONSTRUCT : "构造",
	CONTROL : "控制流",
	MATH : "数值运算",
	MESSAGE : "提示/消息"
}

#键为JSON func_name。value: category, class, summary
const TABLE := {
	"restrict_abilities" : { "category": EFFECT, "class": "RestrictAbilities", "summary": "按时点类别限制目标能力，期限由数据声明" },
	"get_all_players_id" : { "category": QUERY_PLAYER, "class": "GetAllPlayersId", "summary": "全部玩家id" },
	"get_active_players_id" : { "category": QUERY_PLAYER, "class": "GetActivePlayersId", "summary": "当前顺位链中未出局玩家id" },
	"get_pl_id_using_eff" : { "category": QUERY_PLAYER, "class": "GetPlIdUsingEff", "summary": "当前效果归属玩家" },
	"get_player_name" : { "category": QUERY_PLAYER, "class": "GetPlayerName", "summary": "玩家名" },
	"get_player_master" : { "category": QUERY_PLAYER, "class": "GetPlayerMaster", "summary": "当前御主" },
	"get_player_servant" : { "category": QUERY_PLAYER, "class": "GetPlayerServant", "summary": "当前从者" },
	"get_player_lives" : { "category": QUERY_PLAYER, "class": "GetPlayerLives", "summary": "生命" },
	"get_data_number" : { "category": QUERY_PLAYER, "class": "GetDataNumber", "summary": "player_data数值或容器长度" },
	"get_player_data_value" : { "category": QUERY_PLAYER, "class": "GetPlayerDataValue", "summary": "player_data任意键原值" },
	"get_player_ids_by_data_value" : { "category": QUERY_PLAYER, "class": "GetPlayerIdsByDataValue", "summary": "按字段值找玩家" },
	"get_players_field" : { "category": QUERY_PLAYER, "class": "GetPlayersField", "summary": "收集各玩家同一字段" },
	"get_rank_by_data_number" : { "category": QUERY_PLAYER, "class": "GetRankByDataNumber", "summary": "按某数值字段排名" },
	"get_phase_order" : { "category": QUERY_PLAYER, "class": "GetPhaseOrder", "summary": "阶段顺位字段" },
	"get_current_round" : { "category": QUERY_PLAYER, "class": "GetCurrentRound", "summary": "当前回合" },
	"get_game_data_value" : { "category": QUERY_PLAYER, "class": "GetGameDataValue", "summary": "GameData任意字段" },
	"get_player_power_breakdown" : { "category": QUERY_PLAYER, "class": "GetPlayerPowerBreakdown", "summary": "按来源筛选后的合计威力" },

	"get_player_deck" : { "category": QUERY_ZONE, "class": "GetPlayerDeck", "summary": "牌库" },
	"get_player_discard" : { "category": QUERY_ZONE, "class": "GetPlayerDiscard", "summary": "弃牌堆" },
	"get_player_hand_cards" : { "category": QUERY_ZONE, "class": "GetPlayerHandCards", "summary": "手牌" },
	"get_player_played_cards" : { "category": QUERY_ZONE, "class": "GetPlayerPlayedCards", "summary": "场上已打出" },
	"get_player_master_skills" : { "category": QUERY_ZONE, "class": "GetPlayerMasterSkills", "summary": "御主技能区" },
	"get_player_servant_skills" : { "category": QUERY_ZONE, "class": "GetPlayerServantSkills", "summary": "从者技能列表" },
	"get_player_buffs" : { "category": QUERY_ZONE, "class": "GetPlayerBuffs", "summary": "玩家buff" },
	"get_player_command_spell" : { "category": QUERY_ZONE, "class": "GetPlayerCommandSpell", "summary": "令咒数组" },
	"get_pl_skills_side" : { "category": QUERY_ZONE, "class": "GetPlSkillsSide", "summary": "side.skills" },
	"get_pl_buffs_side" : { "category": QUERY_ZONE, "class": "GetPlBuffsSide", "summary": "side.buffs" },
	"get_pl_deck_side" : { "category": QUERY_ZONE, "class": "GetPlDeckSide", "summary": "side.deck" },
	"get_pl_discard_side" : { "category": QUERY_ZONE, "class": "GetPlDiscardSide", "summary": "side.discard" },
	"get_pl_command_spell_side" : { "category": QUERY_ZONE, "class": "GetPlCommandSpellSide", "summary": "side.command_spell" },
	"get_pl_master_side" : { "category": QUERY_ZONE, "class": "GetPlMasterSide", "summary": "side.master" },
	"get_pl_servant_side" : { "category": QUERY_ZONE, "class": "GetPlServantSide", "summary": "side.servant" },
	"get_pl_others_side" : { "category": QUERY_ZONE, "class": "GetPlOthersSide", "summary": "side.others" },
	"get_pl_attacks_out_game" : { "category": QUERY_ZONE, "class": "GetPlAttacksOutGame", "summary": "移出游戏的攻击" },
	"get_pl_skills_out_game" : { "category": QUERY_ZONE, "class": "GetPlSkillsOutGame", "summary": "移出游戏的技能" },
	"get_pl_buffs_out_game" : { "category": QUERY_ZONE, "class": "GetPlBuffsOutGame", "summary": "移出游戏的buff" },
	"get_pl_command_spell_out_game" : { "category": QUERY_ZONE, "class": "GetPlCommandSpellOutGame", "summary": "移出游戏的令咒" },
	"get_pl_master_out_game" : { "category": QUERY_ZONE, "class": "GetPlMasterOutGame", "summary": "移出游戏的御主" },
	"get_pl_servant_out_game" : { "category": QUERY_ZONE, "class": "GetPlServantOutGame", "summary": "移出游戏的从者" },
	"get_pl_others_out_game" : { "category": QUERY_ZONE, "class": "GetPlOthersOutGame", "summary": "移出游戏的其他" },
	"find_player_array_containing" : { "category": QUERY_ZONE, "class": "FindPlayerArrayContaining", "summary": "对象所在玩家区域数组" },

	"get_card_attributes" : { "category": QUERY_CARD, "class": "GetCardAttributes", "summary": "卡牌属性" },
	"get_attack_printed_cost" : { "category": QUERY_CARD, "class": "GetAttackPrintedCost", "summary": "攻击印刷费用" },
	"get_attack_printed_power" : { "category": QUERY_CARD, "class": "GetAttackPrintedPower", "summary": "攻击印刷威力" },
	"get_skill_printed_cost" : { "category": QUERY_CARD, "class": "GetSkillPrintedCost", "summary": "技能印刷费用" },
	"get_skill_printed_power" : { "category": QUERY_CARD, "class": "GetSkillPrintedPower", "summary": "技能印刷威力" },
	"get_printed_num" : { "category": QUERY_CARD, "class": "GetPrintedNum", "summary": "对象numbers指定下标" },
	"get_printed_nums" : { "category": QUERY_CARD, "class": "GetPrintedNums", "summary": "对象全部numbers" },
	"get_eff_source_card" : { "category": QUERY_CARD, "class": "GetEffSourceCard", "summary": "当前效果所属卡" },
	"card_counts_power" : { "category": QUERY_CARD, "class": "CardCountsPower", "summary": "此牌是否计入合计威力" },
	"card_has_effect" : { "category": QUERY_CARD, "class": "CardHasEffect", "summary": "卡上是否有指定效果名" },
	"has_attribute" : { "category": QUERY_CARD, "class": "HasAttribute", "summary": "卡是否含给定属性" },
	"get_cards_by_name_fr_arr" : { "category": QUERY_CARD, "class": "GetCardsByNameFrArr", "summary": "数组中按卡名取卡" },
	"get_cards_by_attributes_fr_arr" : { "category": QUERY_CARD, "class": "GetCardsByAttributesFrArr", "summary": "数组中按属性筛卡" },
	"get_cards_by_tag_fr_arr" : { "category": QUERY_CARD, "class": "GetCardsByTagFrArr", "summary": "数组中按tag_name筛对象" },
	"get_card_by_index_fr_arr" : { "category": QUERY_CARD, "class": "GetCardByIndexFrArr", "summary": "数组按下标取卡" },
	"get_objects_by_name_fr_arr" : { "category": QUERY_CARD, "class": "GetObjectsByNameFrArr", "summary": "数组中按_name取任意对象" },
	"get_buff_by_name_fr_arr" : { "category": QUERY_CARD, "class": "GetBuffByNameFrArr", "summary": "数组中按名取buff" },
	"get_by_tag" : { "category": QUERY_CARD, "class": "GetByTag", "summary": "全局objects按整份tag字典匹配" },
	"get_extreme_by_property" : { "category": QUERY_CARD, "class": "GetExtremeByProperty", "summary": "数组中某属性最大或最小的对象" },
	"filter_by_property" : { "category": QUERY_CARD, "class": "FilterByProperty", "summary": "数组中属性等于某值的对象" },
	"get_property" : { "category": QUERY_CARD, "class": "GetProperty", "summary": "读任意对象属性" },

	"get_location" : { "category": QUERY_MAP, "class": "GetLocation", "summary": "玩家地点" },
	"get_location_magic" : { "category": QUERY_MAP, "class": "GetLocationMagic", "summary": "地点魔力" },
	"get_location_benefit" : { "category": QUERY_MAP, "class": "GetLocationBenefit", "summary": "地点地利" },
	"get_effective_location_benefit" : { "category": QUERY_MAP, "class": "GetEffectiveLocationBenefit", "summary": "当前实际享有的地利(部署才算)" },
	"get_player_location_benefit" : { "category": QUERY_MAP, "class": "GetPlayerLocationBenefit", "summary": "玩家所在地印刷地利数" },
	"is_engaged" : { "category": QUERY_MAP, "class": "IsEngaged", "summary": "是否处于交战状态(与对手同处会发生战斗的战场)" },
	"get_location_map_area" : { "category": QUERY_MAP, "class": "GetLocationMapArea", "summary": "地点所属区域" },
	"get_map_area_by_name" : { "category": QUERY_MAP, "class": "GetMapAreaByName", "summary": "按名取区域" },
	"get_map_area_score" : { "category": QUERY_MAP, "class": "GetMapAreaScore", "summary": "区域竞争战果" },
	"get_map_area_score_need_win" : { "category": QUERY_MAP, "class": "GetMapAreaScoreNeedWin", "summary": "区域是否需战斗获胜" },
	"get_map_area_buffs" : { "category": QUERY_MAP, "class": "GetMapAreaBuffs", "summary": "区域buff" },
	"get_move_cost" : { "category": QUERY_MAP, "class": "GetMoveCost", "summary": "区域移动费用" },
	"get_move_target_location" : { "category": QUERY_MAP, "class": "GetMoveTargetLocation", "summary": "常规移动落点(满了返回null)" },
	"get_events" : { "category": QUERY_MAP, "class": "GetEvents", "summary": "区域事件" },
	"get_event_printed_score" : { "category": QUERY_MAP, "class": "GetEventPrintedScore", "summary": "事件印刷战果" },
	"get_situations" : { "category": QUERY_MAP, "class": "GetSituations", "summary": "当前局势" },
	"get_situation_printed_magic" : { "category": QUERY_MAP, "class": "GetSituationPrintedMagic", "summary": "局势印刷魔力" },
	"get_pls_in_location" : { "category": QUERY_MAP, "class": "GetPlsInLocation", "summary": "地点上的玩家列表" },
	"get_num_of_pl_in_map_area" : { "category": QUERY_MAP, "class": "GetNumOfPlInMapArea", "summary": "区域人数(读location._players)" },
	"get_players_in_same_area" : { "category": QUERY_MAP, "class": "GetPlayersInSameArea", "summary": "与某玩家同区域的玩家" },
	"get_players_in_map_area" : { "category": QUERY_MAP, "class": "GetPlayersInMapArea", "summary": "指定区域内的玩家" },
	"get_map_data_value" : { "category": QUERY_MAP, "class": "GetMapDataValue", "summary": "MapData任意字段(事件牌堆、局势牌堆等)" },

	"get_activating_eff" : { "category": QUERY_EFFECT, "class": "GetActivatingEff", "summary": "当前结算效果" },
	"get_effect_number" : { "category": QUERY_EFFECT, "class": "GetEffectNumber", "summary": "对象上某效果的数字" },
	"get_effect_using_nums" : { "category": QUERY_EFFECT, "class": "GetEffectUsingNums", "summary": "效果当前使用的数字" },
	"get_player_time_points" : { "category": QUERY_EFFECT, "class": "GetPlayerTimePoints", "summary": "玩家当前时点" },
	"player_buffs_have_effect" : { "category": QUERY_EFFECT, "class": "PlayerBuffsHaveEffect", "summary": "玩家激活buff是否含效果名" },
	"board_has_effect" : { "category": QUERY_EFFECT, "class": "BoardHasEffect", "summary": "全局面(局势+事件+区域buff)是否含效果名" },
	"map_area_has_effect" : { "category": QUERY_EFFECT, "class": "MapAreaHasEffect", "summary": "某战区是否含指定效果名" },
	"get_shared_attack_attribute" : { "category": QUERY_EFFECT, "class": "GetSharedAttackAttribute", "summary": "玩家场上攻击的共同属性，无则null" },
	"can_gain_magic" : { "category": QUERY_EFFECT, "class": "CanGainMagic", "summary": "能否从某来源获得魔力" },
	# log_filter 标出按实际数值匹配的日志条件参数，普通参数仍传递 BaseNumber 本身。
	"query_log" : { "category": QUERY_LOG, "class": "QueryLog", "log_filter": 0, "summary": "查游戏日志（历史事实）" },
	"record_log" : { "category": QUERY_LOG, "class": "RecordLog", "summary": "记录一条调用方声明的游戏事实" },
	"sum_log_data" : { "category": QUERY_LOG, "class": "SumLogData", "log_filter": 0, "summary": "日志里某数值字段求和" },
	"log_field_values" : { "category": QUERY_LOG, "class": "LogFieldValues", "log_filter": 0, "summary": "日志里某字段的值列成数组" },
	"is_true_name_released" : { "category": QUERY_LOG, "class": "IsTrueNameReleased", "summary": "查询当前真名是否解放" },
	"log_exists" : { "category": QUERY_LOG, "class": "LogExists", "log_filter": 1, "summary": "历史上有没有发生过符合条件的" },
	"get_round_battle_wins" : { "category": QUERY_LOG, "class": "GetRoundBattleWins", "summary": "本回合赢得几场战斗" },
	"get_area_round_winners" : { "category": QUERY_LOG, "class": "GetAreaRoundWinners", "summary": "本回合某战区战斗胜者名单" },
	"get_area_round_participants" : { "category": QUERY_LOG, "class": "GetAreaRoundParticipants", "summary": "本回合某战区实际参战者名单" },
	"when" : { "category": QUERY_EFFECT, "class": "When", "summary": "当前效果是否由指定时点触发" },

	"array_length" : { "category": QUERY_COLLECTION, "class": "ArrayLength", "summary": "数组或字典长度" },
	"is_in_array" : { "category": QUERY_COLLECTION, "class": "IsInArray", "summary": "元素是否在数组中" },
	"has" : { "category": QUERY_COLLECTION, "class": "Has", "summary": "数组/字典是否包含" },
	"get_dictionary_value" : { "category": QUERY_COLLECTION, "class": "GetDictionaryValue", "summary": "字典按键取值" },
	"array_difference" : { "category": QUERY_COLLECTION, "class": "ArrayDifference", "summary": "差集" },
	"merge_arrays" : { "category": QUERY_COLLECTION, "class": "MergeArrays", "summary": "合并最多四个数组" },
	"add_to_array" : { "category": QUERY_COLLECTION, "class": "AddToArray", "summary": "插入或追加元素" },
	"remove_from_array" : { "category": QUERY_COLLECTION, "class": "RemoveFromArray", "summary": "删除一个匹配元素" },
	"set_dictionary_value" : { "category": QUERY_COLLECTION, "class": "SetDictionaryValue", "summary": "字典按键写值" },

	"if_func" : { "category": QUERY_COMPARE, "class": "IfFunc", "summary": "两值是否相等" },
	"if_else_func" : { "category": QUERY_COMPARE, "class": "IfElseFunc", "summary": "按条件二选一返回值" },
	"compare_number" : { "category": QUERY_COMPARE, "class": "CompareNumber", "summary": "数值比较 -1/0/1" },
	"and_func" : { "category": QUERY_COMPARE, "class": "AndFunc", "summary": "逻辑与" },
	"or_func" : { "category": QUERY_COMPARE, "class": "OrFunc", "summary": "逻辑或" },
	"not_func" : { "category": QUERY_COMPARE, "class": "NotFunc", "summary": "逻辑非" },
	"match_func" : { "category": QUERY_COMPARE, "class": "MatchFunc", "summary": "值是否落在cases里" },
	"is_null" : { "category": QUERY_COMPARE, "class": "IsNull", "summary": "是否为null" },

	"edit_magic" : { "category": EDIT_PLAYER, "class": "EditMagic", "summary": "改魔力并派发时点" },
	"pay_magic" : { "category": EDIT_PLAYER, "class": "PayMagic", "summary": "按当时余额支付魔力，缺显式透支声明时不足拒绝" },
	"edit_score" : { "category": EDIT_PLAYER, "class": "EditScore", "summary": "改战果并派发时点" },
	"edit_lives" : { "category": EDIT_PLAYER, "class": "EditLives", "summary": "改生命" },
	"edit_power" : { "category": EDIT_PLAYER, "class": "EditPower", "summary": "改合计威力" },
	"edit_data_number" : { "category": EDIT_PLAYER, "class": "EditDataNumber", "summary": "改player_data里的BaseNumber字段" },
	"set_player_data" : { "category": EDIT_PLAYER, "class": "SetPlayerData", "summary": "覆盖player_data任意键" },
	"change_pl_order" : { "category": EDIT_PLAYER, "class": "ChangePlOrder", "summary": "轮转顺位" },
	"sync_power" : { "category": EDIT_PLAYER, "class": "SyncPower", "summary": "按场上牌重建合计威力" },
	"modify_attack_power_by_attribute" : { "category": EDIT_PLAYER, "class": "ModifyAttackPowerByAttribute", "summary": "按属性给合计威力加减" },
	"zero_attribute_power" : { "category": EDIT_PLAYER, "class": "ZeroAttributePower", "summary": "目标玩家某属性攻击威力按0计" },

	"edit_card_power" : { "category": EDIT_CARD, "class": "EditCardPower", "summary": "改卡威力并同步合计威力" },
	"edit_card_cost" : { "category": EDIT_CARD, "class": "EditCardCost", "summary": "改卡费用" },
	"edit_card_attributes" : { "category": EDIT_CARD, "class": "EditCardAttributes", "summary": "增删替换卡属性" },
	"set_card_concealed" : { "category": EDIT_CARD, "class": "SetCardConcealed", "summary": "明暗置并同步威力" },
	"close_card" : { "category": EDIT_CARD, "class": "CloseCard", "summary": "关闭已打出的牌" },
	"set_property" : { "category": EDIT_CARD, "class": "SetProperty", "summary": "写任意对象属性" },
	"flip_card_face" : { "category": EDIT_CARD, "class": "FlipCardFace", "summary": "双面卡切换到另一面" },

	"edit_location_magic" : { "category": EDIT_MAP, "class": "EditLocationMagic", "summary": "改地点魔力" },
	"edit_location_benefit" : { "category": EDIT_MAP, "class": "EditLocationBenefit", "summary": "改地点地利" },
	"edit_map_area_score" : { "category": EDIT_MAP, "class": "EditMapAreaScore", "summary": "改区域战果" },
	"edit_map_area_move_cost" : { "category": EDIT_MAP, "class": "EditMapAreaMoveCost", "summary": "改区域移动费用" },
	"add_map_area_events" : { "category": EDIT_MAP, "class": "AddMapAreaEvents", "summary": "给区域加事件" },
	"add_event_from_deck" : { "category": EDIT_MAP, "class": "AddEventFromDeck", "summary": "从事件牌堆取克隆体挂到区域" },
	"add_map_area_buff" : { "category": EDIT_MAP, "class": "AddMapAreaBuff", "summary": "给区域加buff" },
	"add_situations" : { "category": EDIT_MAP, "class": "AddSituations", "summary": "加入局势" },
	"set_location" : { "category": EDIT_MAP, "class": "SetLocation", "summary": "设置玩家地点" },
	"remove_from_board" : { "category": EDIT_MAP, "class": "RemoveFromBoard", "summary": "把御主移出版图(回合结束)" },
	"set_map_area_can_move_to" : { "category": EDIT_MAP, "class": "SetMapAreaCanMoveTo", "summary": "改区域能否常规进入并记基线" },
	"restore_map_area_move_flags" : { "category": EDIT_MAP, "class": "RestoreMapAreaMoveFlags", "summary": "按基线还原区域进入开关" },
	"set_location_pl_num_limit" : { "category": EDIT_MAP, "class": "SetLocationPlNumLimit", "summary": "改地点席位上限并记基线" },
	"restore_location_pl_num_limits" : { "category": EDIT_MAP, "class": "RestoreLocationPlNumLimits", "summary": "按基线还原地点席位上限" },
	"restore_location_benefits" : { "category": EDIT_MAP, "class": "RestoreLocationBenefits", "summary": "按基线还原地点地利" },
	"add_map_area" : { "category": EDIT_MAP, "class": "AddMapArea", "summary": "按数据新增战区并接入地图" },
	"set_battle_result" : { "category": EDIT_MAP, "class": "SetBattleResult", "summary": "改写本回合某战场的胜负" },

	"draw_card_from_pl_deck_to_hand" : { "category": TRANSFER, "class": "DrawCardFromPlDeckToHand", "summary": "从牌库抽到手数" },
	"reshuffle_discard" : { "category": TRANSFER, "class": "ReshuffleDiscard", "summary": "玩家牌堆耗尽时把玩家弃牌堆洗成新牌堆" },
	"reshuffle_event_discard" : { "category": TRANSFER, "class": "ReshuffleEventDiscard", "summary": "事件牌堆耗尽时把事件弃牌堆洗成新事件牌堆" },
	"draw_card_by_card" : { "category": TRANSFER, "class": "DrawCardByCard", "summary": "指定卡在两数组间移动" },
	"draw_card_by_index" : { "category": TRANSFER, "class": "DrawCardByIndex", "summary": "按下标在两数组间移动" },
	"add_skill_to_skill_zone" : { "category": TRANSFER, "class": "AddSkillToSkillZone", "summary": "技能进技能区并登记效果" },
	"discard_played_cards" : { "category": TRANSFER, "class": "DiscardPlayedCards", "summary": "回合结束清理场上牌" },

	"play_attack" : { "category": ACTION, "class": "PlayAttack", "summary": "打出攻击" },
	"play_skill" : { "category": ACTION, "class": "PlaySkill", "summary": "打出技能" },
	"add_attack" : { "category": ACTION, "class": "AddAttack", "summary": "把攻击加入攻击组合(不计费用与出牌上限，不算打出)" },
	"add_skill" : { "category": ACTION, "class": "AddSkill", "summary": "把技能加入攻击组合(不计常规出牌上限，不算打出)" },
	"deploy" : { "category": ACTION, "class": "Deploy", "summary": "部署到地点" },
	"move" : { "category": ACTION, "class": "Move", "summary": "常规移动并扣魔力" },
	"move_location" : { "category": ACTION, "class": "MoveLocation", "summary": "只改位置并返回费用" },
	"deal_player_cards" : { "category": ACTION, "class": "DealPlayerCards", "summary": "给某玩家(重)发从者牌" },
	"refill_hand" : { "category": ACTION, "class": "RefillHand", "summary": "把玩家手牌补充到上限" },
	"played_cards" : { "category": ACTION, "class": "PlayedCards", "summary": "派发出牌时点" },
	"end_game" : { "category": ACTION, "class": "EndGame", "summary": "立刻结束对局并指定胜者" },
	"edit_total_rounds" : { "category": ACTION, "class": "EditTotalRounds", "summary": "改总回合数(只改数字，不推进回合、不判终局)" },
	"end_current_phase" : { "category": ACTION, "class": "EndCurrentPhase", "summary": "结束当前阶段(整根撤销这张牌的效果后结束阶段；需运行时保护)" },
	"skip_phase" : { "category": ACTION, "class": "SkipPhase", "summary": "登记某回合跳过某阶段(只登记，不推进；被跳阶段整个不发生)" },
	"add_player" : { "category": ACTION, "class": "AddPlayer", "summary": "新建分身棋子/NPC等玩家条目" },

	"manage_buff" : { "category": BUFF, "class": "ManageBuff", "summary": "给玩家加或删buff" },
	"defeat" : { "category": BUFF, "class": "Defeat", "summary": "赋予败北" },
	"awaken_skill" : { "category": EDIT_CARD, "class": "AwakenSkill", "summary": "觉醒技能并通知解锁时点" },
	"remove_defeat" : { "category": BUFF, "class": "RemoveDefeat", "summary": "移除所有败北" },

	"register_object_effects" : { "category": EFFECT, "class": "RegisterObjectEffects", "summary": "登记对象上的效果" },
	"unregister_object_effects" : { "category": EFFECT, "class": "UnregisterObjectEffects", "summary": "取消登记对象上的效果" },
	"transfer_object_effects" : { "category": EFFECT, "class": "TransferObjectEffects", "summary": "把对象上的效果改归另一名玩家" },
	"counter" : { "category": EFFECT, "class": "Counter", "summary": "反制效果或其中一个func" },
	"close_time_point" : { "category": EFFECT, "class": "CloseTimePoint", "summary": "关闭时点" },
	# deferred 为从 0 开始的声明参数位置。整个槽仍可引用变量，内部引用留给子脚本执行时解析。
	"schedule_effect_on_time_point" : { "category": EFFECT, "class": "ScheduleEffectOnTimePoint", "deferred": [1], "summary": "登记一次性延迟效果" },
	"emit_time_point" : { "category": EFFECT, "class": "EmitTimePoint", "summary": "派发时点" },
	"queue_optional_effect_for_players" : { "category": EFFECT, "class": "QueueOptionalEffectForPlayers", "deferred": [1, 4], "summary": "为多名玩家分别排入可选效果" },
	"build_effect" : { "category": EFFECT, "class": "BuildEffect", "deferred": [0], "summary": "按效果数据新建效果，不挂载不登记" },
	"activate_effect" : { "category": EFFECT, "class": "ActivateEffect", "summary": "让已有效果作为某玩家的一次使用进入结算" },
	"cancel_pending_action" : { "category": EFFECT, "class": "CancelPendingAction", "summary": "取消即将发生的动作" },
	"edit_pending_action" : { "category": EFFECT, "class": "EditPendingAction", "summary": "改写即将发生动作的数值" },
	"get_pending_action_value" : { "category": EFFECT, "class": "GetPendingActionValue", "summary": "读取即将发生动作携带的值" },
	"ask_player_option" : { "category": CONTROL, "class": "AskPlayerOption", "deferred": [0], "summary": "执行到这一步时让玩家选一项" },
	"ask_player_number" : { "category": CONTROL, "class": "AskPlayerNumber", "summary": "执行到这一步时让玩家在区间内选一个数" },
	"ask_players_secret_option" : { "category": CONTROL, "class": "AskPlayersSecretOption", "deferred": [1], "summary": "多名玩家各自秘密选一项" },
	"release_true_name" : { "category": ACTION, "class": "ReleaseTrueName", "summary": "真名解放并展示技能牌" },
	"apply_card_keywords" : { "category": ACTION, "class": "ApplyCardKeywords", "summary": "结算一张牌的词条规则" },
	"get_player_total_power" : { "category": QUERY_PLAYER, "class": "GetPlayerTotalPower", "summary": "查玩家合计威力及构成" },
	"hide_true_name" : { "category": ACTION, "class": "HideTrueName", "summary": "隐藏真名并盖回技能牌" },

	"create_buff" : { "category": CONSTRUCT, "class": "CreateBuff", "summary": "新建buff" },
	"create_base_number" : { "category": CONSTRUCT, "class": "CreateBaseNumber", "summary": "新建数字" },
	"create_func" : { "category": CONSTRUCT, "class": "CreateFunc", "deferred": [1], "summary": "按操作名和参数新建BaseFunc，不执行" },
	"clone_object" : { "category": CONSTRUCT, "class": "CloneObject", "summary": "复制对象，不放进区域" },
	"create_card" : { "category": CONSTRUCT, "class": "CreateCard", "summary": "按内部名从卡库新建一张牌，不放进区域" },
	"build_card" : { "category": CONSTRUCT, "class": "BuildCard", "deferred": [0], "summary": "按完整卡牌数据新建一张自定义牌，不放进区域" },
	"location" : { "category": CONSTRUCT, "class": "Location", "summary": "新建地点" },
	"tag" : { "category": CONSTRUCT, "class": "Tag", "summary": "新建tag字典" },
	"shuffle_array" : { "category": QUERY_COLLECTION, "class": "ShuffleArray", "summary": "就地洗乱数组" },

	"for_func" : { "category": CONTROL, "class": "ForFunc", "deferred": [0], "summary": "按次数执行" },
	"foreach_func" : { "category": CONTROL, "class": "ForeachFunc", "deferred": [0], "summary": "遍历数组执行" },
	"store_value" : { "category": CONTROL, "class": "StoreValue", "summary": "透传参数供循环体存self_var" },
	"while_func" : { "category": CONTROL, "class": "WhileFunc", "deferred": [0, 1], "summary": "条件循环" },
	"do_nothing" : { "category": CONTROL, "class": "DoNothing", "summary": "空操作" },

	"set_number" : { "category": MATH, "class": "SetNumber", "summary": "给原数字赋值，保留修改限制与变化记录" },
	"edit_num_and_return" : { "category": MATH, "class": "EditNumAndReturn", "summary": "就地加减乘并返回原对象" },
	"calculate_number" : { "category": MATH, "class": "CalculateNumber", "summary": "运算后返回新数字，不改原值" },
	"random_int" : { "category": MATH, "class": "RandomInt", "summary": "随机整数" },
	"random_float" : { "category": MATH, "class": "RandomFloat", "summary": "随机浮点" },
	"format_resource_change" : { "category": MESSAGE, "class": "FormatResourceChange", "summary": "将资源增减整理为文字，不发布消息" },
	"format_player_results" : { "category": MESSAGE, "class": "FormatPlayerResults", "summary": "将玩家结果整理为文字，不发布消息" },
	"show_message" : { "category": MESSAGE, "class": "ShowMessage", "summary": "产生一条提示消息" },
	"show_cards" : { "category": MESSAGE, "class": "ShowCards", "summary": "把一组牌展示给指定玩家看" }
}


# 常规出牌使用的原语显式声明依赖，供冻结/打包扫描；类名仍由 TABLE 决定。
const _OPERATION_SCRIPTS := {
	"RemoveFromArray":preload("res://scripts/system/operations/RemoveFromArray.gd"),
	"AddToArray":preload("res://scripts/system/operations/AddToArray.gd"),
	"SetProperty":preload("res://scripts/system/operations/SetProperty.gd"),
	"RecordLog":preload("res://scripts/system/operations/RecordLog.gd")
}


# 仅创建原语实例，不经过效果执行器，不新增预算、日志或事务边界。
static func create_instance_of(func_name:String) -> RefCounted:
	return _OPERATION_SCRIPTS[get_class_name_of(func_name)].new()


static func get_entry(func_name:String) -> Dictionary:
	return TABLE.get(func_name, {})


static func get_class_name_of(func_name:String) -> String:
	var entry = get_entry(func_name)
	return entry.get("class", "")


static func get_category(func_name:String) -> String:
	var entry = get_entry(func_name)
	return entry.get("category", "")


static func get_by_category(category:String) -> Dictionary:
	var result:Dictionary = {}
	for func_name in TABLE.keys():
		var entry:Dictionary = TABLE[func_name]
		if entry.get("category", "") == category:
			result[func_name] = entry
	return result


static func get_all_func_names() -> Array:
	return TABLE.keys()
