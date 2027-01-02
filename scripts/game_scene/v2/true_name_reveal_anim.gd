extends RefCounted
## 真名解放全屏演出控制器（零协议改动，纯消费公开 view 中的 servant_release_active / servant_released 差分）。
## 图片使用从者总览卡（翻牌前半段使用从者卡背，后半段展开完整从者总览卡）。
## 音效节拍：
## - 0.14s 轻播 CRD-05 翻牌声（破封起手）；
## - 0.24s（扣除输出延迟）起播 CMB-07 真名解放雷鸣音，对齐其 0.28s 主峰恰好命中 0.52s 破印雷爆；
## - 0.52s 轻叠 CMB-06 低音刃鸣（-10.5dB, pitch=0.72）补足高频破封锐度。

const Bg = preload("res://scripts/game_scene/v2/true_name_reveal_bg.gd")
const Fx = preload("res://scripts/game_scene/v2/true_name_reveal_fx.gd")
const RevealShader := preload("res://assets/shaders/true_name_reveal.gdshader")
const SfxIdsRef = preload("res://scripts/audio/sfx_ids.gd")
const SERVANT_BACK_REL_PATH := "card_backs/servant_card_back.png"

const DURATION := 2.32
const FLIP_START := 0.14
const FLIP_END := 0.50
const BURST_AT := 0.52
const SFX_PEAK_OFFSET := 0.28
const SECONDARY_AT := 0.80
const TERTIARY_AT := 1.04

var _layer: CanvasLayer
var _stage: Control
var _backdrop: Bg.Backdrop
var _astrolabe: Bg.AstralAstrolabe
var _spirit_big: TextureRect
var _echo_top: TextureRect
var _echo_bot: TextureRect
var _back_fx: Fx.BackBurstFx
var _card_frame: Fx.CardFrame
var _hero_card: TextureRect
var _title_plate: Fx.TitlePlate

var _mat_big: ShaderMaterial
var _mat_echo_top: ShaderMaterial
var _mat_echo_bot: ShaderMaterial
var _mat_hero: ShaderMaterial

var _card_front: Texture2D
var _card_back: Texture2D
var _face_profile: Dictionary = {}
var _profile_cache: Dictionary = {}
var _title_sub: String = ""

var _armed := false
var _prev_observer := -999
var _prev_round := -1
var _prev_state: Dictionary = {}
var _queue: Array[Dictionary] = []
var _elapsed := 0.0
var _flip_sfx_fired := false
var _thunder_sfx_fired := false
var _blade_sfx_fired := false
var _play_seed := 7

func is_busy() -> bool:
	return is_instance_valid(_layer) and _layer.visible

func has_pending() -> bool:
	return not _queue.is_empty()

func face_profile() -> Dictionary:
	return _face_profile.duplicate()

func sync(board: Control, view: Dictionary, delta: float, hold_start: bool = false) -> void:
	var replay: bool = board.network_session != null and board.network_session.get("read_only_replay") == true
	var obs := int(view.get("observer", -1))
	var round_num := int(view.get("round", 0))
	var players: Array = view.get("players", [])
	# 首次同步、切换视角、回合回退、回放模式或终局时静默对齐基线，不补播历史真名解放。
	if not _armed or obs != _prev_observer or (round_num > 0 and _prev_round > 0 and round_num < _prev_round) or replay or view.get("game_over", false) or players.is_empty():
		_adopt_baseline(players, obs, round_num)
		_queue.clear()
		if is_busy():
			_stage.position = Vector2.ZERO
			_layer.hide()
		return

	_enqueue_new_releases(board, players)
	_adopt_baseline(players, obs, round_num)

	if not is_busy():
		if hold_start or _queue.is_empty():
			return
		_start_next(board, _queue.pop_front())
		return

	_elapsed += delta
	if _elapsed >= DURATION:
		_stage.position = Vector2.ZERO
		_layer.hide()
		if not hold_start and not _queue.is_empty():
			_start_next(board, _queue.pop_front())
		return

	if not _flip_sfx_fired and _elapsed >= FLIP_START:
		_flip_sfx_fired = true
		_emit_sfx(board, SfxIdsRef.CARD_FLIP, {"volume_db": -3.5, "pitch_scale": 0.88, "ignore_cooldown": true})

	var output_lat := clampf(AudioServer.get_output_latency() + AudioServer.get_time_to_next_mix(), 0.0, 0.18)
	var thunder_at := maxf(0.0, BURST_AT - SFX_PEAK_OFFSET - output_lat)
	if not _thunder_sfx_fired and _elapsed >= thunder_at:
		_thunder_sfx_fired = true
		_emit_sfx(board, SfxIdsRef.TRUE_NAME_REVEAL, {"duck_bgm": true, "ignore_cooldown": true})

	if not _blade_sfx_fired and _elapsed >= BURST_AT:
		_blade_sfx_fired = true
		_emit_sfx(board, SfxIdsRef.EFFECT_COUNTER, {"volume_db": -10.5, "pitch_scale": 0.72, "ignore_cooldown": true})

	_apply_frame(board)


