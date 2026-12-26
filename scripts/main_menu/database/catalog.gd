extends RefCounted

const Definitions = preload("res://scripts/main_menu/database/definitions.gd")
var definitions := Definitions.new()

## 只读取定义。对局加载器会创建效果、更新全局模板并写缓存，不在这里调用。
const ROOTS := {
	"masters": "御主", "servants": "从者", "attacks": "攻击牌",
	"events": "事件牌", "situations": "局势牌", "command_spells": "令咒",
}
const FIELDS := {
	"御主": ["master_name", "shown_master_name", "master_card_img"],
	"从者": ["servant_name", "shown_servant_name", "servant_card_img"],
	"攻击牌": ["attack_name", "shown_attack_name", "attack_card_img"],
	"技能牌": ["skill_name", "shown_skill_name", "skill_card_img"],
	"升华技": ["skill_name", "shown_skill_name", "skill_card_img"],
	"附带物": ["thing_name", "shown_thing_name", "card_img"],
}
const COMMON := ["card_name", "shown_name", "card_img"]
const BACK_TYPES := {
	"御主": "master", "从者": "servant", "攻击牌": "attack", "技能牌": "skill",
	"升华技": "upgrade_skill", "附带物": "skill", "令咒": "command_spell",
	"事件牌": "event", "局势牌": "situation",
}
const EMBEDDED := {
	"specials/SKILLS": "技能牌", "specials/ATTACKS": "攻击牌",
	"upgrade_skill": "升华技", "other_master_things": "附带物",
}

var cards: Array[Dictionary] = []
var problems: PackedStringArray = []
var _characters := {}

func scan(root: String) -> void:
	cards.clear()
	problems.clear()
	_characters.clear()
	definitions.scan(root, problems)
	for folder in ROOTS:
		_scan_folder(root.path_join(folder), ROOTS[folder])

func _scan_folder(path: String, kind: String) -> void:
	var folder := DirAccess.open(path)
	if folder == null:
		problems.append(path)
		return
	for file in folder.get_files():
		if file.get_extension().to_lower() == "json":
			_read(path.path_join(file), kind)
	for child in folder.get_directories():
		if not folder.is_link(child):
			_scan_folder(path.path_join(child), kind)

func _read(path: String, kind: String) -> void:
	var file := FileAccess.open(path, FileAccess.READ)
	var parser := JSON.new()
	if file == null or parser.parse(file.get_as_text()) != OK or not parser.data is Dictionary:
		problems.append(path)
		return
	var data: Dictionary = parser.data
	definitions.include_card(path, data)
	var root := _add(path, kind, data)
	if kind not in ["御主", "从者"] or root.is_empty():
		return
	_characters[path] = root
	for pointer in EMBEDDED:
		var items: Variant = data
		for key in pointer.split("/"):
			items = items.get(key) if items is Dictionary else null
		if not items is Array:
			continue
		for index in items.size():
			# 牌组内的字符串是对已有模板的引用，不产生新定义。
			if items[index] is String and pointer == "specials/ATTACKS":
				continue
			var location := "/%s/%d" % [pointer, index]
			if items[index] is Dictionary:
				_add(path, EMBEDDED[pointer], items[index], location, data)
			else:
				problems.append(path + location)

static func display_name(data: Dictionary, internal_key: String, shown_key: String) -> String:
	var shown: Variant = data.get(shown_key)
	if shown is String and not shown.strip_edges().is_empty():
		return shown.strip_edges()
	return str(data.get(internal_key, ""))

static func _relative_image(value: Variant) -> String:
	var image := str(value).replace("\\", "/")
	return "" if image.is_absolute_path() or ".." in image.split("/") else image

func _add(path: String, kind: String, data: Dictionary, pointer := "", owner := {}) -> Dictionary:
	var fields: Array = FIELDS.get(kind, COMMON)
	var internal := str(data.get(fields[0], ""))
	var title := display_name(data, fields[0], fields[1])
	if title.is_empty():
		problems.append(path + pointer)
		return {}
	var image := _relative_image(data.get(fields[2], ""))
	var card := {
		"title": title, "internal": internal, "kind": kind, "data": data,
		"owner": owner, "path": path, "pointer": pointer,
		"image": path.get_base_dir().path_join(image) if image != "" else "",
	}
	cards.append(card)
	return card

static func objects(value: Variant) -> Array:
	if not value is Array:
		return []
	return value.filter(func(item): return item is Dictionary)

static func owner_name(owner: Dictionary) -> String:
	var fields: Array = FIELDS["御主" if owner.has("master_name") else "从者"]
	return display_name(owner, fields[0], fields[1])

