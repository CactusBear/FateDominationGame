extends RigidBody3D

## 3D 赛璐璐树脂 D10 骰子：支持进程内隐藏真实物理录制 + D5d 刚体自同构精确对齐到权威目标点数，
## 保证每帧碰撞外轮廓 100% 吻合物理凸包且落面严格等于权威点数，零外部子进程依赖。

signal settled(player_id: int, measured_face: int)
signal precompute_finished(player_id: int, trajectory: Dictionary)
signal throw_failed(player_id: int)
signal table_impacted(player_id: int, impact_strength: float, bounce_index: int)

const CEL_SHADER = preload("res://assets/scenes/selection_room/shaders/cel_body.gdshader")
const OUTLINE_SHADER = preload("res://assets/scenes/selection_room/shaders/cel_outline.gdshader")
const INK = preload("res://scripts/selection/visual/cel_ink.gd")
const PALETTE_PATH := "res://assets/scenes/selection_room/models/cel_palette.json"

var player_id := -1
var faces: Array = []
var model: Node3D
var rolling := false
var recording := false
var settled_value := -1
var elapsed := 0.0
var quiet_time := 0.0
var throw_count := 0
var table_target := Vector3.ZERO
var random := RandomNumberGenerator.new()
var minimum_height := INF
var maximum_height := -INF
var contact_seen := false
var bounding_radius := 1.15
var resting_height := 0.92
var die_color := Color(0.92, 0.87, 0.73, 1.0)
@export var model_scale := 1.1
@export var launch_speed_factor := 1.35
@export var motion_speed := 2.0
@export var glow_period := 3.0

var glow_value := -1
var glow_phase := 0.0
var glow_mesh: MeshInstance3D
var glow_materials: Array[StandardMaterial3D] = []
var original_overrides: Array[Material] = []
var cel_material: ShaderMaterial

var _record_frames: Array = []
var _record_time := 0.0
var _record_attempts := 0
var replay_frames: Array = []
var replay_time := 0.0
var replay_cursor := 0
var replay_value := -1
var _replay_playback_rate := 1.0
var _replay_impacts: Array[Dictionary] = []
var _replay_impact_cursor := 0

func setup(id: int, descriptor: Dictionary) -> void:
	player_id = id
	faces = descriptor.faces
	model = load(descriptor.path).instantiate()
	add_child(model)
	model.scale = Vector3.ONE * model_scale
	var body_mesh := _find_body_mesh(model)
	assert(body_mesh != null, "骰子必须包含独立的本体网格")
	var shape := body_mesh.mesh.create_convex_shape(true, false)
	var points := shape.points
	var max_r := 0.0
	for i in points.size():
		points[i] = body_mesh.transform * points[i] * model_scale
		max_r = maxf(max_r, points[i].length())
	shape.points = points
	bounding_radius = maxf(max_r, 0.5)
	resting_height = _compute_resting_height(points)
	$Collision.shape = shape
	# 录制时仅与桌面地板（第 1 层）碰撞，彼此不互撞干扰；最终防穿模由放射状走廊重映射保证。
	collision_layer = 0
	collision_mask = 1
	_apply_cel_style(descriptor, body_mesh)
	model.add_child(INK.build(body_mesh))
	random.randomize()
	freeze = true
	visible = false
	set_physics_process(false)
	set_process(false)