func _adopt_baseline(players: Array, obs: int, round_num: int) -> void:
	_armed = not players.is_empty()
	_prev_observer = obs
	_prev_round = round_num
	_prev_state.clear()
	for p in players:
		if not p is Dictionary or not p.has("id"):
			continue
		var pid := int(p.get("id", -1))
		var sv: Dictionary = p.get("servant", {})
		_prev_state[pid] = {
			"active": bool(p.get("servant_release_active", false)),
			"released": bool(p.get("servant_released", false)),
			"servant_id": int(sv.get("id", 0)),
		}


func _enqueue_new_releases(board: Control, players: Array) -> void:
	for p in players:
		if not p is Dictionary or not p.has("id"):
			continue
		var pid := int(p.get("id", -1))
		if not _prev_state.has(pid):
			continue
		var prev: Dictionary = _prev_state[pid]
		var sv: Dictionary = p.get("servant", {})
		var curr_active := bool(p.get("servant_release_active", false))
		var curr_released := bool(p.get("servant_released", false))
		var curr_sid := int(sv.get("id", 0))
		var same_servant := (curr_sid == int(prev.get("servant_id", 0)))
		var newly_active := curr_active and (not bool(prev.get("active", false)) or not same_servant)
		var newly_released := curr_released and (not bool(prev.get("released", false)) or not same_servant)
		if not newly_active and not newly_released:
			continue
		var img_path := str(sv.get("image", ""))
		var back_path := str(sv.get("back_image", ""))
		var sv_name := str(sv.get("name", "")).strip_edges().left(20)
		var sv_class := str(p.get("servant_class", "")).strip_edges().left(16)
		var actor_name: String = str(board._player_name(pid)).strip_edges().left(16)
		if actor_name.is_empty():
			actor_name = "玩家 %d" % pid
		var subtitle := actor_name
		if not sv_class.is_empty() and not sv_name.is_empty():
			subtitle = "%s  ·  %s" % [sv_class, sv_name]
		elif not sv_name.is_empty():
			subtitle = sv_name
		_queue.append({
			"actor": pid,
			"image": img_path,
			"back_image": back_path,
			"subtitle": subtitle,
		})


func _start_next(board: Control, item: Dictionary) -> void:
	if not is_instance_valid(_layer):
		_build(board)
	_card_front = _load_card_texture(str(item.get("image", "")))
	_card_back = _load_card_texture(str(item.get("back_image", "")))
	if _card_back == null:
		_card_back = _load_default_servant_back()
	if _card_front == null:
		_card_front = _card_back
	_face_profile = _get_profile(_card_front)
	var astral: Color = _face_profile.astral_tint
	var spirit: Color = _face_profile.spirit_tint
	var bg_mode: int = int(_face_profile.get("bg_mode", 0))
	var crop: Vector4 = _face_profile.get("portrait_crop", Vector4(0.0, 0.0, 1.0, 1.0))

	for mat: ShaderMaterial in [_mat_big, _mat_echo_top, _mat_echo_bot, _mat_hero]:
		mat.set_shader_parameter("astral_tint", astral)
		mat.set_shader_parameter("spirit_tint", spirit)
		mat.set_shader_parameter("bg_mode", bg_mode)
		mat.set_shader_parameter("portrait_crop", crop)
	for rect: TextureRect in [_spirit_big, _echo_top, _echo_bot]:
		rect.texture = _card_front
		rect.visible = _card_front != null
	_hero_card.texture = _card_back if _card_back != null else _card_front
	_hero_card.visible = _hero_card.texture != null

	_backdrop.astral_tint = astral
	_backdrop.spirit_tint = spirit
	_astrolabe.astral_tint = astral
	_astrolabe.spirit_tint = spirit
	_back_fx.astral_tint = astral
	_back_fx.spirit_tint = spirit
	_card_frame.astral_tint = astral
	_card_frame.spirit_tint = spirit
	_title_plate.astral_tint = astral
	_title_plate.spirit_tint = spirit

	_title_sub = str(item.get("subtitle", ""))
	_title_plate.title_sub = _title_sub
	_play_seed += 29 + int(item.get("actor", 0)) * 43
	_backdrop.reset_stars(_play_seed + 7)
	_back_fx.reset_fx(_play_seed)

	_elapsed = 0.0
	_flip_sfx_fired = false
	_thunder_sfx_fired = false
	_blade_sfx_fired = false
	_layer.show()
	_apply_frame(board)


