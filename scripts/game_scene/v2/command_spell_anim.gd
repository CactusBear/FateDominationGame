extends RefCounted
## 与公开战报同序。只消费新增加的使用记录，不根据资源增减或效果文本猜测。
## 视觉结构：暗幕黑边 → 两翼卡图虚影 → 双层旋转法阵 → 巨型抠底纹章虚影与色散残影 →
## 金绯切角卡框与御主完整令咒主卡（含纹章自发光与扫光）→ 冲击波/速度线/火星/敕令铭牌。
## 音效节拍：用户实测锁定提前 140ms（含本机延迟约 16ms），扣除设备延迟后动态设为 125ms 偏移，本机约 0.24s 触发。

const Layers = preload("res://scripts/game_scene/v2/match_settlement_layers.gd")
const Vfx = preload("res://scripts/game_scene/v2/command_spell_vfx.gd")
const GhostShader := preload("res://assets/shaders/command_spell_ghost.gdshader")
const SfxIdsRef = preload("res://scripts/audio/sfx_ids.gd")
const NORMAL_CARD_REL_PATH := "command_spells/normal_command_spell.png"

const DURATION := 1.82
const BURST_AT := 0.38
const SFX_PEAK_OFFSET := 0.125
const SECONDARY_AT := 0.70
const EMBLEM_REGION_Y := 0.72

var _layer: CanvasLayer
var _stage: Control
var _backdrop: Vfx.Backdrop
var _wing_left: TextureRect
var _wing_right: TextureRect
var _circle: Layers.MagicCircle
var _emblem_big: TextureRect
var _emblem_echo: TextureRect
var _card_frame: Vfx.CardFrame
var _hero_card: TextureRect
var _fg_fx: Vfx.ForegroundFx

var _mat_wing_l: ShaderMaterial
var _mat_wing_r: ShaderMaterial
var _mat_emblem_big: ShaderMaterial
var _mat_emblem_echo: ShaderMaterial
var _mat_hero: ShaderMaterial

var _card_face: Texture2D
var _face_profile: Dictionary = {}
var _profile_cache: Dictionary = {}
var _caster: String = ""
var _cursor := -1
var _elapsed := 0.0
var _burst_sfx_fired := false
var _play_seed := 1

func is_busy() -> bool:
	return is_instance_valid(_layer) and _layer.visible

func card_face_texture() -> Texture2D:
	return _card_face

func face_profile() -> Dictionary:
	return _face_profile.duplicate()

