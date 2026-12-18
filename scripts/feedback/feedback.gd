extends CanvasLayer

const Files = preload('feedback_files.gd')
const Context = preload('feedback_context.gd')
const Logs = preload('feedback_log.gd')
var logger:Logger
var actions:Array = []
var folder := ''
var panel:PanelContainer
var status:Label
var links:HBoxContainer
var button:Button
var authority = preload('authority_feedback.gd').new()
var client := false
var active_requests := {}
var last_id := ''
var local_status := ''

func _enter_tree() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var background := preload('res://server/scripts/server_bootstrap.gd').is_background_process(OS.get_cmdline_user_args())
	var worker := OS.get_cmdline_user_args().has('--server-room-worker')
	client = authority.enabled() and not background and not OS.has_feature('fate_server') and DisplayServer.get_name() != 'headless'
	set_process_input(client)
	set_process(false)
	if not client and not (worker and authority.enabled()): return
	logger = Logs.new()
	OS.add_logger(logger)

func bind_worker(session, root:String, instance:String) -> void:
	if logger == null: return
	authority.bind_worker(session,root,instance)
	set_process(true)

func _process(_delta:float) -> void:
	authority.sample(logger)

func save_authority(session,id:String) -> bool:
	return logger != null and authority.save(session,id,logger)

func _exit_tree() -> void:
	if logger != null: OS.remove_logger(logger)

func _ready() -> void:
	if not client: return
	# 场景的 _input 可能消费全部按键。让浮层在场景之前处理反馈操作。
	get_tree().scene_changed.connect(func(): get_parent().move_child(self,-1))
	get_tree().node_added.connect(_watch_window)
	layer = 125
	button = _button(self,'反馈',capture)
	button.name = 'FeedbackButton'
	button.tooltip_text = '保存问题现场  Ctrl + Shift + F12'
	button.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
	button.custom_minimum_size = Vector2(70,40)
	button.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	button.offset_right = -8
	panel = PanelContainer.new()
	add_child(panel)
	panel.hide()
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	panel.offset_right = -88
	var box := VBoxContainer.new()
	panel.add_child(box)
	status = Label.new()
	box.add_child(status)
	links = HBoxContainer.new()
	box.add_child(links)
	_button(links,'复制路径',func(): DisplayServer.clipboard_set(folder))
	_button(links,'打开目录',func(): OS.shell_open(folder))
	_button(box,'关闭',panel.hide)

func _button(parent:Node, text:String, callback:Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override('font_size',20)
	b.pressed.connect(callback)
	parent.add_child(b)
	return b

func _watch_window(node:Node) -> void:
	if node is Window and not node.window_input.is_connected(_window_input):
		node.window_input.connect(_window_input)

func _window_input(event:InputEvent) -> void:
	if _shortcut(event): capture()

func _shortcut(event:InputEvent) -> bool:
	return event is InputEventKey and event.is_pressed() and not event.is_echo() and event.keycode == KEY_F12 and event.ctrl_pressed and event.shift_pressed

func _input(event:InputEvent) -> void:
	if button == null or not event.is_pressed() or event.is_echo(): return
	if _shortcut(event):
		get_viewport().set_input_as_handled()
		capture()
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		for control in [button] + panel.find_children('*','Button',true,false):
			if control.is_visible_in_tree() and control.get_global_rect().has_point(event.position):
				get_viewport().set_input_as_handled()
				control.pressed.emit()
				return
	_record(event)

func _text_input(node:Node) -> bool:
	return node is LineEdit or node is TextEdit

func _record(event:InputEvent) -> void:
	var target:Control
	var item := {'ms':Time.get_ticks_msec()}
	if event is InputEventMouseButton or event is InputEventScreenTouch:
		target = get_viewport().gui_get_hovered_control()
		item.click = str(event.position)
		item.button = event.button_index if event is InputEventMouseButton else 'touch'
	elif event is InputEventKey:
		target = get_viewport().gui_get_focus_owner()
		if _text_input(target) or event.unicode >= 32: return
		item.key = OS.get_keycode_string(event.keycode)
	else: return
	if target != null:
		if is_ancestor_of(target): return
		item.control = str(target.get_path())
	actions.append(item)
	if actions.size() > 100: actions.pop_front()

func capture() -> void:
	if button == null: return
	var id := Crypto.new().generate_random_bytes(16).hex_encode()
	var scene := get_tree().current_scene
	var viewport := get_viewport()
	var report := {'id':id,'utc':Time.get_datetime_string_from_system(true),'ms':Time.get_ticks_msec(),
		'scene':scene.scene_file_path if scene else '', 'version':ProjectSettings.get_setting('application/config/version'),
		'engine':Engine.get_version_info().string,'os':OS.get_name()+' '+OS.get_version(),
		'window':str(DisplayServer.window_get_size()),'viewport':str(viewport.get_visible_rect().size),
		'fps':Engine.get_frames_per_second(),'memory_bytes':OS.get_static_memory_usage(),
		'paused':get_tree().paused,'actions':actions,'windows':[]}
	for window in get_tree().root.find_children('*','Window',true,false):
		if window.visible: report.windows.append(str(window.get_path()))
	var session = Context.session_for(scene)
	report.match = Context.collect(session)
	var image := viewport.get_texture().get_image()
	if image != null and not image.is_empty():
		image.convert(Image.FORMAT_RGB8)
		_mask_inputs(image,viewport)
	folder = ProjectSettings.globalize_path('user://feedback/'+report.utc.replace(':','-')+'_'+id)
	var failed := Files.save(folder,report,image,logger.snapshot())
	links.visible = DirAccess.dir_exists_absolute(folder)
	status.text = '反馈已保存' if failed.is_empty() else '采集未完成 · '+ '、'.join(failed)
	if links.visible: status.text += ' · 分享前请检查截图'
	panel.show()
	last_id = id
	local_status = status.text
	if links.visible and session != null and session.has_method('request_feedback'):
		var request = preload('feedback_request.gd').new()
		active_requests[id] = request
		request.start(get_tree(),session,folder,id,_receipt)

func _receipt(id:String, code:String, text:String) -> void:
	if id == last_id: status.text = local_status+'\n'+text+' · '+id.left(8)
	if code != 'pending': active_requests.erase(id)

func _mask_inputs(image:Image, viewport:Viewport) -> void:
	for node in get_tree().root.find_children('*','Control',true,false):
		if not _text_input(node) or not node.is_visible_in_tree(): continue
		var transform_to_pixels:Transform2D = viewport.get_final_transform() * node.get_global_transform_with_canvas()
		if node.get_viewport() != viewport:
			transform_to_pixels = viewport.get_final_transform() * viewport.get_screen_transform().affine_inverse() * node.get_screen_transform()
		var rect:Rect2 = transform_to_pixels * Rect2(Vector2.ZERO,node.size)
		rect = rect.grow(2).intersection(Rect2(Vector2.ZERO,image.get_size()))
		if rect.has_area(): image.fill_rect(Rect2i(rect),Color.BLACK)
