extends RefCounted

const Schema = preload("res://scripts/match/replay_state_schema.gd")

# 只分配未登记实例，不执行规则；构造默认占位随后全部由表中字段替换。
static func create(type_name:String, operation:String = "") -> Object:
	match type_name:
		"BaseObject": return BaseObject.new()
		"BaseNumber": return BaseNumber.new(0)
		"BaseCard": return BaseCard.new()
		"BaseHandCard": return BaseHandCard.new()
		"BaseSkill": return BaseSkill.new("","",[],null,null,false,[],false)
		"BaseAttack": return BaseAttack.new("","",[],null,null,[],false)
		"BaseEvent": return BaseEvent.new("","",null,[],false)
		"BaseSituation": return BaseSituation.new("","",null,[],false)
		"BaseMaster": return BaseMaster.new("","","","","",false)
		"BaseServant": return BaseServant.new("","","","","",false)
		"BaseBuff": return BaseBuff.new("","",false)
		"BaseEffect": return BaseEffect.new("",[],0,false,false,false)
		"BaseLocation": return BaseLocation.new(null,null)
		"BaseMapArea": return BaseMapArea.new("")
		"BaseFunc":
			var script = LoadHelper.registered_script(operation)
			if script == null: return null
			var instance = script.new()
			var function := BaseFunc.new(Callable(instance,"exec"),[])
			function._instance = instance
			function._name = operation
			return function
	return null