func sync(board: Control, view: Dictionary, delta: float) -> void:
	var uses: Array = view.get("command_spell_uses", [])
	var replay: bool = board.network_session != null and board.network_session.get("read_only_replay") == true
	# 新建、重连、回滚或旧版快照先对齐历史。录像跳转不追播沿途的令咒。
	if _cursor < 0 or uses.size() < _cursor or replay or view.get("game_over", false) or not view.has("command_spell_uses"):
		_cursor = uses.size() if view.has("command_spell_uses") else -1
		if is_busy(): _layer.hide()
		return
	if not is_busy():
		if _cursor == uses.size(): return
		if not is_instance_valid(_layer): _build(board)
		var actor := int(uses[_cursor])
		var use_images: Array = view.get("command_spell_use_images", [])
		var special_image: String = str(use_images[_cursor]) if _cursor < use_images.size() else ""
		_cursor += 1
		var player: Dictionary = board._view_player_in(view, actor)
		var master_image: String = str(player.get("master_command_spell_image", ""))
		# 优先级：本次发动的特殊令咒卡图 -> 御主默认令咒卡图 -> 通用令咒卡面
		_card_face = _load_card_texture(special_image)
		if _card_face == null:
			_card_face = _load_card_texture(master_image)
		if _card_face == null:
			_card_face = _load_normal_card_texture()
		_face_profile = _get_profile(_card_face)
		for mat: ShaderMaterial in [_mat_wing_l, _mat_wing_r, _mat_emblem_big, _mat_emblem_echo, _mat_hero]:
			mat.set_shader_parameter("bg_mode", int(_face_profile.bg_mode))
			mat.set_shader_parameter("emblem_cut_y", float(_face_profile.emblem_cut_y))
			mat.set_shader_parameter("tint", _face_profile.tint)
			mat.set_shader_parameter("hot_tint", _face_profile.hot_tint)
		for node: TextureRect in [_wing_left, _wing_right, _emblem_big, _emblem_echo, _hero_card]:
			node.texture = _card_face
			node.visible = _card_face != null
		_caster = board._player_name(actor).strip_edges().left(18)
		if _caster.is_empty(): _caster = "玩家 %d" % actor
		_fg_fx.caster = _caster
		_play_seed += 17 + actor * 31
		_fg_fx.reset_sparks(_play_seed)
		_elapsed = 0.0
		_burst_sfx_fired = false
		_layer.show()
		_apply_frame(board)
		return
	_elapsed += delta
	if _elapsed >= DURATION:
		_stage.position = Vector2.ZERO
		_layer.hide()
		return
	var output_lat := clampf(AudioServer.get_output_latency() + AudioServer.get_time_to_next_mix(), 0.0, 0.18)
	var sfx_at := maxf(0.0, BURST_AT - SFX_PEAK_OFFSET - output_lat)
	if not _burst_sfx_fired and _elapsed >= sfx_at:
		_burst_sfx_fired = true
		_emit_sfx(board, SfxIdsRef.COMMAND_SPELL, {"duck_bgm": true, "ignore_cooldown": true})
	_apply_frame(board)

