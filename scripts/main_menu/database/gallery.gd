extends Control

const Catalog = preload("res://scripts/main_menu/database/catalog.gd")
const GOLD := Color("f3d492")
const PALE := Color("d3dbe8")
const TABS := ["全部", "御主", "从者", "攻击牌", "技能牌", "升华技", "事件牌", "局势牌", "令咒", "附带物"]
const TILE := Vector2(224, 316)

@onready var _search: LineEdit = $Search
@onready var _grid: GridContainer = $Scroll/Cards
@onready var _preview = $Preview
var _catalog := Catalog.new()
var _kind := "全部"
var _thumbnails := {}
var _pending: Array[Dictionary] = []
var _previous_focus: Control

func _ready() -> void:
	$Back.pressed.connect(_back)
	$Preview/Close.pressed.connect(_close)
	style_button($Back)
	style_button($Preview/Close)
	style_button($Preview/Toggle)
	var field := box(Color("101b30df"), Color("65728a"), 2)
	field.content_margin_left = 22
	field.content_margin_right = 18
	_search.add_theme_stylebox_override("normal", field)
	_search.add_theme_stylebox_override("focus", box(Color.TRANSPARENT, GOLD, 2))
	_search.add_theme_color_override("font_placeholder_color", Color("a8b7ce"))
	_search.text_changed.connect(_refresh)
	var group := ButtonGroup.new()
	for kind in TABS:
		var tab := Button.new()
		tab.text = kind
		tab.custom_minimum_size.x = 120
		tab.toggle_mode = true
		tab.button_group = group
		tab.button_pressed = kind == _kind
		style_button(tab, true)
		tab.pressed.connect(_select.bind(kind))
		$Tabs.add_child(tab)
	_catalog.scan(LoadHelper.get_data_dir())
	_refresh("")

static func box(fill: Color, edge: Color, width: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = edge
	style.set_border_width_all(width)
	return style

static func style_button(button: Button, tab := false) -> void:
	var normal := box(Color.TRANSPARENT, Color(GOLD, 0.55), 0 if tab else 2)
	var active := box(Color(GOLD, 0.12), GOLD, 0 if tab else 2)
	if tab:
		active.border_width_bottom = 3
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", active)
	button.add_theme_stylebox_override("pressed", active)
	button.add_theme_color_override("font_color", PALE if tab else GOLD)
	button.add_theme_color_override("font_pressed_color", GOLD)
	button.add_theme_color_override("font_hover_color", GOLD)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

func _select(kind: String) -> void:
	_kind = kind
	_refresh(_search.text)

func _refresh(text: String) -> void:
	_pending.clear()
	for child in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()
	$Scroll.scroll_vertical = 0
	var matches := _catalog.search(_kind, text)
	$Count.text = "共 %d 张" % matches.size()
	if not _catalog.problems.is_empty():
		$Count.text += "  ·  %d 项异常" % _catalog.problems.size()
		$Count.tooltip_text = "无法读取\n" + "\n".join(_catalog.problems)
	$Empty.visible = matches.is_empty()
	for card in matches:
		_add_tile(card)
	_pending.reverse()
	set_process(not _pending.is_empty())

func _add_tile(card: Dictionary) -> void:
	var tile := Button.new()
	tile.custom_minimum_size = TILE + Vector2(0, 42)
	tile.tooltip_text = card.title + " · " + card.kind
	var owner := Catalog.owner_name(card.owner)
	if not owner.is_empty():
		tile.tooltip_text += " · " + owner
	tile.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tile.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	var frame := box(Color(GOLD, 0.13), GOLD, 2)
	for state in ["hover", "pressed", "focus"]:
		tile.add_theme_stylebox_override(state, frame)
	tile.pressed.connect(_open.bind(card))
	_grid.add_child(tile)
	var art := TextureRect.new()
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	art.position = Vector2(4, 4)
	art.size = TILE - Vector2(8, 8)
	tile.add_child(art)
	var caption := Label.new()
	caption.position = Vector2(4, TILE.y)
	caption.size = Vector2(TILE.x - 8, 38)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	caption.add_theme_font_size_override("font_size", 24)
	caption.text = card.title
	tile.add_child(caption)
	if _thumbnails.has(card.image):
		art.texture = _thumbnails[card.image]
	else:
		tile.text = "载入中"
		_pending.append({"path": card.image, "art": art})

# 分帧解码缩略图，只在点开时载入大图，离开场景即释放缩略图。
func _process(_delta: float) -> void:
	var deadline := Time.get_ticks_usec() + 6000
	while not _pending.is_empty() and Time.get_ticks_usec() < deadline:
		var item: Dictionary = _pending.pop_back()
		var art: TextureRect = item.art
		var path: String = item.path
		art.texture = _load_art(path, true)
		if art.texture:
			_thumbnails[path] = art.texture
		art.get_parent().text = "暂无卡图" if art.texture == null else ""
	set_process(not _pending.is_empty())

# 大图也从同一份外部数据读取，避免全局纹理缓存保留旧图。
func _load_art(path: String, thumbnail: bool) -> Texture2D:
	if path.is_empty() or not FileAccess.file_exists(path):
		return null
	var image := Image.new()
	if image.load(ProjectSettings.globalize_path(path)) != OK:
		return null
	if thumbnail:
		var factor := minf(1.0, minf(330.0 / image.get_width(), 462.0 / image.get_height()))
		image.resize(maxi(1, roundi(image.get_width() * factor)), maxi(1, roundi(image.get_height() * factor)))
	return ImageTexture.create_from_image(image)

func _set_gallery_focus(enabled: bool) -> void:
	for control in [$Back, _search, $Tabs, $Scroll]:
		control.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_INHERITED if enabled else Control.FOCUS_BEHAVIOR_DISABLED

func _open(card: Dictionary) -> void:
	_previous_focus = get_viewport().gui_get_focus_owner()
	_set_gallery_focus(false)
	var art: TextureRect = $Preview/Art
	art.texture = _load_art(card.image, false)
	$Preview/Art/Missing.visible = art.texture == null
	_preview.display(card)
	$Preview/Close.grab_focus()

func _close() -> void:
	_preview.hide()
	$Preview/Art.texture = null
	_set_gallery_focus(true)
	if is_instance_valid(_previous_focus):
		_previous_focus.grab_focus()

func _back() -> void:
	get_tree().change_scene_to_file("res://assets/scenes/main_menu/main_menu.tscn")

func _input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		if _preview.visible:
			_close()
		elif _search.has_focus():
			_search.release_focus()
		else:
			_back()