func _apply_cel_style(descriptor: Dictionary, body_mesh: MeshInstance3D) -> void:
	var palette_text := FileAccess.get_file_as_string(PALETTE_PATH)
	var palette = JSON.parse_string(palette_text)
	var rgba: Array = palette.get(String(descriptor.path).get_file(), [0.5, 0.5, 0.5, 1.0]) if palette is Dictionary else [0.5, 0.5, 0.5, 1.0]
	die_color = Color(rgba[0], rgba[1], rgba[2], rgba[3])
	cel_material = ShaderMaterial.new()
	cel_material.shader = CEL_SHADER
	cel_material.set_shader_parameter("base_color", die_color)
	var outline := ShaderMaterial.new()
	outline.shader = OUTLINE_SHADER
	cel_material.next_pass = outline
	body_mesh.material_override = cel_material
	for node in model.find_children("*", "MeshInstance3D", true, false):
		if node == body_mesh:
			continue
		for surface in node.mesh.get_surface_count():
			var original = node.get_active_material(surface)
			if not original is StandardMaterial3D:
				continue
			var material: StandardMaterial3D = original.duplicate()
			material.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
			material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
			material.metallic = 0.0
			material.roughness = 1.0
			material.clearcoat_enabled = false
			material.albedo_color = Color(0.92, 0.79, 0.48) if "_Number_" in node.name else Color(0.78, 0.58, 0.26)
			node.set_surface_override_material(surface, material)