func _apply_frame(board: Control) -> void:
	var t := _elapsed / DURATION
	var alpha := smoothstep(0.0, 0.07, t) * (1.0 - smoothstep(0.80, 1.0, t))
	var burst_t := clampf((_elapsed - BURST_AT) / 0.78, 0.0, 1.0) if _elapsed >= BURST_AT else 0.0
	var secondary_t := clampf((_elapsed - SECONDARY_AT) / 0.68, 0.0, 1.0) if _elapsed >= SECONDARY_AT else 0.0
	var tertiary_t := clampf((_elapsed - TERTIARY_AT) / 0.58, 0.0, 1.0) if _elapsed >= TERTIARY_AT else 0.0
	var b_peak := exp(-maxf(_elapsed - BURST_AT, 0.0) * 5.8) if _elapsed >= BURST_AT else 0.0
	var s_peak := exp(-maxf(_elapsed - SECONDARY_AT, 0.0) * 7.2) * 0.52 if _elapsed >= SECONDARY_AT else 0.0
	var t_peak := exp(-maxf(_elapsed - TERTIARY_AT, 0.0) * 8.0) * 0.28 if _elapsed >= TERTIARY_AT else 0.0
	var energy := clampf(b_peak + s_peak + t_peak, 0.0, 1.35)

	var bounds := board.get_viewport_rect().size
	var min_side := minf(bounds.x, bounds.y)
	var radius := min_side * 0.345
	var center := bounds * Vector2(0.5, 0.39)

	# 爆发瞬间竖向偏斜雷震抖动
	var shake := Vector2.ZERO
	if _elapsed >= BURST_AT and _elapsed < BURST_AT + 0.32:
		var s_env := pow(1.0 - (_elapsed - BURST_AT) / 0.32, 2.0) * min_side * 0.014
		shake = Vector2(sin(_elapsed * 128.0) * 0.58, cos(_elapsed * 165.0 + 0.5)) * s_env
	_stage.position = shake

	# 1. 星夜暗幕 + 垂直天穹圣光柱 + 电影黑边
	_backdrop.progress = t
	_backdrop.elapsed = _elapsed
	_backdrop.burst_at = BURST_AT
	_backdrop.burst_energy = energy
	_backdrop.center = center
	_backdrop.radius = radius
	_backdrop.alpha_env = alpha
	_backdrop.queue_redraw()

	# 2. 三层倾斜浑天仪星轨
	var astro_spread := 0.54 + 0.42 * ease(minf(_elapsed / BURST_AT, 1.0), 0.30) + 0.16 * ease(burst_t, 0.35) + 0.05 * t
	_astrolabe.size = Vector2.ONE * radius * 2.25 * astro_spread
	_astrolabe.position = center - _astrolabe.size * 0.5
	_astrolabe.age = 0.6 + _elapsed * 1.15
	_astrolabe.energy = energy
	_astrolabe.alpha_env = alpha * (0.72 + b_peak * 0.32)
	_astrolabe.queue_redraw()

	var tex_size := _card_front.get_size() if _card_front != null else Vector2(750.0, 1050.0)
	if tex_size.x <= 1.0 or tex_size.y <= 1.0:
		tex_size = Vector2(750.0, 1050.0)
	var crop: Vector4 = _face_profile.get("portrait_crop", Vector4(0.0, 0.0, 1.0, 1.0))
	var crop_w := maxf(0.1, crop.z - crop.x)
	var crop_h := maxf(0.1, crop.w - crop.y)
	var portrait_size := Vector2(tex_size.x * crop_w, tex_size.y * crop_h)

	# 3. 背后巨型英灵立绘虚影（只取纯净立绘区，居中于电影黑边内，爆发后庄严显现并缓慢升腾淡出）
	var big_scale := 1.48
	var big_alpha := 0.0
	var big_chroma := 0.008
	if _elapsed >= FLIP_END - 0.12:
		var bu := clampf((_elapsed - (FLIP_END - 0.12)) / 1.45, 0.0, 1.0)
		big_scale = lerpf(1.42, 1.92, ease(bu, 0.36))
		big_alpha = smoothstep(0.0, 0.16, bu) * (1.0 - smoothstep(0.38, 1.0, bu)) * 0.62
		big_chroma = lerpf(0.012, 0.003, bu)
	_place_scaled_rect(_spirit_big, center + Vector2(0.0, radius * 0.08), portrait_size, radius * 1.48 * big_scale)
	_mat_big.set_shader_parameter("alpha_mult", big_alpha * alpha)
	_mat_big.set_shader_parameter("energy", energy)
	_mat_big.set_shader_parameter("chroma_shift", big_chroma)

	# 4. 垂直错位双层灵基残影（爆发时沿上下竖轴分开，与令咒左右翼展开完全不同）
	var echo_u := ease(burst_t, 0.32) if _elapsed >= BURST_AT else 0.0
	var echo_a := (sin(clampf(burst_t, 0.0, 1.0) * PI) * 0.44 + s_peak * 0.25) * alpha
	var echo_off := radius * (0.04 + echo_u * 0.48)
	var echo_h := radius * (1.30 + echo_u * 0.20)
	for entry in [[_echo_top, _mat_echo_top, -1.0], [_echo_bot, _mat_echo_bot, 1.0]]:
		var er: TextureRect = entry[0]
		var em: ShaderMaterial = entry[1]
		var dir: float = entry[2]
		_place_scaled_rect(er, center + Vector2(dir * radius * 0.12 * echo_u, dir * echo_off), portrait_size, echo_h)
		em.set_shader_parameter("alpha_mult", echo_a)
		em.set_shader_parameter("energy", energy)

	# 5. 中央主卡：从者卡背 → Y 轴 3D 翻牌破封展开完整从者总览卡
	var drop_in := ease(clampf(_elapsed / 0.20, 0.0, 1.0), 0.26)
	var flip_u := clampf((_elapsed - FLIP_START) / maxf(FLIP_END - FLIP_START, 0.01), 0.0, 1.0)
	var flip_angle := ease(flip_u, 0.48) * PI
	var show_front := flip_angle >= PI * 0.5
	var flip_sx := maxf(0.012, absf(cos(flip_angle)))
	var punch := 1.0 + b_peak * 0.11 + s_peak * 0.04
	var hero_h := radius * 1.48 * lerpf(0.84, 1.0, drop_in) * punch * (1.0 + (t - 0.5) * 0.025)
	var base_size := tex_size * (hero_h / maxf(tex_size.x, tex_size.y))
	var shown_size := Vector2(base_size.x * flip_sx, base_size.y)
	var lift_y := -(1.0 - drop_in) * 34.0 - sin(clampf((_elapsed - BURST_AT) / 1.1, 0.0, 1.0) * PI) * 6.0
	var hero_center := center + Vector2(0.0, -radius * 0.02 + lift_y)
	var hero_rect := Rect2(hero_center - shown_size * 0.5, shown_size)

	_hero_card.texture = (_card_front if show_front else _card_back)
	if _hero_card.texture == null:
		_hero_card.texture = _card_front
	_hero_card.size = shown_size
	_hero_card.position = hero_rect.position
	_hero_card.pivot_offset = shown_size * 0.5

	var sheen_u := clampf((_elapsed - BURST_AT) / 0.96, 0.0, 1.0)
	var seal_crack := clampf(_elapsed / (FLIP_START + 0.18), 0.0, 1.2)
	_mat_hero.set_shader_parameter("is_back", 0 if show_front else 1)
	_mat_hero.set_shader_parameter("seal_crack", seal_crack)
	_mat_hero.set_shader_parameter("alpha_mult", alpha * smoothstep(0.0, 0.10, _elapsed))
	_mat_hero.set_shader_parameter("energy", energy)
	_mat_hero.set_shader_parameter("sheen_pos", lerpf(-0.9, 2.0, sheen_u) if _elapsed >= BURST_AT else -1.5)

	_card_frame.card_rect = hero_rect
	_card_frame.alpha_env = alpha * smoothstep(0.02, 0.14, _elapsed)
	_card_frame.energy = energy
	_card_frame.flip_sx = flip_sx
	_card_frame.queue_redraw()

	# 6. 后景圣阳放射光冕、日轮涟漪与外围星屑棱镜（全在主卡身后，卡面 100% 清晰无遮挡）
	_back_fx.progress = t
	_back_fx.elapsed = _elapsed
	_back_fx.burst_at = BURST_AT
	_back_fx.burst_t = burst_t
	_back_fx.secondary_t = secondary_t
	_back_fx.tertiary_t = tertiary_t
	_back_fx.center = center
	_back_fx.radius = radius
	_back_fx.alpha_env = alpha
	_back_fx.queue_redraw()

	# 7. 底部独立真名匾额（位于卡面下沿外侧）
	_title_plate.progress = t
	_title_plate.center = center
	_title_plate.radius = radius
	_title_plate.alpha_env = alpha
	_title_plate.queue_redraw()