func _apply_frame(board: Control) -> void:
	var t := _elapsed / DURATION
	var alpha := smoothstep(0.0, 0.07, t) * (1.0 - smoothstep(0.77, 1.0, t))
	var burst_t := clampf((_elapsed - BURST_AT) / 0.72, 0.0, 1.0) if _elapsed >= BURST_AT else 0.0
	var secondary_t := clampf((_elapsed - SECONDARY_AT) / 0.62, 0.0, 1.0) if _elapsed >= SECONDARY_AT else 0.0
	var burst_peak := exp(-maxf(_elapsed - BURST_AT, 0.0) * 6.5) if _elapsed >= BURST_AT else 0.0
	var sec_peak := exp(-maxf(_elapsed - SECONDARY_AT, 0.0) * 7.5) * 0.55 if _elapsed >= SECONDARY_AT else 0.0
	var energy := clampf(burst_peak + sec_peak, 0.0, 1.25)

	var bounds := board.get_viewport_rect().size
	var min_side := minf(bounds.x, bounds.y)
	var radius := min_side * 0.345
	var center := bounds * Vector2(0.5, 0.39)

	# 爆发瞬间轻微镜头震动（随时间迅速阻尼归零）
	var shake := Vector2.ZERO
	if _elapsed >= BURST_AT and _elapsed < BURST_AT + 0.28:
		var s_env := pow(1.0 - (_elapsed - BURST_AT) / 0.28, 2.0) * min_side * 0.015
		shake = Vector2(sin(_elapsed * 145.0), cos(_elapsed * 119.0 + 0.9)) * s_env
	_stage.position = shake

	# 1. 背景暗幕 + 光井 + 电影黑边
	_backdrop.progress = t
	_backdrop.burst_energy = energy
	_backdrop.center = center
	_backdrop.radius = radius
	_backdrop.alpha_env = alpha
	_backdrop.queue_redraw()

	# 2. 双层旋转魔术阵（爆发瞬间骤然外扩）
	var spread := 0.48 + 0.46 * ease(minf(_elapsed / BURST_AT, 1.0), 0.26) + 0.22 * ease(burst_t, 0.35) + 0.08 * t
	_circle.size = Vector2.ONE * radius * 2.0 * spread
	_circle.position = center - _circle.size * 0.5
	_circle.age = 0.95 + _elapsed * 2.65
	_circle.modulate.a = alpha * (0.78 + burst_peak * 0.35)
	_circle.queue_redraw()

	# 计算卡面原比例与纹章上半区比例，防止拉伸
	var tex_size := _card_face.get_size() if _card_face != null else Vector2(544.0, 768.0)
	if tex_size.x <= 1.0 or tex_size.y <= 1.0:
		tex_size = Vector2(544.0, 768.0)
	var cut_y := float(_face_profile.get("emblem_cut_y", EMBLEM_REGION_Y))
	var emblem_aspect_size := Vector2(tex_size.x, tex_size.y * cut_y)

	# 3. 巨型抠底纹章虚影：蓄势坍缩 → 爆发破框炸开 → 驻留余辉
	var big_scale := 0.0
	var big_alpha := 0.0
	var big_chroma := 0.004
	var big_heat := 0.35
	if _elapsed < BURST_AT:
		var c_u := ease(clampf(_elapsed / BURST_AT, 0.0, 1.0), 0.42)
		big_scale = lerpf(2.55, 1.12, c_u)
		big_alpha = smoothstep(0.0, 0.14, _elapsed) * lerpf(0.28, 0.72, c_u)
		big_chroma = lerpf(0.014, 0.003, c_u)
		big_heat = lerpf(0.15, 0.85, c_u)
	else:
		var b_u := ease(burst_t, 0.34)
		big_scale = lerpf(1.12, 2.38, b_u)
		big_alpha = (1.0 - smoothstep(0.14, 1.0, burst_t)) * 0.68
		big_chroma = lerpf(0.016, 0.005, b_u)
		big_heat = lerpf(1.45, 0.25, b_u)
	_place_scaled_rect(_emblem_big, center, emblem_aspect_size, radius * 1.48 * big_scale)
	_mat_emblem_big.set_shader_parameter("alpha_mult", big_alpha * alpha)
	_mat_emblem_big.set_shader_parameter("heat", big_heat)
	_mat_emblem_big.set_shader_parameter("chroma_shift", big_chroma)

	# 4. 二次跟随残影（爆发和余震时提供重重虚影的立体感）
	var echo_scale := 1.45
	var echo_alpha := 0.0
	if _elapsed >= BURST_AT:
		var e_u := ease(clampf((_elapsed - BURST_AT - 0.08) / 0.86, 0.0, 1.0), 0.38)
		echo_scale = lerpf(1.22, 2.85, e_u)
		echo_alpha = sin(clampf((_elapsed - BURST_AT - 0.08) / 0.86, 0.0, 1.0) * PI) * 0.42
	if _elapsed >= SECONDARY_AT:
		var s_u := ease(secondary_t, 0.4)
		echo_scale = maxf(echo_scale, lerpf(1.10, 2.25, s_u))
		echo_alpha = maxf(echo_alpha, (1.0 - s_u) * 0.40)
	_place_scaled_rect(_emblem_echo, center, emblem_aspect_size, radius * 1.48 * echo_scale)
	_mat_emblem_echo.set_shader_parameter("alpha_mult", echo_alpha * alpha)
	_mat_emblem_echo.set_shader_parameter("heat", 0.6 + sec_peak)
	_mat_emblem_echo.set_shader_parameter("chroma_shift", 0.011)

	# 5. 左右两翼对称卡图虚影（从中心张开，横向拉满电影气势）
	var wing_enter := ease(clampf((_elapsed - 0.18) / 0.34, 0.0, 1.0), 0.28)
	var wing_spread := minf(bounds.x * 0.265, radius * 1.42) * (0.35 + 0.65 * wing_enter) + burst_t * radius * 0.18
	var wing_h := radius * (1.32 + 0.18 * wing_enter + sec_peak * 0.06)
	var wing_alpha := smoothstep(0.16, 0.42, _elapsed) * (0.50 + burst_peak * 0.25) * (1.0 - smoothstep(0.75, 0.98, t))
	for item in [[_wing_left, _mat_wing_l, -1.0], [_wing_right, _mat_wing_r, 1.0]]:
		var rect: TextureRect = item[0]
		var mat: ShaderMaterial = item[1]
		var side: float = item[2]
		var w_center := center + Vector2(side * wing_spread, radius * 0.06 + (1.0 - wing_enter) * 18.0)
		_place_scaled_rect(rect, w_center, tex_size, wing_h)
		rect.rotation = side * lerpf(0.03, 0.16, wing_enter)
		mat.set_shader_parameter("alpha_mult", wing_alpha * alpha)
		mat.set_shader_parameter("heat", 0.22 + burst_peak * 0.65)
		mat.set_shader_parameter("chroma_shift", 0.005 + burst_peak * 0.009)

	# 6. 中央主卡：完整御主专属令咒卡面 + 切角金绯铭框
	var card_in := ease(clampf(_elapsed / 0.24, 0.0, 1.0), 0.24)
	var punch := 1.0 + burst_peak * 0.12 + sec_peak * 0.04
	var hero_scale := lerpf(0.76, 1.0, card_in) * punch * (1.0 + (t - 0.5) * 0.03)
	var hero_h := radius * 1.46 * hero_scale
	var hero_size := tex_size * (hero_h / maxf(tex_size.x, tex_size.y))
	var lift_y := (1.0 - card_in) * 28.0 - sin(clampf((_elapsed - BURST_AT) / 0.9, 0.0, 1.0) * PI) * 8.0
	var hero_center := center + Vector2(0.0, -radius * 0.02 + lift_y)
	var hero_rect := Rect2(hero_center - hero_size * 0.5, hero_size)
	var tilt := (1.0 - card_in) * -0.09
	_hero_card.size = hero_size
	_hero_card.position = hero_rect.position
	_hero_card.pivot_offset = hero_size * 0.5
	_hero_card.rotation = tilt
	var sheen_u := clampf((_elapsed - 0.36) / 0.92, 0.0, 1.0)
	_mat_hero.set_shader_parameter("alpha_mult", alpha * smoothstep(0.0, 0.12, _elapsed))
	_mat_hero.set_shader_parameter("heat", 0.20 + energy * 0.85)
	_mat_hero.set_shader_parameter("emblem_boost", 0.32 + energy * 1.35)
	_mat_hero.set_shader_parameter("sheen_pos", lerpf(-0.9, 2.0, sheen_u) if _elapsed >= 0.36 else -1.5)

	_card_frame.card_rect = hero_rect
	_card_frame.alpha_env = alpha * smoothstep(0.02, 0.16, _elapsed)
	_card_frame.energy = energy
	_card_frame.tilt_rad = tilt
	_card_frame.queue_redraw()

	# 7. 前景冲击波、速度线、火花与标题条
	_fg_fx.progress = t
	_fg_fx.elapsed = _elapsed
	_fg_fx.burst_t = burst_t
	_fg_fx.secondary_t = secondary_t
	_fg_fx.center = center
	_fg_fx.radius = radius
	_fg_fx.alpha_env = alpha
	_fg_fx.queue_redraw()

