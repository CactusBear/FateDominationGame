class_name BoardPowerQuery
extends RefCounted

const ParameterResolver = preload("res://scripts/system/parameter_resolver.gd")

#Pure evaluation scope for explicitly declared board power expressions.
#Never activates effects, changes global context, writes cards, or records logs.
#Only the audited read-only operations below are accepted; unknown descriptors fail closed.
const READERS := {
	"get_property": preload("res://scripts/system/operations/GetProperty.gd"),
	"get_map_area_by_name": preload("res://scripts/system/operations/GetMapAreaByName.gd"),
	"get_players_in_map_area": preload("res://scripts/system/operations/GetPlayersInMapArea.gd"),
	"merge_arrays": preload("res://scripts/system/operations/MergeArrays.gd"),
	"calculate_number": preload("res://scripts/system/operations/CalculateNumber.gd"),
	"match_func": preload("res://scripts/system/operations/MatchFunc.gd"),
	"if_func": preload("res://scripts/system/operations/IfFunc.gd"),
	"if_else_func": preload("res://scripts/system/operations/IfElseFunc.gd"),
	"is_null": preload("res://scripts/system/operations/IsNull.gd"),
	"not_func": preload("res://scripts/system/operations/NotFunc.gd"),
	"and_func": preload("res://scripts/system/operations/AndFunc.gd"),
	"get_rank_by_data_number": preload("res://scripts/system/operations/GetRankByDataNumber.gd"),
	"get_shared_attack_attribute": preload("res://scripts/system/operations/GetSharedAttackAttribute.gd"),
	"get_player_played_cards": preload("res://scripts/system/operations/GetPlayerPlayedCards.gd"),
	"get_effective_location_benefit": preload("res://scripts/system/operations/GetEffectiveLocationBenefit.gd"),
	"get_player_location_benefit": preload("res://scripts/system/operations/GetPlayerLocationBenefit.gd"),
	"get_attack_printed_power": preload("res://scripts/system/operations/GetAttackPrintedPower.gd"),
	"is_true_name_released": preload("res://scripts/system/operations/IsTrueNameReleased.gd"),
}
var variables:Dictionary = {}
const SPECIAL_DESCRIPTORS := ["area_benefit_factor", "foreach_func", "store_value", "get_eff_source_card", "log_exists", "power_contribution", "attack_power_contribution", "card_power_contribution"]

static var _reader_arg_counts: Dictionary = {}

static func supports_descriptor(name: String) -> bool:
	return READERS.has(name) or SPECIAL_DESCRIPTORS.has(name)

var effect:BaseEffect
var player_id:int
var modifiers:Array = []
var played_cards_view:Array = []
var concealed_overrides:Dictionary = {}

static func total(id:int, preview_cards:Array = [], preview_hidden:Array = []) -> int:
	return int(breakdown(id, preview_cards, preview_hidden).get("total", 0))

static func breakdown(id:int, preview_cards:Array = [], preview_hidden:Array = [], preview_power:int = 0) -> Dictionary:
	if not GameData.player_data_library.has(id):
		return {"total": 0, "entries": []}
	#Keep object identity but never append to the real zone or change card concealment.
	var played:Array = []
	for card in GameData.player_data_library[id].played_cards:
		if not played.has(card): played.append(card)
	var hidden:Dictionary = {}
	for index in range(preview_cards.size()):
		var card = preview_cards[index]
		if not card is BaseHandCard or played.has(card): continue
		played.append(card)
		hidden[card] = bool(preview_hidden[index]) if index < preview_hidden.size() else card._is_concealed
	var cards:Array = []
	if MapData.active_situation != null: cards.append(MapData.active_situation)
	for area in MapData.areas: cards.append_array(area._events)
	var query = BoardPowerQuery.new()
	query.player_id = id
	query.played_cards_view = played
	query.concealed_overrides = hidden
	for source in cards:
		if source._is_concealed: continue
		for eff in source._effects:
			if eff._power_query.is_empty(): continue
			query.effect = eff
			query.variables.clear()
			query.evaluate(eff._power_query)
	var data:Dictionary = GameData.player_data_library[id]
	var subtotal:int = data.power.number + data.total_power_bonus.number + preview_power
	var benefit:int = GetEffectiveLocationBenefit.new().exec(id)
	var result := preload("res://scripts/system/power_modifiers.gd").resolve(id, played.filter(query.counts_power), query.modifiers, benefit, subtotal)
	result["location_benefit"] = benefit
	return result

func _declare(spec:Dictionary) -> void:
	var source = effect.get_from()
	spec.merge({"source":source, "effect":effect, "kind":"event" if source is BaseEvent else "situation", "by":-1})
	modifiers.append(spec)

func counts_power(card) -> bool:
	if not card is BaseHandCard or not played_cards_view.has(card): return false
	return CardCountsPower.new().counts_when_played(card, bool(concealed_overrides.get(card, card._is_concealed)), player_id)

