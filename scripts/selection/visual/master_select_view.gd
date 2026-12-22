extends Control

## 纯数据驱动的圆弧御主选择表现层：不直接读盘、不依赖房间/规则对象。
## 悬停/单击预览立绘与名称，点击确认按钮或双击头像提交选择。

signal master_previewed(master_id: String)
signal master_selected(master_id: String)
signal master_selection_rejected(master_id: String)

const Art = preload("res://scripts/selection/visual/selection_art_resolver.gd")

@export var background_brightness := 0.60
@export var transition_seconds := 0.36
@export var slots_per_page := 42
@export var min_display_slots := 42

var masters: Array = []
var avatars: Array[TextureButton] = []
var slot_master_indices: Array = []
var taken_master_ids: Dictionary = {}
var taken_owners: Dictionary = {}
var selected_index := -1
var hover_index := -1
var page_index := 0
var _locked := false
var _locked_button_text := ""
var _last_click_index := -1
var _last_click_msec := 0
var _portrait_tween: Tween
var _pending_roster: Array = []
var _pending_preferred_id: String = ""

@onready var stage: Control = $Stage
@onready var portrait: TextureRect = $Stage/Portrait
@onready var previous_portrait: TextureRect = $Stage/PreviousPortrait
@onready var name_label: Label = $Stage/MasterName
@onready var title_label: Label = $Stage/Title
@onready var subtitle_label: Label = $Stage/Subtitle
@onready var hint_label: Label = $Stage/Hint
@onready var confirm_button: Button = $Stage/ConfirmButton
@onready var previous_page_button: Button = $Stage/PageControls/Previous
@onready var next_page_button: Button = $Stage/PageControls/Next
@onready var page_label: Label = $Stage/PageControls/Page

func _ready() -> void:
	_fit()
	_fit.call_deferred()
	resized.connect(_fit)
	$Stage/Background.modulate = Color(background_brightness, background_brightness, background_brightness)
	_ensure_card_frame(portrait)
	_ensure_card_frame(previous_portrait)
	previous_page_button.pressed.connect(previous_page)
	next_page_button.pressed.connect(next_page)
	confirm_button.pressed.connect(_confirm_current)
	if not _pending_roster.is_empty():
		var roster_copy := _pending_roster.duplicate(true)
		var pref := _pending_preferred_id
		_pending_roster.clear()
		set_roster(roster_copy, pref)
	else:
		_refresh_confirm_state()

func configure(entries: Array, taken: Array = [], options: Dictionary = {}) -> void:
	if options.has("taken_owners") and options.taken_owners is Dictionary:
		taken_owners = (options.taken_owners as Dictionary).duplicate()
	else:
		taken_owners.clear()
	set_taken_master_ids(taken)
	set_roster(entries, str(options.get("preferred_id", "")))
	if is_node_ready():
		if options.has("title"):
			title_label.text = str(options.title)
		if options.has("subtitle"):
			subtitle_label.text = str(options.subtitle)
		if options.has("hint"):
			hint_label.text = str(options.hint)
		if options.has("confirm_text"):
			confirm_button.text = str(options.confirm_text)
		if options.has("locked"):
			set_locked(bool(options.locked), str(options.get("hint", "")), str(options.get("locked_button_text", "")))

func set_status_hint(text: String) -> void:
	if is_node_ready():
		hint_label.text = text

func set_header(title_text: String, subtitle_text: String = "", hint_text: String = "") -> void:
	if not is_node_ready():
		await ready
	if not title_text.is_empty():
		title_label.text = title_text
	if not subtitle_text.is_empty():
		subtitle_label.text = subtitle_text
	if not hint_text.is_empty():
		hint_label.text = hint_text

func set_locked(locked: bool, message: String = "", button_text: String = "") -> void:
	_locked = locked
	_locked_button_text = button_text
	if is_node_ready():
		if not message.is_empty():
			hint_label.text = message
		_refresh_avatar_availability()
		_refresh_confirm_state()

func set_taken_owners(owners: Dictionary) -> void:
	taken_owners = owners.duplicate()
	set_taken_master_ids(taken_owners.keys())