func _load_card_texture(path: String) -> Texture2D:
	if path.is_empty() or not LoadHelper.texture_exists(path):
		return null
	return LoadHelper.load_texture(path)

func _load_normal_card_texture() -> Texture2D:
	var card := LoadCommandSpell.get_normal()
	if card != null:
		var from_card := _load_card_texture(str(card._card_img))
		if from_card != null:
			return from_card
	var external_path := LoadHelper.get_data_dir().path_join(NORMAL_CARD_REL_PATH)
	var from_ext := _load_card_texture(external_path)
	if from_ext != null:
		return from_ext
	return _load_card_texture("res://data/" + NORMAL_CARD_REL_PATH)

func _get_profile(tex: Texture2D) -> Dictionary:
	var key := tex.get_rid().get_id() if tex != null else 0
	if key != 0 and _profile_cache.has(key):
		return _profile_cache[key]
	var prof := Vfx.inspect_card_face(tex)
	if key != 0:
		_profile_cache[key] = prof
	return prof

func _place_scaled_rect(node: TextureRect, center: Vector2, aspect_size: Vector2, target_max_side: float) -> void:
	var s := aspect_size * (target_max_side / maxf(aspect_size.x, aspect_size.y))
	node.size = s
	node.position = center - s * 0.5
	node.pivot_offset = s * 0.5