# 输入已由表校验器核类型；这里仍限定精确脚本、字段归属和显式写入站。
static func write(object:Object, owner:String, name:String, value) -> bool:
	var actual:String = Schema.script_name(object.get_script())
	if not Schema.inherits_type(actual,owner) or not Schema.known_field(owner,name): return false
	match owner + "." + name:
		"BaseObject.from": object.from = value
		"BaseObject._name": object._name = value
		"BaseObject._shown_name": object._shown_name = value
		"BaseObject.tags": object.tags = value
		"BaseObject.tag": object.tag = value
		"BaseObject.numbers": object.numbers = value
		"BaseObject._values": object._values = value
		"BaseObject._alias_names": object._alias_names = value
		"BaseObject.effect_numbers": object.effect_numbers = value
		"BaseObject._zoom_kind": object._zoom_kind = value
		"BaseObject._zoom_kinds": object._zoom_kinds = value
		"BaseNumber.number": object.number = value
		"BaseNumber.is_float": object.is_float = value
		"BaseNumber.can_change": object.can_change = value
		"BaseNumber.is_pure_number": object.is_pure_number = value
		"BaseCard._card_img": object._card_img = value
		"BaseCard._card_back_img": object._card_back_img = value
		"BaseCard._effects": object._effects = value
		"BaseCard._attributes": object._attributes = value
		"BaseCard._is_concealed": object._is_concealed = value
		"BaseCard._is_revealed": object._is_revealed = value
		"BaseCard._relate_buff": object._relate_buff = value
		"BaseCard._keywords": object._keywords = value
		"BaseCard._initial_zone": object._initial_zone = value
		"BaseCard._initial_count": object._initial_count = value
		"BaseCard._attached_cards": object._attached_cards = value
		"BaseCard._faces": object._faces = value
		"BaseCard._face_index": object._face_index = value
		"BaseCard._text_disabled": object._text_disabled = value
		"BaseHandCard._cost": object._cost = value
		"BaseHandCard._power": object._power = value
		"BaseHandCard._is_activating": object._is_activating = value
		"BaseHandCard._is_closed": object._is_closed = value
		"BaseHandCard._cost_discount": object._cost_discount = value
		"BaseHandCard._play_requirements": object._play_requirements = value
		"BaseHandCard._shown_notes": object._shown_notes = value
		"BaseHandCard._need_extra_play": object._need_extra_play = value
		"BaseHandCard._modification_history": object._modification_history = value
		"BaseSkill._ignore_limit": object._ignore_limit = value
		"BaseSkill._is_awakened": object._is_awakened = value
		"BaseAttack._category": object._category = value
		"BaseEvent._score": object._score = value
		"BaseSituation._magic": object._magic = value
		"BaseMaster._header_img": object._header_img = value
		"BaseMaster._master_card_img": object._master_card_img = value
		"BaseMaster._command_spell_img": object._command_spell_img = value
		"BaseMaster._card_back_img": object._card_back_img = value
		"BaseMaster._effects": object._effects = value
		"BaseMaster._specials": object._specials = value
		"BaseMaster._upgrade_skill": object._upgrade_skill = value
		"BaseMaster._other_things": object._other_things = value
		"BaseServant._servant_class": object._servant_class = value
		"BaseServant._header_img": object._header_img = value
		"BaseServant._servant_card_img": object._servant_card_img = value
		"BaseServant._card_back_img": object._card_back_img = value
		"BaseServant._effects": object._effects = value
		"BaseServant._specials": object._specials = value
		"BaseBuff._buff_img": object._buff_img = value
		"BaseBuff._buff_level": object._buff_level = value
		"BaseBuff._effects": object._effects = value
		"BaseBuff._related_effect_names": object._related_effect_names = value
		"BaseBuff._is_active": object._is_active = value
		"BaseBuff._self_vars": object._self_vars = value
		"BaseEffect._power_query": object._power_query = value
		"BaseEffect._time_points": object._time_points = value
		"BaseEffect._time_points_require_all": object._time_points_require_all = value
		"BaseEffect._funcs": object._funcs = value
		"BaseEffect._is_pure_passive": object._is_pure_passive = value
		"BaseEffect._reveal_source_on_effect": object._reveal_source_on_effect = value
		"BaseEffect._activation_prompt": object._activation_prompt = value
		"BaseEffect._source_bound": object._source_bound = value
		"BaseEffect._expire_time_points": object._expire_time_points = value
		"BaseEffect._need_activate": object._need_activate = value
		"BaseEffect._allow_while_concealed": object._allow_while_concealed = value
		"BaseEffect._is_residue": object._is_residue = value
		"BaseEffect._self_vars": object._self_vars = value
		"BaseEffect._priority": object._priority = value
		"BaseEffect._using_numbers": object._using_numbers = value
		"BaseEffect._cost": object._cost = value
		"BaseEffect._once_per_game": object._once_per_game = value
		"BaseEffect._is_manual": object._is_manual = value
		"BaseEffect._disabled": object._disabled = value
		"BaseEffect._options": object._options = value
		"BaseEffect._max_choices": object._max_choices = value
		"BaseEffect._max_total_uses": object._max_total_uses = value
		"BaseEffect._chosen_selection": object._chosen_selection = value
		"BaseEffect._option_use_counts": object._option_use_counts = value
		"BaseEffect._option_quantities": object._option_quantities = value
		"BaseEffect._reset_counts_each_round": object._reset_counts_each_round = value
		"BaseEffect._consumes_source_resource": object._consumes_source_resource = value
		"BaseEffect._remove_after_trigger": object._remove_after_trigger = value
		"BaseEffect._selected_cards": object._selected_cards = value
		"BaseEffect._selected_location": object._selected_location = value
		"BaseEffect._selected_players": object._selected_players = value
		"BaseEffect._selected_player": object._selected_player = value
		"BaseEffect._trigger_player_id": object._trigger_player_id = value
		"BaseEffect._event_player_id": object._event_player_id = value
		"BaseEffect._trigger_time_points": object._trigger_time_points = value
		"BaseFunc._parameters": object._parameters = value
		"BaseFunc._var_index": object._var_index = value
		"BaseFunc._func_used": object._func_used = value
		"BaseFunc._if_affect_power": object._if_affect_power = value
		"BaseFunc._priority": object._priority = value
		"BaseFunc._func_target_player": object._func_target_player = value
		"BaseFunc._func_target_property": object._func_target_property = value
		"BaseFunc._condition": object._condition = value
		"BaseFunc._self_var_index": object._self_var_index = value
		"BaseFunc._method_name": object._method_name = value
		"BaseLocation.from": object.from = value
		"BaseLocation._players": object._players = value
		"BaseLocation._magic": object._magic = value
		"BaseLocation._printed_magic": object._printed_magic = value
		"BaseLocation._benefit": object._benefit = value
		"BaseLocation._printed_benefit": object._printed_benefit = value
		"BaseLocation._pl_num_limit": object._pl_num_limit = value
		"BaseLocation._printed_pl_num_limit": object._printed_pl_num_limit = value
		"BaseLocation._will_move_to": object._will_move_to = value
		"BaseLocation._can_deploy": object._can_deploy = value
		"BaseLocation._placed_cards": object._placed_cards = value
		"BaseMapArea.from": object.from = value
		"BaseMapArea._locations": object._locations = value
		"BaseMapArea._area_name": object._area_name = value
		"BaseMapArea._area_id": object._area_id = value
		"BaseMapArea._display_name": object._display_name = value
		"BaseMapArea._area_aliases": object._area_aliases = value
		"BaseMapArea._edges": object._edges = value
		"BaseMapArea._events": object._events = value
		"BaseMapArea._score": object._score = value
		"BaseMapArea._score_need_win": object._score_need_win = value
		"BaseMapArea._printed_score": object._printed_score = value
		"BaseMapArea._buffs": object._buffs = value
		"BaseMapArea._linked_map_area": object._linked_map_area = value
		"BaseMapArea._move_cost": object._move_cost = value
		"BaseMapArea._printed_move_cost": object._printed_move_cost = value
		"BaseMapArea._can_move_to": object._can_move_to = value
		"BaseMapArea._printed_can_move_to": object._printed_can_move_to = value
		"BaseMapArea._can_deploy": object._can_deploy = value
		"BaseMapArea._magic_source": object._magic_source = value
		"BaseMapArea._battle_override": object._battle_override = value
		_: return false
	return true

# PREDELETE时不再调用已归零的持有者实例方法，清理只消费其私有映射。
static func release_graph(objects:Dictionary, globals:Dictionary) -> void:
	for value in objects.values():
		if value is Object: detach(value)
	for value in objects.values():
		if (value is Array or value is Dictionary) and not value.is_read_only(): value.clear()
	globals.clear()
	objects.clear()

# 只处理私有新图，不调del/unregister，也不写标量以免触发停用等规则回调。
static func detach(object:Object) -> void:
	for field in Schema.object_fields(object):
		var value = field[1]
		if not (value is Array or value is Dictionary or value is Object): continue
		var parts:PackedStringArray = field[0].split(".",false,1)
		var empty = [] if value is Array else ({} if value is Dictionary else null)
		write(object,parts[0],parts[1],empty)
	if object is BaseFunc:
		object._func = Callable()
		object._definition_callable = Callable()
		object._instance = null