func _find_body_mesh(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D and not "Number" in node.name:
		return node
	for child in node.get_children():
		var found := _find_body_mesh(child)
		if found != null:
			return found
	return null

func read_upward_face() -> int:
	var best_dot := -INF
	var value := -1
	for face in faces:
		var normal := Vector3(float(face.normal[0]), float(face.normal[1]), float(face.normal[2]))
		var score: float = (model.global_basis.orthonormalized() * normal).dot(Vector3.UP)
		if score > best_dot:
			best_dot = score
			value = int(face.value)
	return value

func face_alignment() -> float:
	var best := -1.0
	for face in faces:
		var normal := Vector3(float(face.normal[0]), float(face.normal[1]), float(face.normal[2]))
		best = maxf(best, (model.global_basis.orthonormalized() * normal).dot(Vector3.UP))
	return best

## 隐藏后台真实物理试抛，采集自然弹跳停稳轨迹（不拉起外部子进程）。
func start_hidden_precompute(fast_speed := 3.0) -> void:
	stop_result_glow()
	_record_attempts = 0
	motion_speed = fast_speed
	_begin_hidden_attempt()

func _begin_hidden_attempt() -> void:
	_record_attempts += 1
	if _record_attempts > 6:
		recording = false
		rolling = false
		freeze = true
		set_physics_process(false)
		precompute_finished.emit(player_id, build_fallback_trajectory())
		return
	recording = true
	_record_time = 0.0
	_record_frames = []
	_launch_rigid_body(false)
	_record_frames.append(_current_pose(0.0))

func _compute_resting_height(convex_points: PackedVector3Array) -> float:
	var n0 := _face_normal(0)
	if n0 == Vector3.ZERO or convex_points.is_empty():
		return bounding_radius * 0.8
	var q_rest := Quaternion(n0, Vector3.UP).normalized()
	var lowest := INF
	for p in convex_points:
		lowest = minf(lowest, (q_rest * p).y)
	return maxf(-lowest, bounding_radius * 0.5)

func _launch_rigid_body(show_visual: bool) -> void:
	gravity_scale = motion_speed * motion_speed
	linear_damp = 0.28 * motion_speed
	angular_damp = 0.95 * motion_speed
	rolling = true
	settled_value = -1
	elapsed = 0.0
	quiet_time = 0.0
	contact_seen = false
	minimum_height = INF
	maximum_height = -INF
	freeze = true
	# 在平坦大桌面的标准局部参考系内沿 +X 自由弹跳滚停，随后由 DiceTrajectoryLayout 做刚体旋转与平移对齐专属安全走廊。
	global_position = Vector3(0.0, random.randf_range(3.5, 4.4), 0.0)
	quaternion = Quaternion.from_euler(Vector3(random.randf_range(-PI, PI), random.randf_range(-PI, PI), random.randf_range(-PI, PI)))
	model.quaternion = Quaternion.IDENTITY
	linear_velocity = Vector3(random.randf_range(5.8, 7.8) * launch_speed_factor, -0.45, random.randf_range(-0.35, 0.35)) * motion_speed
	angular_velocity = Vector3(random.randf_range(-9, 9), random.randf_range(-9, 9), random.randf_range(-9, 9)) * motion_speed
	visible = show_visual
	sleeping = false
	freeze = false
	set_physics_process(true)

func _current_pose(t: float) -> Array:
	var p := global_position
	var q := quaternion
	return [t, p.x, p.y, p.z, q.x, q.y, q.z, q.w]

## 利用正十面体 D5d 旋转对称群（10 个精确刚体自同构）将自然落面精确映到目标面，碰撞体与视觉 100% 重合。
func compute_d5d_alignment(target_face_value: int, natural_face_value: int) -> Quaternion:
	var target_mod := posmod(target_face_value, 10)
	var natural_mod := posmod(natural_face_value, 10)
	var n_target := _face_normal(target_mod)
	var n_natural := _face_normal(natural_mod)
	if n_target == Vector3.ZERO or n_natural == Vector3.ZERO:
		return Quaternion.IDENTITY
	var best_dot := -INF
	var best_basis := Basis.IDENTITY
	for flip in 2:
		var flip_basis := Basis.IDENTITY if flip == 0 else Basis(Vector3.FORWARD, PI)
		for k in 5:
			var cand := Basis(Vector3.UP, float(k) * TAU / 5.0) * flip_basis
			var score := (cand * n_target).dot(n_natural)
			if score > best_dot:
				best_dot = score
				best_basis = cand
	return best_basis.get_rotation_quaternion().normalized()

func _face_normal(face_value: int) -> Vector3:
	for face in faces:
		if int(face.value) == face_value:
			return Vector3(float(face.normal[0]), float(face.normal[1]), float(face.normal[2])).normalized()
	return Vector3.ZERO

## 极端环境兜底轨迹：在标准 +X 方向自然弹跳并精确贴地停稳，交由 DiceTrajectoryLayout 统一映射到安全走廊。
func build_fallback_trajectory() -> Dictionary:
	var n0 := _face_normal(0)
	var end_q := Quaternion(n0, Vector3.UP).normalized()
	var start_q := Quaternion.from_euler(Vector3(1.4, 2.2, 0.9)).normalized()
	var samples: Array = []
	var steps := 48
	var duration := 1.05
	var travel := 9.2
	for i in steps + 1:
		var u := float(i) / float(steps)
		var t := u * duration
		var x := lerpf(0.0, travel, 1.0 - pow(1.0 - u, 2.2))
		var bounce := absf(sin(u * PI * 2.5)) * pow(1.0 - u, 1.8) * 2.7
		var y := resting_height + bounce
		var q := start_q.slerp(end_q, minf(1.0, u * 1.15))
		samples.append([t, x, y, 0.0, q.x, q.y, q.z, q.w])
	return {"player_id": player_id, "natural_value": 0, "frames": samples, "playback_rate": 1.0}

func play_aligned_trajectory(trajectory: Dictionary, target_value: int) -> bool:
	var samples: Array = trajectory.get("frames", [])
	if rolling or samples.size() < 2:
		return false
	stop_result_glow()
	recording = false
	freeze = true
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	var natural_val := int(trajectory.get("natural_value", 0))
	model.quaternion = compute_d5d_alignment(target_value, natural_val)
	replay_frames = samples
	replay_time = 0.0
	replay_cursor = 0
	replay_value = target_value
	_replay_playback_rate = float(trajectory.get("playback_rate", 1.0))
	_replay_impacts = _extract_replay_impacts(samples)
	_replay_impact_cursor = 0
	throw_count += 1
	settled_value = -1
	rolling = true
	visible = true
	_apply_recorded_pose(replay_frames[0])
	set_physics_process(true)
	return true

func snap_to_result(trajectory: Dictionary, target_value: int) -> void:
	var samples: Array = trajectory.get("frames", [])
	if samples.is_empty():
		return
	stop_result_glow()
	recording = false
	rolling = false
	freeze = true
	set_physics_process(false)
	var natural_val := int(trajectory.get("natural_value", 0))
	model.quaternion = compute_d5d_alignment(target_value, natural_val)
	_apply_recorded_pose(samples.back())
	visible = true
	settled_value = target_value
	show_result_glow(posmod(target_value, 10))

func _physics_process(delta: float) -> void:
	if not rolling:
		return
	if not replay_frames.is_empty():
		_advance_replay(delta)
		return
	elapsed += delta * motion_speed
	minimum_height = minf(minimum_height, global_position.y)
	maximum_height = maxf(maximum_height, global_position.y)
	contact_seen = contact_seen or get_contact_count() > 0
	if recording:
		_record_time += delta
		_record_frames.append(_current_pose(_record_time))
	if elapsed > 0.45 and contact_seen and linear_velocity.length() < 0.14 * motion_speed and angular_velocity.length() < 0.14 * motion_speed:
		quiet_time += delta * motion_speed
	else:
		quiet_time = 0.0
	if quiet_time >= 0.42:
		if absf(global_position.x) > 42.0 or absf(global_position.z) > 32.0 or global_position.y < 0.1:
			_handle_physics_failure()
			return
		if face_alignment() < 0.96:
			apply_torque_impulse(Vector3(random.randf_range(-0.14, 0.14), 0, random.randf_range(-0.14, 0.14)) * motion_speed)
			quiet_time = 0.0
			return
		rolling = false
		settled_value = read_upward_face()
		freeze = true
		set_physics_process(false)
		if recording:
			recording = false
			_record_frames.append(_current_pose(_record_time + 1.0 / 60.0))
			precompute_finished.emit(player_id, {
				"player_id": player_id,
				"natural_value": settled_value,
				"frames": _record_frames.duplicate(true),
				"playback_rate": clampf(2.0 / maxf(motion_speed, 0.5), 0.55, 1.0),
			})
		else:
			settled.emit(player_id, settled_value)
	elif elapsed > 9.0 or absf(global_position.x) > 46.0 or absf(global_position.z) > 36.0 or global_position.y < -2.0:
		if elapsed < 1.2:
			return
		_handle_physics_failure()

func _handle_physics_failure() -> void:
	rolling = false
	freeze = true
	set_physics_process(false)
	if recording:
		_begin_hidden_attempt.call_deferred()
	else:
		throw_failed.emit(player_id)

func _apply_recorded_pose(sample: Array) -> void:
	global_position = Vector3(sample[1], sample[2], sample[3])
	quaternion = Quaternion(sample[4], sample[5], sample[6], sample[7]).normalized()

func _advance_replay(delta: float) -> void:
	replay_time += delta * _replay_playback_rate
	_emit_due_replay_impacts(replay_time)
	var end_time := float(replay_frames.back()[0])
	if replay_time >= end_time:
		_emit_due_replay_impacts(end_time + 1.0)
		_apply_recorded_pose(replay_frames.back())
		replay_frames = []
		_replay_impacts.clear()
		_replay_impact_cursor = 0
		rolling = false
		set_physics_process(false)
		settled_value = replay_value
		settled.emit(player_id, settled_value)
		return
	while replay_cursor + 1 < replay_frames.size() - 1 and float(replay_frames[replay_cursor + 1][0]) <= replay_time:
		replay_cursor += 1
	var a: Array = replay_frames[replay_cursor]
	var b: Array = replay_frames[replay_cursor + 1]
	var span := maxf(float(b[0]) - float(a[0]), 0.0001)
	var weight := clampf((replay_time - float(a[0])) / span, 0.0, 1.0)
	global_position = Vector3(a[1], a[2], a[3]).lerp(Vector3(b[1], b[2], b[3]), weight)
	quaternion = Quaternion(a[4], a[5], a[6], a[7]).normalized().slerp(Quaternion(b[4], b[5], b[6], b[7]).normalized(), weight)


func _emit_due_replay_impacts(current_time: float) -> void:
	while _replay_impact_cursor < _replay_impacts.size():
		var impact: Dictionary = _replay_impacts[_replay_impact_cursor]
		if float(impact.t) > current_time:
			break
		_replay_impact_cursor += 1
		table_impacted.emit(player_id, float(impact.strength), int(impact.bounce_index))


## 从已录制的可见轨迹中提取真实落桌谷底（隐藏录制期间不发声，仅可见回放同步触发撞桌/弹跳信号）。
func _extract_replay_impacts(samples: Array) -> Array[Dictionary]:
	var impacts: Array[Dictionary] = []
	if samples.size() < 3:
		return impacts
	var table_band := resting_height + 0.35
	var peak_y := float(samples[0][2])
	var last_t := -1.0
	var descending := false
	for i in range(1, samples.size() - 1):
		var y_prev := float(samples[i - 1][2])
		var y_curr := float(samples[i][2])
		var y_next := float(samples[i + 1][2])
		var t_curr := float(samples[i][0])
		if y_curr > peak_y:
			peak_y = y_curr
		if y_curr < y_prev - 0.002:
			descending = true
		var is_trough := descending and y_curr <= table_band and y_curr <= y_prev and y_curr <= y_next + 0.002
		var drop := peak_y - y_curr
		if is_trough and drop >= 0.08 and (last_t < 0.0 or t_curr - last_t >= 0.065):
			var strength := clampf(drop / 2.2, 0.15, 1.0)
			impacts.append({"t": t_curr, "strength": strength, "bounce_index": impacts.size()})
			last_t = t_curr
			peak_y = y_curr
			descending = false
			if impacts.size() >= 5:
				break
	# 兜底：若轨迹极其平顺没有反弹峰，在首次触桌瞬间仍给一次主落桌撞击。
	if impacts.is_empty():
		for i in range(1, samples.size()):
			var y_curr := float(samples[i][2])
			if y_curr <= resting_height + 0.28:
				var drop := maxf(float(samples[0][2]) - y_curr, 0.4)
				impacts.append({"t": float(samples[i][0]), "strength": clampf(drop / 2.2, 0.35, 1.0), "bounce_index": 0})
				break
	return impacts

func _find_digit_mesh(node: Node, value: int) -> MeshInstance3D:
	if node is MeshInstance3D and "_Number_" in node.name:
		var suffix := String(node.name).get_slice("_Number_", 1)
		if suffix.get_slice("_", 0).get_slice(".", 0).to_int() == value:
			return node
	for child in node.get_children():
		var found := _find_digit_mesh(child, value)
		if found != null:
			return found
	return null

func show_result_glow(value: int) -> bool:
	var face_val := posmod(value, 10)
	if glow_value == face_val and glow_mesh != null:
		return true
	if rolling:
		return false
	stop_result_glow()
	glow_mesh = _find_digit_mesh(model, face_val)
	if glow_mesh == null:
		return false
	for surface in glow_mesh.mesh.get_surface_count():
		var source := glow_mesh.get_active_material(surface)
		if not source is StandardMaterial3D:
			stop_result_glow()
			return false
		original_overrides.append(glow_mesh.get_surface_override_material(surface))
		var material: StandardMaterial3D = source.duplicate()
		material.emission_enabled = true
		material.emission = Color(1.0, 0.86, 0.55)
		material.emission_energy_multiplier = 0.35
		material.albedo_color = Color(0.64, 0.40, 0.08)
		glow_mesh.set_surface_override_material(surface, material)
		glow_materials.append(material)
	glow_value = face_val
	glow_phase = 0.0
	set_process(true)
	return true

func stop_result_glow() -> void:
	if is_instance_valid(glow_mesh):
		for surface in original_overrides.size():
			glow_mesh.set_surface_override_material(surface, original_overrides[surface])
	glow_mesh = null
	glow_value = -1
	glow_materials.clear()
	original_overrides.clear()
	set_process(false)

func _process(delta: float) -> void:
	glow_phase = fmod(glow_phase + delta, glow_period)
	var breath := 0.5 - 0.5 * cos(TAU * glow_phase / glow_period)
	for material in glow_materials:
		material.emission_energy_multiplier = lerpf(0.35, 1.8, breath)
		material.albedo_color = Color(0.64, 0.40, 0.08).lerp(Color(1.0, 1.0, 0.88), breath)
