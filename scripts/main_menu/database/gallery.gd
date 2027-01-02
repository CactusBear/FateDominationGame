extends Control

const Catalog = preload("res://scripts/main_menu/database/catalog.gd")
const GOLD := Color("f3d492")
const PALE := Color("d3dbe8")
const TABS := ["全部", "御主", "从者", "攻击牌", "技能牌", "升华技", "事件牌", "局势牌", "令咒", "附带物"]
const TILE := Vector2(198, 277)
const PAGE_SIZE := 120
const THUMBNAIL_LIMIT := Vector2(220, 308)
const THUMBNAIL_CACHE := 240
const BACK_COOLDOWN_MSEC := 400

@onready var _search: LineEdit = $Search
@onready var _groups: VBoxContainer = $Scroll/Cards
@onready var _preview = $Preview
var _catalog := Catalog.new()
var _kind := "全部"
var _thumbnails := {}
var _sections: Array[Dictionary] = []
var _list_sections: Array[Dictionary] = []
var _page := 0
var _page_count := 1
var _total := 0
var _list_page := 0
var _pending: Array[Dictionary] = []
var _previous_focus: Control
var _list_scroll := 0
var _deck_open := false
var _back_ready_at := 0
var _backs := {}
var _preview_card: Dictionary
var _preview_tile: TextureRect

func _ready() -> void:
	preload("res://scripts/game_scene/v2/pause_menu_layer.gd").attach(self, _return_to_main_menu, false)
	$Back.pressed.connect(_back)
	$Preview/Close.pressed.connect(_close)
	$Preview/Art.gui_input.connect(_preview_input)
	$Preview/Art.tooltip_text = "右键翻面"
	style_button($Back)
	style_button($Pager/Prev)
	style_button($Pager/Next)
	style_button($Preview/Close)
	style_button($Preview/Toggle)
	$Pager/Prev.pressed.connect(_turn_page.bind(-1))
	$Pager/Next.pressed.connect(_turn_page.bind(1))
	var field := box(Color("101b30df"), Color("65728a"), 2)
	field.content_margin_left = 22
	field.content_margin_right = 18
	_search.add_theme_stylebox_override("normal", field)
	_search.add_theme_stylebox_override("focus", box(Color.TRANSPARENT, GOLD, 2))
	_search.add_theme_color_override("font_placeholder_color", Color("a8b7ce"))
	_search.text_changed.connect(_refresh)
	var group := ButtonGroup.new()
	for kind in TABS + Catalog.Definitions.KINDS.values():
		var tab := Button.new()
		tab.text = kind
		tab.custom_minimum_size.x = 100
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
	button.add_theme_stylebox_override("disabled", box(Color.TRANSPARENT, Color(GOLD, 0.18), 0 if tab else 2))
	button.add_theme_color_override("font_color", PALE if tab else GOLD)
	button.add_theme_color_override("font_pressed_color", GOLD)
	button.add_theme_color_override("font_hover_color", GOLD)
	button.add_theme_color_override("font_disabled_color", Color(PALE, 0.32))
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

func _select(kind: String) -> void:
	_kind = kind
	_refresh(_search.text)

func _clear() -> void:
	_pending.clear()
	for child in _groups.get_children():
		_groups.remove_child(child)
		child.queue_free()
	$Scroll.scroll_vertical = 0

func _refresh(text: String) -> void:
	_sections.clear()
	_total = 0
	for group in _catalog.groups(_kind, text):
		var character: Dictionary = group.character
		var columns := 8
		var title: String = "公共牌  /  " + group.kind
		if group.kind in Catalog.Definitions.KINDS.values():
			title = group.kind
			columns = 4
		elif not character.is_empty():
			title = character.kind + "  /  " + character.title
			columns = 4
		_sections.append({"title": title, "cards": group.cards, "columns": columns, "character": character})
		_total += group.cards.size()
	_page = 0
	$Count.text = "共 %d 项" % _total
	$Count.tooltip_text = ""
	if not _catalog.problems.is_empty():
		$Count.text += "  ·  %d 项异常" % _catalog.problems.size()
		$Count.tooltip_text = "无法读取\n" + "\n".join(_catalog.problems)
	$Empty.visible = _total == 0
	_render_page()

# 每次只渲染当前页，页数随查询结果更新；角色牌组也复用同一套切片和分页。
func _render_page() -> void:
	_clear()
	_page_count = maxi(1, ceili(float(_total) / PAGE_SIZE))
	_page = clampi(_page, 0, _page_count - 1)
	var row: HBoxContainer
	for section in _page_slices():
		var character: Dictionary = section.character
		if character.is_empty():
			row = null
			_section(_groups, section.title, section.cards, section.columns)
			continue
		if row == null or row.get_child_count() == 2:
			row = HBoxContainer.new()
			row.add_theme_constant_override("separation", 48)
			_groups.add_child(row)
		_section(row, section.title, section.cards, section.columns, character)
	_update_pager()
	_load_pending()

