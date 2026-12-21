extends ColorRect

const Catalog = preload("res://scripts/main_menu/database/catalog.gd")
const GOLD := Color("f3d492")

@onready var _body: RichTextLabel = $Description
var _current: Dictionary

func _ready() -> void:
	$Toggle.pressed.connect(func(): _show_source(not $Json.visible))

func display(card: Dictionary) -> void:
	_current = card
	var owner := Catalog.owner_name(card.owner)
	var category := str(card.data.get("category", ""))
	var kind: String = CardDescText.ATTACK_CATEGORY_LABELS.get(category, card.kind)
	$Kind.text = kind if owner == "" else kind + "    /    " + owner
	$Heading.text = card.title
	$Heading.tooltip_text = card.title
	_body.clear()
	_write_description(card.data)
	for state in Catalog.states(card):
		var lines: PackedStringArray = []
		var level: Variant = state.data.get("buff_level")
		if level is Dictionary and level.has("number"):
			lines.append("初始层数  " + str(level.number).trim_suffix(".0"))
		lines.append_array(state.effects)
		if lines.is_empty():
			lines.append("未提供效果说明")
		_section("关联状态 · " + state.title, lines)
	_body.scroll_to_line(0)
	$Json.clear()
	_show_source(false)
	show()

func _show_source(expanded: bool) -> void:
	_body.visible = not expanded
	$Json.visible = expanded
	$Source.visible = expanded
	$Toggle.text = "收起 JSON" if expanded else "展开 JSON"
	if expanded:
		var suffix: String = "#" + _current.pointer if _current.pointer != "" else ""
		$Source.text = LoadHelper.relative_path(_current.path) + suffix
		$Source.tooltip_text = _current.path + suffix
		$Json.text = JSON.stringify(_current.data, "  ", false)
		$Json.scroll_to_line(0)

func _section(title: String, lines: PackedStringArray) -> void:
	if lines.is_empty():
		return
	if _body.get_parsed_text() != "":
		_body.add_text("\n\n")
	_body.push_color(GOLD)
	_body.add_text(title + "\n")
	_body.pop()
	_body.add_text("\n".join(lines))

func _write_description(data: Dictionary) -> void:
	var stats: PackedStringArray = []
	for key in ["cost", "power", "score", "magic"]:
		var value: Variant = data.get(key)
		if value is Dictionary:
			value = value.get("number")
		if value is int or value is float:
			stats.append("%s  %s" % [CardDescText.FIELD_LABELS["_" + key], str(value).trim_suffix(".0")])
	if data.get("attributes") is Array:
		var attrs: Array = data.attributes.filter(func(a): return a is String)
		if not attrs.is_empty():
			stats.append("属性  " + "、".join(Attributes.get_shown_attributes(attrs)))
	if data.get("is_climax", false) and data.has("climax_round"):
		stats.append("高潮回合  " + str(data.climax_round).trim_suffix(".0"))
	if data.has("servant_class"):
		stats.append("职阶  " + str(data.servant_class).capitalize())
	if not stats.is_empty():
		_body.add_text("      ".join(stats))
	var notes: PackedStringArray = []
	if data.get("shown_notes") is Array:
		for note in data.shown_notes:
			if note is String and not note.is_empty():
				notes.append(note)
	for req in Catalog.objects(data.get("play_requirements")):
		if str(req.get("shown_note", "")) != "":
			notes.append(str(req.shown_note))
	_section("提示", notes)
	_section("效果", Catalog.effect_lines(data))
	var specials: Variant = data.get("specials")
	if specials is Dictionary:
		_skills("技能牌", specials.get("SKILLS"))
	_skills("升华技", data.get("upgrade_skill"))

func _skills(kind: String, definitions: Variant) -> void:
	var skills: PackedStringArray = []
	for skill in Catalog.objects(definitions):
		skills.append(Catalog.display_name(skill, "skill_name", "shown_skill_name"))
	if not skills.is_empty():
		_section(kind, ["、".join(skills)])