func _emit_sfx(board: Control, sfx_id: String, overrides: Dictionary = {}) -> void:
	if board == null or not is_instance_valid(board) or sfx_id.is_empty():
		return
	var bridge := board.get_node_or_null("BattleSfxBridge")
	if bridge != null and bridge.has_method("emit_anim_landing_sfx"):
		bridge.call("emit_anim_landing_sfx", sfx_id, overrides)
		return
	var sfx := board.get_node_or_null("/root/SfxManager")
	if sfx != null and sfx.has_method("play"):
		sfx.call("play", sfx_id, overrides)

func _make_shader_rect(mode: int, tint: Color, hot_tint: Color, soft_edge: float) -> Dictionary:
	var rect := TextureRect.new()
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_SCALE
	var mat := ShaderMaterial.new()
	mat.shader = GhostShader
	mat.set_shader_parameter("mode", mode)
	mat.set_shader_parameter("tint", tint)
	mat.set_shader_parameter("hot_tint", hot_tint)
	mat.set_shader_parameter("soft_edge", soft_edge)
	mat.set_shader_parameter("alpha_mult", 0.0)
	rect.material = mat
	return {"node": rect, "mat": mat}

func _build(board: Control) -> void:
	_layer = CanvasLayer.new()
	_layer.name = "CommandSpell"
	_layer.layer = 101
	board.add_child(_layer)

	_stage = Control.new()
	_stage.name = "Stage"
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_layer.add_child(_stage)

	_backdrop = Vfx.Backdrop.new()
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stage.add_child(_backdrop)

	var wing_l := _make_shader_rect(1, Color("d82438"), Color("ffd485"), 0.11)
	_wing_left = wing_l.node
	_mat_wing_l = wing_l.mat
	_stage.add_child(_wing_left)

	var wing_r := _make_shader_rect(1, Color("d82438"), Color("ffd485"), 0.11)
	_wing_right = wing_r.node
	_mat_wing_r = wing_r.mat
	_stage.add_child(_wing_right)

	_circle = Layers.MagicCircle.new()
	_circle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_circle.accent = Color("ff4048")
	_circle.accent_light = Color("ffe6ad")
	_circle.aura = Color("ff9a52")
	_circle.ring_text = "COMMAND SPELL   ◆   ".repeat(4)
	_stage.add_child(_circle)

	var emb_big := _make_shader_rect(0, Color("ff243b"), Color("ffebb8"), 0.04)
	_emblem_big = emb_big.node
	_mat_emblem_big = emb_big.mat
	_stage.add_child(_emblem_big)

	var emb_echo := _make_shader_rect(0, Color("ff6c38"), Color("fff2cf"), 0.06)
	_emblem_echo = emb_echo.node
	_mat_emblem_echo = emb_echo.mat
	_stage.add_child(_emblem_echo)

	_card_frame = Vfx.CardFrame.new()
	_card_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card_frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stage.add_child(_card_frame)

	var hero := _make_shader_rect(2, Color("ff2d42"), Color("ffe5a8"), 0.02)
	_hero_card = hero.node
	_mat_hero = hero.mat
	_stage.add_child(_hero_card)

	_fg_fx = Vfx.ForegroundFx.new()
	_fg_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fg_fx.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stage.add_child(_fg_fx)