func _page_slices() -> Array[Dictionary]:
	var slices: Array[Dictionary] = []
	var first := _page * PAGE_SIZE
	var last := first + PAGE_SIZE
	var offset := 0
	for section in _sections:
		var count: int = section.cards.size()
		var start := maxi(first, offset)
		var stop := mini(last, offset + count)
		if start < stop:
			var copy: Dictionary = section.duplicate()
			copy.cards = section.cards.slice(start - offset, stop - offset)
			if start > offset:
				copy.title = section.title + "  ·  续"
			slices.append(copy)
		offset += count
	return slices

func _update_pager() -> void:
	var paged := _page_count > 1
	$Pager.visible = paged
	$Scroll.offset_bottom = 986.0 if paged else 1050.0
	$Pager/Prev.disabled = _page == 0
	$Pager/Next.disabled = _page >= _page_count - 1
	$Pager/Label.text = "第 %d / %d 页" % [_page + 1, _page_count]

func _count_sections() -> int:
	var total := 0
	for section in _sections:
		total += section.cards.size()
	return total

func _turn_page(direction: int) -> void:
	var target := clampi(_page + direction, 0, _page_count - 1)
	if target == _page:
		return
	_page = target
	_render_page()

func _section(parent: Container, title: String, entries: Array, columns: int, character := {}) -> void:
	var section := VBoxContainer.new()
	section.custom_minimum_size.x = 856 if not character.is_empty() else 1760
	section.add_theme_constant_override("separation", 10)
	parent.add_child(section)
	var heading := HBoxContainer.new()
	section.add_child(heading)
	var label := Label.new()
	label.text = title
	label.tooltip_text = title
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_color_override("font_color", GOLD)
	label.add_theme_font_size_override("font_size", 26)
	heading.add_child(label)
	if not character.is_empty():
		var show_deck := Button.new()
		show_deck.text = "查看牌组"
		show_deck.custom_minimum_size = Vector2(148, 44)
		show_deck.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		style_button(show_deck)
		show_deck.pressed.connect(_show_deck.bind(character))
		heading.add_child(show_deck)
	var grid := GridContainer.new()
	grid.columns = columns
	grid.add_theme_constant_override("h_separation", 21 if columns == 4 else 25)
	grid.add_theme_constant_override("v_separation", 16)
	section.add_child(grid)
	for card in entries:
		if card.has("raw"):
			var button := Button.new()
			button.custom_minimum_size = Vector2(424, 86)
			button.text = card.title
			button.clip_text = true
			button.tooltip_text = card.title + " · " + card.internal
			style_button(button)
			button.pressed.connect(_open.bind(card, null))
			grid.add_child(button)
		else:
			_add_tile(grid, card)

func _show_deck(character: Dictionary) -> void:
	_list_scroll = $Scroll.scroll_vertical
	_list_page = _page
	_deck_open = true
	$Search.hide()
	$Tabs.hide()
	$Rule.hide()
	$Scroll.offset_top = 124
	$Back.text = "返回列表"
	$Back.grab_focus()
	var deck := _catalog.deck(character)
	_list_sections = _sections
	_sections = []
	_sections.append({"title": character.kind + "  /  " + character.title, "cards": deck.owned, "columns": 8, "character": {}})
	if not deck.references.is_empty():
		var copies := 0
		for card in deck.references:
			copies += int(card.get("copies", 1))
		_sections.append({"title": "共用卡牌  /  %d 张" % copies, "cards": deck.references, "columns": 8, "character": {}})
	_total = _count_sections()
	_page = 0
	$Count.hide()
	_render_page()

func _load_pending() -> void:
	_pending.reverse()
	set_process(not _pending.is_empty())

func _add_tile(grid: GridContainer, card: Dictionary) -> void:
	var tile := Button.new()
	tile.custom_minimum_size = TILE + Vector2(0, 66)
	tile.tooltip_text = card.title + " · " + card.kind
	var owner := Catalog.owner_name(card.owner)
	if not owner.is_empty():
		tile.tooltip_text += " · " + owner
	tile.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tile.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	var frame := box(Color(GOLD, 0.13), GOLD, 2)
	for state in ["hover", "pressed", "focus"]:
		tile.add_theme_stylebox_override(state, frame)
	tile.tooltip_text += "\n左键查看详情    右键翻面"
	grid.add_child(tile)
	var art := TextureRect.new()
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	art.position = Vector2(4, 4)
	art.size = TILE - Vector2(8, 8)
	tile.add_child(art)
	tile.pressed.connect(_open.bind(card, art))
	tile.gui_input.connect(_tile_input.bind(card, art))
	var caption := Label.new()
	caption.position = Vector2(4, TILE.y)
	caption.size = Vector2(TILE.x - 8, 62)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	caption.max_lines_visible = 2
	caption.clip_text = true
	caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	caption.add_theme_font_size_override("font_size", 24)
	caption.text = card.kind + "总览" if card.kind in ["御主", "从者"] else card.title
	if card.get("copies", 1) > 1:
		caption.text += " ×%d" % card.copies
	tile.add_child(caption)
	var path := _face_path(card)
	if _thumbnails.has(path):
		art.texture = _thumbnail(path)
	else:
		tile.text = "载入中"
		_pending.append({"card": card, "art": art})