func shared_attack_attribute():
	var attacks:Array = []
	for card in played_cards_view:
		if card is BaseHandCard and counts_power(card): attacks.append(card)
	return GetSharedAttackAttribute.from_cards(attacks)

func evaluate(descriptors:Array):
	for desc in descriptors: evaluate_one(desc)

func resolve(value) -> Array:
	if value is Dictionary:
		if value.has("self_var"):
			var index:int = int(value.self_var)
			return [variables.has(index), variables.get(index)]
		if value.has("number_index"):
			var index:int = int(value.number_index)
			return [index >= 0 and index < effect.numbers.size(), effect.numbers[index] if index >= 0 and index < effect.numbers.size() else null]
		if value.has("option_quantity_index"):
			var index:int = int(value.option_quantity_index)
			if index < 0 or index >= effect._options.size() or not effect.has_option_quantity(index): return [false, null]
			return [true, effect.get_option_quantity(index)]
	return [true, value]

func evaluate_one(desc:Dictionary):
	var condition = resolve(desc.get("condition", true))
	if not condition[0] or not bool(number(condition[1]) if condition[1] is BaseNumber else condition[1]): return
	var name:String = str(desc.get("func_name", ""))
	var params:Array = []
	for raw in desc.get("parameters", []):
		var resolved := ParameterResolver.resolve(raw, name, params.size(), resolve)
		if not resolved[0]: return
		params.append(resolved[1])
	var result = null
	if name == "foreach_func":
		if params.size() < 2 or not params[1] is Array: return
		var slot:int = int(params[2]) if params.size() > 2 else 0
		var body:Array = params[0] if params[0] is Array else [params[0]]
		for item in params[1]:
			for entry in body:
				var nested:Dictionary = entry.duplicate()
				var raw_args:Array = entry.get("parameters", [])
				var args:Array = raw_args.duplicate()
				while args.size() <= slot: args.append(null)
				if args[slot] == null: args[slot] = item
				nested["parameters"] = args
				evaluate_one(nested)
	elif name == "store_value":
		result = params[0] if not params.is_empty() else null
	elif name == "get_eff_source_card":
		result = effect.from.get_ref() if effect.from is WeakRef else effect.from
	elif name == "log_exists":
		if params.is_empty() or params[0] == null: return
		var filter:Dictionary = params[1].duplicate(true) if params.size() > 1 else {}
		filter["actor"] = int(params[0])
		result = not GameLog.query(filter, params[2] if params.size() > 2 else 0, 1).is_empty()
	elif name == "power_contribution":
		if params.size() > 2 and params[2] != null and int(params[2]) == player_id:
			var final_value = number(params[3]) if params.size() > 3 else null
			_declare({"step":6 if final_value != null else 5, "set":final_value, "add":number(params[1])})
	elif name == "attack_power_contribution":
		if params.size() < 3 or params[2] == null or int(params[2]) != player_id: return
		_declare({"step":2, "attrs":params[0] if params[0] is Array else [], "add":number(params[1]),
			"target":params[3] if params.size() > 3 else null, "exclude":params[4] if params.size() > 4 else null,
			"category":str(params[5]) if params.size() > 5 else "", "minimum":int(params[6]) if params.size() > 6 else -1})
	elif name == "card_power_contribution":
		if params.size() < 4 or params[3] == null or int(params[3]) != player_id: return
		if counts_power(params[0]):
			_declare({"step":1, "target":params[0], "set":number(params[2]), "add":number(params[1]),
				"allowed":params[4] if params.size() > 4 and params[4] is Array else []})
	elif name == "get_attack_printed_power":
		if params.is_empty() or not params[0] is BaseHandCard: return
		result = params[0]._power
	elif READERS.has(name):
		#Malformed legacy foreach slots stay malformed rather than silently changing targets.
		#Do not call player readers with null/-1: those can create fallback player state.
		var player_slot:int = 1 if name == "get_rank_by_data_number" else 0
		if name in ["get_rank_by_data_number", "get_shared_attack_attribute", "get_player_played_cards", "get_player_location_benefit", "get_effective_location_benefit", "is_true_name_released"]:
			if params.size() <= player_slot or params[player_slot] == null or int(params[player_slot]) < 0: return
			if not GameData.player_data_library.has(int(params[player_slot])): return
		if name == "get_player_played_cards" and int(params[0]) == player_id:
			result = played_cards_view.duplicate()
		elif name == "get_shared_attack_attribute" and int(params[0]) == player_id:
			result = shared_attack_attribute()
		else:
			var reader = READERS[name].new()
			var count:int = 0
			if _reader_arg_counts.has(name):
				count = int(_reader_arg_counts[name])
			else:
				for method in reader.get_method_list():
					if method.name == "exec": count = method.args.size(); break
				_reader_arg_counts[name] = count
			#Foreach pads every descriptor, while native Callable ignores no surplus arguments.
			params.resize(mini(params.size(), count))
			result = reader.exec.callv(params)
	else:
		return
	var target:int = int(desc.get("var_index", -1))
	if target >= 0: variables[target] = result

static func number(value):
	return value.number if value is BaseNumber else value
