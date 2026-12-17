extends Control

## 沙漏与圆形头像等待界面：独立表现组件，不耦合选人或房间状态。

signal player_arrived_visual(player_id: Variant)

const Art = preload("res://scripts/selection/visual/selection_art_resolver.gd")

var players: Array = []
var arrived: Dictionary = {}
var avatars: Dictionary = {}

@onready var status_label: Label = $Status

func _ready() -> void:
	resized.connect(_layout)

## roster 条目格式：{"id": Variant, "name": String, "avatar": String | Texture2D, "avatar_texture": Texture2D}
func configure_waiting(roster: Array, arrived_ids: Array, status_text: String = "") -> void:
	configure(roster, arrived_ids, status_text)

func configure(roster: Array, arrived_ids: Array, status_text: String = "") -> void:
	if not is_node_ready():
		await ready
	if not status_text.is_empty():
		status_label.text = status_text
	players = roster.duplicate(true)
	arrived.clear()
	for id in arrived_ids:
		arrived[id] = true
	for node in avatars.values():
		if is_instance_valid(node):
			node.queue_free()
	avatars.clear()
	var empty_image := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	empty_image.fill(Color(0.12, 0.16, 0.22, 1.0))
	var fallback_tex := ImageTexture.create_from_image(empty_image)
	for player in players:
		if not player is Dictionary or not player.has("id") or avatars.has(player.id):
			continue
		var avatar: TextureRect = $Templates/Avatar.duplicate()
		var raw_tex: Variant = player.get("avatar_texture", player.get("avatar", ""))
		var tex: Texture2D = raw_tex if raw_tex is Texture2D else Art.load_texture(str(raw_tex))
		avatar.texture = tex if tex != null else fallback_tex
		avatar.material = avatar.material.duplicate()
		avatar.tooltip_text = str(player.get("name", player.id))
		avatar.visible = true
		$Avatars.add_child(avatar)
		avatars[player.id] = avatar
		_update_avatar(player.id)
	_layout()

func set_status(text: String) -> void:
	if is_node_ready():
		status_label.text = text

func set_player_arrived(player_id: Variant, value := true) -> void:
	var was_arrived := arrived.has(player_id)
	if value:
		arrived[player_id] = true
	else:
		arrived.erase(player_id)
	if avatars.has(player_id):
		_update_avatar(player_id)
	if value and not was_arrived and is_node_ready():
		player_arrived_visual.emit(player_id)

func _update_avatar(player_id: Variant) -> void:
	avatars[player_id].material.set_shader_parameter("arrival", 1.0 if arrived.has(player_id) else 0.0)

func _layout() -> void:
	if not is_node_ready():
		return
	var count := avatars.size()
	var center := size * 0.5
	var radius := minf(size.x, size.y) * 0.29
	var diameter := minf(104.0, minf(size.x, size.y) * 0.13)
	if count > 1:
		diameter = minf(diameter, 2.0 * radius * sin(PI / float(count)) * 0.8)
	var index := 0
	for avatar in avatars.values():
		var angle := -PI * 0.5 + TAU * float(index) / maxi(count, 1)
		avatar.size = Vector2.ONE * diameter
		avatar.position = center + Vector2(cos(angle), sin(angle)) * radius - avatar.size * 0.5
		index += 1