static func back_images(card: Dictionary) -> PackedStringArray:
	var kind: String = BACK_TYPES.get(card.kind, "")
	if kind == "situation" and card.data.get("is_climax", false):
		kind = "climax_situation"
	elif kind == "attack" and not card.owner.is_empty():
		# 内嵌攻击牌沿用对局加载器的入牌堆判定，留在技能区的牌使用技能背。
		var effects := objects(card.owner.get("effects")) if card.owner.has("master_name") else []
		if not LoadHelper.is_card_inserted_to_deck(card.internal, effects):
			kind = "skill"
	var custom := _relative_image(card.data.get("card_back_img", ""))
	var paths: PackedStringArray = []
	if not custom.is_empty():
		paths.append(LoadHelper.resolve_card_back(custom, card.path.get_base_dir(), kind))
	paths.append(LoadHelper.resolve_card_back("", "", kind))
	return paths

# 玩家可选的分支也可能嵌在操作参数中。只在当前效果内找，避免串入其他牌。
static func _options(value: Variant, title: String, lines: PackedStringArray) -> void:
	if value is Dictionary:
		var text := str(value.get("shown_option_name", "")).strip_edges()
		if text != "" and text != title:
			lines.append("• " + text)
		for key in value:
			_options(value[key], title, lines)
	elif value is Array:
		for item in value:
			_options(item, title, lines)

static func effect_lines(data: Dictionary, owner := {}) -> PackedStringArray:
	var lines: PackedStringArray = []
	var effects := objects(data.get("effects"))
	var related: Variant = data.get("related_effect_names")
	if related is Array:
		var seen := effects.map(func(e): return e.get("effect_name"))
		for effect in objects(owner.get("effects")):
			var key: Variant = effect.get("effect_name")
			if key in related and key not in seen:
				effects.append(effect)
				seen.append(key)
	for effect in effects:
		var title := str(effect.get("shown_effect_name", "")).strip_edges()
		if not title.is_empty():
			lines.append(title)
		_options(effect, title, lines)
	return lines

# 角色展示自身全部状态，附带物仅展示显式绑定的状态。同名升华技不自动关联。
static func states(card: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var character: Dictionary = card.data if card.owner.is_empty() else card.owner
	var specials: Variant = character.get("specials")
	if not specials is Dictionary:
		return result
	var binding := str(card.data.get("relate_buff", ""))
	for buff in objects(specials.get("BUFFS")):
		if not card.owner.is_empty() and (binding.is_empty() or buff.get("buff_name") != binding):
			continue
		var title := display_name(buff, "buff_name", "shown_buff_name")
		result.append({"title": title, "effects": effect_lines(buff, character), "data": buff})
	return result

## 以来源文件区分同名角色，类别检索只展示命中的牌，但保留所属角色。
func groups(kind: String, query: String) -> Array:
	var matches := {}
	query = query.strip_edges()
	for card in cards:
		var character: Dictionary = _characters.get(card.path, {})
		if kind != "全部" and card.kind != kind and character.get("kind") != kind:
			continue
		if not query.is_empty():
			var text := "\n".join([card.title, card.internal, character.get("title", ""), character.get("internal", ""),
				"\n".join(effect_lines(card.data))])
			for state in states(card):
				text += "\n" + state.title + "\n" + "\n".join(state.effects)
			if text.findn(query) < 0:
				continue
		var key: String = card.kind if character.is_empty() else card.path
		if not matches.has(key):
			matches[key] = {"character": character, "cards": [], "kind": card.kind}
		matches[key].cards.append(card)
	return matches.values() + definitions.groups(kind, query)

# 共用牌仅为角色页面生成带张数的视图，不改变原始条目及其来源。
func deck(character: Dictionary) -> Dictionary:
	var owned := []
	var attacks := []
	var spells := {}
	for card in cards:
		if card.path == character.path:
			owned.append(card)
		elif card.owner.is_empty() and card.kind == "攻击牌":
			attacks.append(card)
		elif card.kind == "令咒":
			spells[card.internal] = card
	var specials: Variant = character.data.get("specials")
	if not specials is Dictionary:
		specials = {}
	var pool := attacks.map(func(a): return a.data)
	var references := {}
	var entries: Variant = specials.get("ATTACKS")
	if entries is Array:
		for entry in entries:
			if not entry is String:
				continue
			var definition := LoadAttack.resolve_definition(entry, pool)
			if definition.is_empty():
				continue
			var source: Dictionary = attacks[pool.find(definition)]
			if not references.has(source.path):
				references[source.path] = source.merged({"copies": 0})
			references[source.path].copies += 1
	var names := LoadCommandSpell.declared_names(specials).filter(func(key): return spells.has(key))
	if names.is_empty() and character.kind == "御主" and spells.has(LoadCommandSpell.NORMAL_NAME):
		names.append(LoadCommandSpell.NORMAL_NAME)
	for key in names:
		var spell: Dictionary = spells[key]
		references[spell.path] = spell
	return {"owned": owned, "references": references.values()}