func _load_card_texture(path: String) -> Texture2D:
	if path.is_empty() or not LoadHelper.texture_exists(path):
		return null
	return LoadHelper.load_texture(path)

func _load_default_servant_back() -> Texture2D:
	var ext := LoadHelper.get_data_dir().path_join(SERVANT_BACK_REL_PATH)
	var tex := _load_card_texture(ext)
	if tex != null:
		return tex
	return _load_card_texture("res://data/" + SERVANT_BACK_REL_PATH)

func _get_profile(tex: Texture2D) -> Dictionary:
	var key := tex.get_rid().get_id() if tex != null else 0
	if key != 0 and _profile_cache.has(key):
		return _profile_cache[key]
	var prof := Bg.inspect_servant_card(tex)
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

func _make_shader_rect(mode: int, soft_edge: float) -> Dictionary:
	var rect := TextureRect.new()
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_SCALE
	var mat := ShaderMaterial.new()
	mat.shader = RevealShader
	mat.set_shader_parameter("mode", mode)
	mat.set_shader_parameter("soft_edge", soft_edge)
	mat.set_shader_parameter("alpha_mult", 0.0)
	rect.material = mat
	return {"node": rect, "mat": mat}

func _build(board: Control) -> void:
	_layer = CanvasLayer.new()
	_layer.name = "TrueNameRelease"
	_layer.layer = 102
	board.add_child(_layer)

	_stage = Control.new()
	_stage.name = "Stage"
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_layer.add_child(_stage)

	_backdrop = Bg.Backdrop.new()
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stage.add_child(_backdrop)

	_astrolabe = Bg.AstralAstrolabe.new()
	_astrolabe.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage.add_child(_astrolabe)

	var big := _make_shader_rect(0, 0.14)
	_spirit_big = big.node
	_mat_big = big.mat
	_stage.add_child(_spirit_big)

	var et := _make_shader_rect(1, 0.10)
	_echo_top = et.node
	_mat_echo_top = et.mat
	_stage.add_child(_echo_top)

	var eb := _make_shader_rect(1, 0.10)
	_echo_bot = eb.node
	_mat_echo_bot = eb.mat
	_stage.add_child(_echo_bot)

	_back_fx = Fx.BackBurstFx.new()
	_back_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_back_fx.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stage.add_child(_back_fx)

	_card_frame = Fx.CardFrame.new()
	_card_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card_frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stage.add_child(_card_frame)

	var hero := _make_shader_rect(2, 0.02)
	_hero_card = hero.node
	_mat_hero = hero.mat
	_stage.add_child(_hero_card)

	_title_plate = Fx.TitlePlate.new()
	_title_plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_plate.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stage.add_child(_title_plate)