func set_roster(entries: Array, preferred_id: String = "") -> void:
	if not is_node_ready():
		_pending_roster = entries.duplicate(true)
		_pending_preferred_id = preferred_id
		return
	_clear_avatars()
	masters.clear()
	slot_master_indices.clear()
	selected_index = -1
	hover_index = -1
	var seen: Dictionary = {}
	for entry in entries:
		if not entry is Dictionary:
			continue
		var id := str(entry.get("id", ""))
		if id.is_empty() or seen.has(id):
			continue
		seen[id] = true
		var display_name := str(entry.get("name", id))
		if id == "illyasviel_von_einzbern" and display_name == "伊莉雅斯菲尔":
			display_name = "伊莉雅丝菲尔"
		masters.append({
			"id": id,
			"name": display_name,
			"avatar": entry.get("avatar", ""),
			"portrait": entry.get("portrait", ""),
		})
	if masters.is_empty():
		name_label.text = "暂无可用御主"
		portrait.texture = null
		previous_portrait.texture = null
		_sync_card_frame_visibility()
		_show_page(0)
		_refresh_confirm_state()
		return
	var total_slots := maxi(masters.size(), min_display_slots)
	var remainder := total_slots % maxi(1, slots_per_page)
	if remainder != 0:
		total_slots += maxi(1, slots_per_page) - remainder
	var template: TextureButton = $Stage/Templates/Avatar
	var empty_image := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	empty_image.fill(Color.TRANSPARENT)
	var empty_tex := ImageTexture.create_from_image(empty_image)
	for i in total_slots:
		var button: TextureButton = template.duplicate()
		var master_index := i if i < masters.size() else -1
		slot_master_indices.append(master_index)
		button.name = "Avatar_" + (str(masters[master_index].id) if master_index >= 0 else "Empty_" + str(i))
		button.material = template.material.duplicate()
		if master_index >= 0:
			var raw_avatar: Variant = masters[master_index].avatar
			var avatar_tex: Texture2D = raw_avatar if raw_avatar is Texture2D else Art.load_texture(str(raw_avatar))
			button.texture_normal = avatar_tex if avatar_tex != null else empty_tex
			button.tooltip_text = masters[master_index].name
			button.pressed.connect(_on_avatar_pressed.bind(master_index))
			button.mouse_entered.connect(_hover.bind(master_index, true))
			button.mouse_exited.connect(_hover.bind(master_index, false))
		else:
			button.texture_normal = empty_tex
			button.material.set_shader_parameter("empty_slot", 1.0)
			button.tooltip_text = "预留御主位"
			button.disabled = true
		button.visible = false
		$Stage/Avatars.add_child(button)
		avatars.append(button)
	var initial := _pick_initial_index(preferred_id)
	_show_page(0)
	if initial >= 0:
		preview_master(initial, false)
	else:
		name_label.text = "暂无可选择的御主"
		portrait.texture = null
		_sync_card_frame_visibility()
	_refresh_confirm_state()

func set_taken_master_ids(ids: Array) -> void:
	taken_master_ids.clear()
	for master_id in ids:
		taken_master_ids[str(master_id)] = true
	if not is_node_ready():
		return
	if selected_index >= 0 and is_master_taken(selected_index):
		selected_index = _pick_initial_index("")
		if selected_index >= 0:
			preview_master(selected_index, true)
		else:
			name_label.text = "暂无可选择的御主"
			portrait.texture = null
			_sync_card_frame_visibility()
	_layout()
	_refresh_avatar_availability()
	_refresh_confirm_state()

func is_master_taken(index: int) -> bool:
	return index >= 0 and index < masters.size() and taken_master_ids.has(str(masters[index].id))

func preview_master(index: int, animated := true) -> void:
	if index < 0 or index >= masters.size():
		return
	if is_master_taken(index):
		master_selection_rejected.emit(str(masters[index].id))
		return
	if index == selected_index and portrait.texture != null:
		return
	var was_selected := selected_index >= 0
	selected_index = index
	# 卡面标题使用全名，对局窄卡仍沿用数据里的简称。
	var master: Dictionary = masters[index]
	name_label.text = str(master.name)
	if master.id == "illyasviel_von_einzbern" and master.name == "伊莉雅丝菲尔":
		name_label.text += "·冯·爱因兹贝伦"
	var raw_portrait: Variant = masters[index].portrait
	var portrait_tex: Texture2D = raw_portrait if raw_portrait is Texture2D else Art.load_texture(str(raw_portrait))
	_reveal_portrait(portrait_tex, animated and was_selected)
	_refresh_avatar_availability()
	_refresh_confirm_state()
	master_previewed.emit(str(masters[index].id))