# 分帧解码缩略图，只在点开时载入大图；缓存按最近使用淘汰，当前页控件仍持有自己正在显示的图。
func _process(_delta: float) -> void:
	var deadline := Time.get_ticks_usec() + 6000
	while not _pending.is_empty() and Time.get_ticks_usec() < deadline:
		var item: Dictionary = _pending.pop_back()
		var art: TextureRect = item.art
		if art.texture == null:
			_update_tile(art, _face_path(item.card))
	set_process(not _pending.is_empty())

func _thumbnail(path: String) -> Texture2D:
	if path.is_empty():
		return null
	if _thumbnails.has(path):
		var cached: Texture2D = _thumbnails[path]
		_thumbnails.erase(path)
		_thumbnails[path] = cached
		return cached
	var texture := _load_art(path, true)
	if texture:
		while _thumbnails.size() >= THUMBNAIL_CACHE:
			_thumbnails.erase(_thumbnails.keys()[0])
		_thumbnails[path] = texture
	return texture

func _update_tile(art: TextureRect, path: String) -> void:
	art.texture = _thumbnail(path)
	art.get_parent().text = "暂无卡图" if art.texture == null else ""

func _card_key(card: Dictionary) -> String:
	return card.path + "#" + card.pointer

func _face_path(card: Dictionary) -> String:
	return _backs.get(_card_key(card), card.image)

func _preview_input(event: InputEvent) -> void:
	_tile_input(event, _preview_card, _preview_tile)

func _tile_input(event: InputEvent, card: Dictionary, art: TextureRect) -> void:
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_RIGHT or not event.pressed:
		return
	accept_event()
	var key := _card_key(card)
	if _backs.has(key):
		_backs.erase(key)
	else:
		for back in Catalog.back_images(card):
			if _thumbnail(back) != null:
				_backs[key] = back
				break
		if not _backs.has(key):
			return
	_update_tile(art, _face_path(card))
	if _preview.visible:
		_update_preview_art(card)

# 大图也从同一份外部数据读取，避免全局纹理缓存保留旧图。
func _load_art(path: String, thumbnail: bool) -> Texture2D:
	if path.is_empty() or not FileAccess.file_exists(path):
		return null
	var image := Image.new()
	if image.load(ProjectSettings.globalize_path(path)) != OK:
		return null
	if thumbnail:
		var factor := minf(1.0, minf(THUMBNAIL_LIMIT.x / image.get_width(), THUMBNAIL_LIMIT.y / image.get_height()))
		image.resize(maxi(1, roundi(image.get_width() * factor)), maxi(1, roundi(image.get_height() * factor)))
	return ImageTexture.create_from_image(image)

func _set_gallery_focus(enabled: bool) -> void:
	for control in [$Back, _search, $Tabs, $Scroll, $Pager]:
		control.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_INHERITED if enabled else Control.FOCUS_BEHAVIOR_DISABLED

func _update_preview_art(card: Dictionary) -> void:
	var art: TextureRect = $Preview/Art
	art.texture = _load_art(_face_path(card), false)
	$Preview/Art/Missing.visible = art.texture == null

func _open(card: Dictionary, tile_art: TextureRect) -> void:
	_previous_focus = get_viewport().gui_get_focus_owner()
	_set_gallery_focus(false)
	if card.kind == "对局模式":
		card = _catalog.definitions.describe_mode(card)
	_preview_card = card
	_preview_tile = tile_art
	if tile_art != null:
		_update_preview_art(card)
	_preview.display(card)
	$Preview/Close.grab_focus()

func _close() -> void:
	if _preview.return_to_mode():
		return
	_preview.dismiss()
	$Preview/Art.texture = null
	_preview_card = {}
	_preview_tile = null
	_set_gallery_focus(true)
	if is_instance_valid(_previous_focus):
		_previous_focus.grab_focus()

func _back() -> void:
	if _deck_open:
		_deck_open = false
		_back_ready_at = Time.get_ticks_msec() + BACK_COOLDOWN_MSEC
		$Back.text = "返回主菜单"
		$Search.show()
		$Tabs.show()
		$Rule.show()
		$Count.show()
		$Scroll.offset_top = 216
		_sections = _list_sections
		_list_sections = []
		_total = _count_sections()
		_page = _list_page
		_render_page()
		# 子网格先排版，再由滚动容器更新范围，否则会被截到牌组页面的最大值。
		await get_tree().process_frame
		if not _deck_open:
			$Scroll.scroll_vertical = _list_scroll
		return
	# 返回列表后同一串双击或连按 Esc 不应直接越过列表退出数据库。
	if Time.get_ticks_msec() < _back_ready_at:
		return
	_return_to_main_menu()

func _return_to_main_menu() -> void:
	get_tree().change_scene_to_file("res://assets/scenes/main_menu/main_menu.tscn")

func _input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		if _preview.visible:
			_close()
		elif _search.has_focus():
			_search.release_focus()
		else:
			$PauseLayer.toggle_menu()
