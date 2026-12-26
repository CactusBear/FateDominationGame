extends ColorRect

const Catalog = preload("res://scripts/main_menu/database/catalog.gd")
const Diagram = preload("res://scripts/main_menu/database/diagram.gd")
const GOLD := Color("f3d492")

@onready var _body: RichTextLabel = $InfoScroll/Info/Description
@onready var _kind: Label = $InfoScroll/Info/Kind
@onready var _heading: Label = $InfoScroll/Info/Heading
@onready var _source: Label = $InfoScroll/Info/Source
@onready var _json: RichTextLabel = $InfoScroll/Info/Json
@onready var _scroll: ScrollContainer = $InfoScroll
@onready var _toggle: Button = $Toggle
var _current: Dictionary
var _mode: Dictionary
var _mode_source := false
var _mode_scroll := 0

func _ready() -> void:
	_toggle.pressed.connect(func(): _show_source(not _json.visible))

func display(card: Dictionary) -> void:
	_current = card
	$Art.visible = not card.has("raw")
	$Diagram.visible = card.has("raw")
	_heading.text = card.title
	_heading.tooltip_text = card.title
	_body.clear()
	_json.clear()
	_show_source(false)
	show()
	if card.has("raw"):
		_kind.text = card.kind + "    /    " + card.internal
		_kind.tooltip_text = _kind.text
		var diagram := Diagram.new()
		$Diagram.add_child(diagram)
		diagram.follow.connect(_follow)
		diagram.link_created.connect(get_parent().style_button)
		diagram.display(card, _section)
		return
	var owner := Catalog.owner_name(card.owner)
	var category := str(card.data.get("category", ""))
	var kind: String = CardDescText.ATTACK_CATEGORY_LABELS.get(category, card.kind)
	_kind.text = kind if owner == "" else kind + "    /    " + owner
	_kind.tooltip_text = _kind.text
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

func _follow(target: Dictionary) -> void:
	_mode = _current
	_mode_source = _json.visible
	_mode_scroll = _scroll.scroll_vertical
	dismiss()
	display(target)
	$Close.text = "返回模式"
	$Close.grab_focus()

func return_to_mode() -> bool:
	if _mode.is_empty():
		return false
	dismiss()
	display(_mode)
	_mode = {}
	_show_source(_mode_source)
	_scroll.set_deferred("scroll_vertical", _mode_scroll)
	$Close.text = "关闭"
	$Close.grab_focus()
	return true

func dismiss() -> void:
	hide()
	for child in $Diagram.get_children():
		$Diagram.remove_child(child)
		child.queue_free()
	_current = {}

func _show_source(expanded: bool) -> void:
	_body.visible = not expanded
	_json.visible = expanded
	_source.visible = expanded
	_toggle.text = "收起 JSON" if expanded else "展开 JSON"
	if expanded:
		var suffix: String = "#" + _current.pointer if _current.get("pointer", "") != "" else ""
		_source.text = LoadHelper.relative_path(_current.path) + suffix
		_source.tooltip_text = _current.path + suffix
		_json.text = _current.raw if _current.has("raw") else JSON.stringify(_current.data, "  ", false)
	_scroll.scroll_vertical = 0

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