func page_count() -> int:
	return maxi(1, ceili(float(slot_master_indices.size()) / maxi(1, slots_per_page)))

func next_page() -> void:
	_show_page(page_index + 1)

func previous_page() -> void:
	_show_page(page_index - 1)

func _on_avatar_pressed(index: int) -> void:
	if is_master_taken(index):
		master_selection_rejected.emit(str(masters[index].id))
		return
	var now := Time.get_ticks_msec()
	var is_double := (not _locked and index == _last_click_index and now - _last_click_msec <= 380)
	_last_click_index = index
	_last_click_msec = now
	preview_master(index, true)
	if is_double:
		_confirm_current()

func _confirm_current() -> void:
	if _locked or selected_index < 0 or selected_index >= masters.size():
		return
	if is_master_taken(selected_index):
		master_selection_rejected.emit(str(masters[selected_index].id))
		return
	master_selected.emit(str(masters[selected_index].id))

func _pick_initial_index(preferred_id: String) -> int:
	if not preferred_id.is_empty():
		for i in masters.size():
			if masters[i].id == preferred_id and not is_master_taken(i):
				return i
	for i in masters.size():
		if not is_master_taken(i):
			return i
	return -1

func _clear_avatars() -> void:
	for button in avatars:
		if is_instance_valid(button):
			button.queue_free()
	avatars.clear()

func _show_page(target_page: int) -> void:
	page_index = clampi(target_page, 0, page_count() - 1)
	var per_page := maxi(1, slots_per_page)
	var first_slot := page_index * per_page
	for i in avatars.size():
		var vis := i >= first_slot and i < first_slot + per_page
		avatars[i].visible = vis
	_layout()
	_refresh_avatar_availability()
	page_label.text = "第 %d / %d 页" % [page_index + 1, page_count()]
	previous_page_button.disabled = page_index <= 0
	next_page_button.disabled = page_index >= page_count() - 1
	$Stage/PageControls.visible = page_count() > 1

func _refresh_avatar_availability() -> void:
	for i in avatars.size():
		var master_index: int = slot_master_indices[i]
		if master_index < 0:
			avatars[i].disabled = true
			continue
		var mid := str(masters[master_index].id)
		var taken := is_master_taken(master_index)
		avatars[i].disabled = taken
		avatars[i].modulate = Color(0.86, 0.86, 0.88, 0.92) if _locked and not taken else Color.WHITE
		var owner_name := str(taken_owners.get(mid, ""))
		avatars[i].tooltip_text = ("已被 %s 选取" % owner_name if not owner_name.is_empty() else "已被其他玩家选取") if taken else str(masters[master_index].name)
		avatars[i].material.set_shader_parameter("selected", 0.0 if taken else (1.0 if master_index == selected_index else 0.0))
		avatars[i].material.set_shader_parameter("taken", 1.0 if taken else 0.0)
		var plate: Panel = avatars[i].get_node_or_null("TakenPlate")
		var badge: Label = avatars[i].get_node_or_null("TakenBadge")
		if taken:
			if plate == null:
				plate = Panel.new()
				plate.name = "TakenPlate"
				plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
				var style := StyleBoxFlat.new()
				style.bg_color = Color(0.10, 0.035, 0.035, 0.94)
				style.border_color = Color(0.96, 0.76, 0.42, 1.0)
				style.set_border_width_all(2)
				style.set_corner_radius_all(5)
				plate.add_theme_stylebox_override("panel", style)
				avatars[i].add_child(plate)
			plate.position = Vector2(12.0, 25.0)
			plate.size = Vector2(60.0, 34.0)
			plate.visible = true
			if badge == null:
				badge = Label.new()
				badge.name = "TakenBadge"
				badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
				badge.add_theme_font_size_override("font_size", 22)
				badge.add_theme_color_override("font_color", Color(1.0, 0.92, 0.72, 1.0))
				badge.add_theme_color_override("font_outline_color", Color(0.05, 0.02, 0.02, 1.0))
				badge.add_theme_constant_override("outline_size", 5)
				avatars[i].add_child(badge)
				badge.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			badge.text = "已选"
			badge.visible = true
			avatars[i].move_child(badge, -1)
		else:
			if plate != null:
				plate.visible = false
			if badge != null:
				badge.visible = false

func _refresh_confirm_state() -> void:
	var valid := not _locked and selected_index >= 0 and selected_index < masters.size() and not is_master_taken(selected_index)
	confirm_button.disabled = not valid
	if _locked:
		confirm_button.text = _locked_button_text if not _locked_button_text.is_empty() else "等待其他玩家选取…"
	elif valid:
		confirm_button.text = "确认选择 · %s" % str(masters[selected_index].name)
	else:
		confirm_button.text = "请选择御主"

func _reveal_portrait(front: Texture2D, animated: bool) -> void:
	if _portrait_tween != null:
		_portrait_tween.kill()
	previous_portrait.visible = animated and portrait.texture != null
	previous_portrait.texture = portrait.texture
	previous_portrait.modulate.a = 1.0 if previous_portrait.visible else 0.0
	portrait.scale = Vector2.ONE
	portrait.modulate = Color.WHITE
	portrait.texture = front
	_sync_card_frame_visibility()
	if not animated:
		return
	portrait.modulate.a = 0.0
	_portrait_tween = create_tween().set_parallel(true)
	_portrait_tween.tween_property(portrait, "modulate:a", 1.0, transition_seconds)
	if previous_portrait.visible:
		_portrait_tween.tween_property(previous_portrait, "modulate:a", 0.0, transition_seconds)

func _ensure_card_frame(target: TextureRect) -> void:
	if target == null:
		return
	if target.get_node_or_null("CardFrame") != null:
		return
	var frame := Panel.new()
	frame.name = "CardFrame"
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.show_behind_parent = true
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.02, 0.03, 0.05, 0.94)
	sb.border_color = Color(0.90, 0.78, 0.48, 0.88)
	sb.set_border_width_all(2)
	sb.set_expand_margin_all(3.0)
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.68)
	sb.shadow_size = 20
	frame.add_theme_stylebox_override("panel", sb)
	target.add_child(frame)

func _sync_card_frame_visibility() -> void:
	for target in [portrait, previous_portrait]:
		var frame := target.get_node_or_null("CardFrame") as CanvasItem
		if frame != null:
			frame.visible = target.texture != null

func _layout() -> void:
	var visible_buttons: Array = []
	for i in avatars.size():
		if avatars[i].visible:
			visible_buttons.append(i)
	var count := visible_buttons.size()
	for rank in count:
		var i: int = visible_buttons[rank]
		var col_idx := mini(5, rank / 7)
		var column: int = [3, 4, 5, 2, 1, 0][col_idx]
		var row := rank % 7
		var column_x: float = [210.0, 420.0, 630.0, 1290.0, 1500.0, 1710.0][column]
		var row_y: float = 120.0 + float(row) * 140.0
		var arc_depth: float = [92.0, 116.0, 140.0, 140.0, 116.0, 92.0][column]
		var side: float = -1.0 if column < 3 else 1.0
		var normalized_y := (float(row) - 3.0) / 3.0
		var center := Vector2(column_x + side * arc_depth * (1.0 - normalized_y * normalized_y), row_y)
		var diameter := 84.0
		avatars[i].size = Vector2.ONE * diameter
		avatars[i].position = center - avatars[i].size * 0.5

func _hover(index: int, entered: bool) -> void:
	if entered:
		hover_index = index
	elif hover_index == index:
		hover_index = -1
	for i in avatars.size():
		var m_idx: int = slot_master_indices[i]
		avatars[i].material.set_shader_parameter("hover", 1.0 if (m_idx >= 0 and hover_index == m_idx) else 0.0)

func _fit() -> void:
	if not is_node_ready():
		return
	var viewport_size := size if size.x > 0.0 and size.y > 0.0 else get_viewport_rect().size
	var factor := minf(viewport_size.x / 1920.0, viewport_size.y / 1080.0)
	stage.scale = Vector2.ONE * factor
	stage.position = (viewport_size - Vector2(1920.0, 1080.0) * factor) * 0.5
