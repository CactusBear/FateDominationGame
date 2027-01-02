extends Node

## 全局 BGM 管理器（Autoload）：
## - 按 assets/audio/bgm/bgm_manifest.json 配置驱动，各自单曲循环；
## - 使用双 AudioStreamPlayer（A/B 轨）实现等功率交叉淡入淡出：
##   1) 单曲循环结尾前平滑淡出、同步从头淡入（避免硬循环生硬拼接）；
##   2) 场景或战局状态切换时平滑交叉淡入淡出；
## - 自动观察当前场景与对局只读状态，零侵入业务脚本；专用服与后台 worker 自动静默。

signal slot_changed(slot: String, track_path: String)
signal loop_crossfade_started(slot: String, track_path: String)

const MANIFEST_PATH := "res://assets/audio/bgm/bgm_manifest.json"
const Resolver := preload("res://scripts/audio/bgm_scene_resolver.gd")
const ServerBootstrap := preload("res://server/scripts/server_bootstrap.gd")

const SILENCE_DB := -80.0
const MIN_GAIN := 0.0001
const OBSERVE_INTERVAL := 0.15

var _enabled := true
var _manifest: Dictionary = {}
var _slots: Dictionary = {}
var _default_volume_db := -6.0
var _loop_fade_seconds := 2.5
var _switch_fade_seconds := 1.2
var _master_volume := 1.0
var _muted := false
var _audio_bus := &"Master"

var _rng := RandomNumberGenerator.new()
var _stream_cache: Dictionary = {}
var _locked_tracks: Dictionary = {}
var _channels: Array[Dictionary] = []
var _active_index := 0

var _current_slot := ""
var _current_track := ""
var _manual_override := ""
var _last_scene_id := 0
var _last_match_key := 0
var _last_music_round := 0
var _observe_accum := 0.0
var _use_dummy_clock := false
var _duck_gain := 1.0
var _duck_target := 1.0
var _duck_hold_remaining := 0.0
var _duck_attack_sec := 0.12
var _duck_release_sec := 0.65


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if _should_disable_audio():
		_enabled = false
		set_process(false)
		return
	_rng.randomize()
	_use_dummy_clock = AudioServer.get_driver_name() == "Dummy"
	_audio_bus = &"BGM" if AudioServer.get_bus_index(&"BGM") >= 0 else &"Master"
	_load_manifest()
	_setup_channels()
	get_tree().scene_changed.connect(_on_scene_changed)
	_refresh_scene_bgm(true)


func _on_scene_changed() -> void:
	var scene := get_tree().current_scene
	_last_scene_id = scene.get_instance_id() if scene != null else 0
	_observe_accum = 0.0
	_refresh_scene_bgm(false)


## 视频露出菜单时，开场场景仍是 current_scene。直到交接完成才恢复自动选曲。
func begin_menu_reveal(next_scene: String) -> void:
	if not _manual_override.is_empty() or next_scene.get_file() != Resolver.SCENE_MAIN_MENU:
		return
	var opening := get_tree().current_scene
	if opening != null and play_slot("main_menu"):
		_last_scene_id = opening.get_instance_id()
		opening.set_meta("menu_bgm_started", true)


func _exit_tree() -> void:
	_release_audio_resources()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_release_audio_resources()


func _release_audio_resources() -> void:
	for ch in _channels:
		var player: AudioStreamPlayer = ch.get("player")
		if is_instance_valid(player):
			player.stop()
			player.stream = null
	_channels.clear()
	_stream_cache.clear()
	_locked_tracks.clear()


func _process(delta: float) -> void:
	if not _enabled:
		return
	var dt := maxf(delta, 0.0)
	_step_channels(dt)
	_check_loop_crossfade()
	if _manual_override.is_empty():
		var scene := get_tree().current_scene if get_tree() != null else null
		var scene_id := scene.get_instance_id() if scene != null else 0
		_observe_accum += dt
		if scene_id != _last_scene_id or _observe_accum >= OBSERVE_INTERVAL:
			_observe_accum = 0.0
			_last_scene_id = scene_id
			_refresh_scene_bgm(false)


## 设置 BGM 线性音量（0.0 ~ 1.0），供未来设置界面直接调用。
func set_bgm_volume(linear: float) -> void:
	_master_volume = clampf(linear, 0.0, 1.0)
	_apply_all_channel_volumes()


func get_bgm_volume() -> float:
	return _master_volume


func set_muted(muted: bool) -> void:
	_muted = muted
	_apply_all_channel_volumes()


func is_muted() -> bool:
	return _muted


func get_current_slot() -> String:
	return _current_slot


func get_current_track() -> String:
	return _current_track


func is_bgm_enabled() -> bool:
	return _enabled


## 强制覆盖为某个逻辑槽位；传空字符串解除覆盖并恢复自动场景跟随。
func set_manual_override(slot: String, force_reselect: bool = false) -> void:
	_manual_override = slot
	if slot.is_empty():
		_refresh_scene_bgm(true)
	else:
		play_slot(slot, force_reselect)


## 播放指定逻辑槽位；多曲目槽位默认在锁定期内保持同一首单曲循环。
func play_slot(slot: String, force_reselect: bool = false, restart: bool = false) -> bool:
	if not _enabled or slot.is_empty() or not _slots.has(slot):
		return false
	var track_path := _pick_track_for_slot(slot, force_reselect)
	if track_path.is_empty():
		return false
	if not restart and slot == _current_slot and track_path == _current_track and _is_active_playing():
		return true
	_current_slot = slot
	_current_track = track_path
	var started := _crossfade_to_track(track_path, _switch_fade_seconds, false)
	if started:
		slot_changed.emit(_current_slot, _current_track)
	return started


## 直接按资源路径播放（主要用于测试或特殊剧情单曲循环）。
func play_track(track_path: String, fade_seconds: float = -1.0) -> bool:
	if not _enabled or track_path.is_empty():
		return false
	var fade := _switch_fade_seconds if fade_seconds < 0.0 else maxf(fade_seconds, 0.0)
	_current_track = track_path
	return _crossfade_to_track(track_path, fade, false)


## 平滑淡出停止当前 BGM。
func stop_bgm(fade_seconds: float = 0.8) -> void:
	var had_slot := not _current_slot.is_empty() or not _current_track.is_empty()
	_current_slot = ""
	_current_track = ""
	for ch in _channels:
		if ch.playing and not (bool(ch.stop_on_zero) and float(ch.target_gain) <= MIN_GAIN):
			_begin_fade(ch, 0.0, maxf(fade_seconds, 0.0), true)
	if had_slot:
		slot_changed.emit("", "")


## 瞬态压低 BGM 音量（供重大 SFX Stinger 联动）：多次叠加取更深压低与更长保持时间。
func request_duck(reduction_db: float, hold_seconds: float, attack_seconds: float = 0.12, release_seconds: float = 0.65) -> void:
	if not _enabled or reduction_db >= -0.05 or hold_seconds <= 0.0:
		return
	var target := clampf(db_to_linear(reduction_db), MIN_GAIN, 1.0)
	_duck_target = minf(_duck_target, target)
	_duck_hold_remaining = maxf(_duck_hold_remaining, hold_seconds)
	_duck_attack_sec = maxf(attack_seconds, 0.01)
	_duck_release_sec = maxf(release_seconds, 0.05)


## 立即解除 BGM Ducking 并按 release_seconds 平滑恢复。
func clear_duck(release_seconds: float = 0.35) -> void:
	_duck_hold_remaining = 0.0
	_duck_target = 1.0
	_duck_release_sec = maxf(release_seconds, 0.01)


func get_duck_gain() -> float:
	return _duck_gain


## 手动推进一帧（用于 headless 单元测试精确验证淡入淡出曲线，不依赖实时等待）。
func debug_advance(delta: float) -> void:
	if not _enabled:
		return
	_step_channels(maxf(delta, 0.0))
	_check_loop_crossfade()


func debug_channel_state() -> Array:
	var out: Array = []
	for i in _channels.size():
		var ch: Dictionary = _channels[i]
		out.append({
			"index": i,
			"active": i == _active_index,
			"playing": bool(ch.playing),
			"track": str(ch.track_path),
			"gain": float(ch.gain),
			"target_gain": float(ch.target_gain),
			"pos": _channel_position(ch),
			"length": float(ch.track_length),
			"loop_handoff_started": bool(ch.loop_handoff_started),
		})
	return out


func _should_disable_audio() -> bool:
	if OS.has_feature("fate_server"):
		return true
	if ServerBootstrap.is_background_process(OS.get_cmdline_user_args()):
		return true
	return false


func _load_manifest() -> void:
	_manifest = {}
	_slots = {}
	if not FileAccess.file_exists(MANIFEST_PATH):
		push_warning("[BgmManager] 缺少 BGM 配置文件: " + MANIFEST_PATH)
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST_PATH))
	if not parsed is Dictionary:
		push_warning("[BgmManager] BGM 配置 JSON 格式无效: " + MANIFEST_PATH)
		return
	_manifest = parsed
	_default_volume_db = float(_manifest.get("default_volume_db", -6.0))
	_loop_fade_seconds = maxf(float(_manifest.get("loop_fade_seconds", 2.5)), 0.1)
	_switch_fade_seconds = maxf(float(_manifest.get("switch_fade_seconds", 1.2)), 0.05)
	var raw_slots = _manifest.get("slots", {})
	if raw_slots is Dictionary:
		for key in raw_slots:
			var entry = raw_slots[key]
			if entry is Dictionary and entry.get("tracks") is Array:
				_slots[str(key)] = entry


func _setup_channels() -> void:
	_channels.clear()
	for i in 2:
		var player := AudioStreamPlayer.new()
		player.name = "BgmChannel%d" % i
		player.bus = _audio_bus
		player.volume_db = SILENCE_DB
		player.process_mode = Node.PROCESS_MODE_ALWAYS
		add_child(player)
		player.finished.connect(_on_channel_finished.bind(i))
		_channels.append({
			"player": player,
			"gain": 0.0,
			"fade_start": 0.0,
			"target_gain": 0.0,
			"fade_duration": 0.0,
			"fade_elapsed": 0.0,
			"stop_on_zero": false,
			"playing": false,
			"track_path": "",
			"track_length": 0.0,
			"virtual_pos": 0.0,
			"loop_handoff_started": false,
		})
	_active_index = 0


func _refresh_scene_bgm(force: bool) -> void:
	if not _manual_override.is_empty():
		return
	var scene := get_tree().current_scene if get_tree() != null else null
	var resolved := Resolver.resolve(scene)
	if resolved.get("slot") == "opening" and scene.get_meta("menu_bgm_started", false):
		return
	var in_match := bool(resolved.get("in_match", false))
	var match_key := int(resolved.get("match_key", 0))
	if not in_match or match_key != _last_match_key:
		_last_music_round = 0
	if not in_match:
		if _last_match_key != 0:
			_last_match_key = 0
			_locked_tracks.erase("battle")
	elif match_key != 0 and match_key != _last_match_key:
		_last_match_key = match_key
		_locked_tracks.erase("battle")
	if bool(resolved.get("fade_out", false)):
		stop_bgm(_switch_fade_seconds)
		return
	var slot := str(resolved.get("slot", ""))
	if slot.is_empty():
		return
	# 战报结束后才消费新回合，沿用本局锁定曲目，不因同回合刷新而重播。
	var round_id := int(resolved.get("round", 0))
	var round_music := slot in ["battle", "climax"] and round_id > 0
	var restart := round_music and _last_music_round > 0 and round_id != _last_music_round
	if force or restart or slot != _current_slot or not _is_active_playing():
		if not play_slot(slot, false, restart): return
	if round_music:
		_last_music_round = round_id


func _pick_track_for_slot(slot: String, force_reselect: bool) -> String:
	var entry: Dictionary = _slots.get(slot, {})
	var raw_tracks: Array = entry.get("tracks", [])
	var candidates: Array[String] = []
	for item in raw_tracks:
		var path := str(item)
		if not path.is_empty() and ResourceLoader.exists(path):
			candidates.append(path)
	if candidates.is_empty():
		return ""
	if candidates.size() == 1:
		return candidates[0]
	if not force_reselect and _locked_tracks.has(slot) and candidates.has(str(_locked_tracks[slot])):
		return str(_locked_tracks[slot])
	var chosen := candidates[_rng.randi_range(0, candidates.size() - 1)]
	_locked_tracks[slot] = chosen
	return chosen


func _load_stream(track_path: String) -> AudioStream:
	if _stream_cache.has(track_path):
		return _stream_cache[track_path] as AudioStream
	if not ResourceLoader.exists(track_path):
		push_warning("[BgmManager] 音频资源不存在: " + track_path)
		return null
	var res := load(track_path)
	if not res is AudioStream:
		push_warning("[BgmManager] 资源不是 AudioStream: " + track_path)
		return null
	var stream := res as AudioStream
	# 确保关闭底层硬循环，由 A/B 双轨统一做首尾交叉淡入淡出单曲循环。
	if "loop" in stream and bool(stream.get("loop")):
		stream.set("loop", false)
	_stream_cache[track_path] = stream
	return stream


func _crossfade_to_track(track_path: String, fade_seconds: float, is_loop: bool) -> bool:
	if _channels.size() < 2:
		return false
	var stream := _load_stream(track_path)
	if stream == null:
		return false
	var old_index := _active_index
	var new_index := 1 - _active_index
	var old_ch: Dictionary = _channels[old_index]
	var new_ch: Dictionary = _channels[new_index]
	var fade := maxf(fade_seconds, 0.0)
	if old_ch.playing:
		_begin_fade(old_ch, 0.0, fade, true)
	var player: AudioStreamPlayer = new_ch.player
	player.stop()
	player.stream = stream
	new_ch.track_path = track_path
	new_ch.track_length = maxf(stream.get_length(), 0.0)
	new_ch.virtual_pos = 0.0
	new_ch.loop_handoff_started = false
	new_ch.playing = true
	new_ch.gain = 0.0 if fade > 0.0 else 1.0
	_apply_channel_volume(new_ch)
	# Dummy 使用 virtual_pos 推进，无需创建可能在首个混音周期前退出的播放实例。
	if not _use_dummy_clock:
		player.play(0.0)
	if fade > 0.0:
		_begin_fade(new_ch, 1.0, fade, false)
	else:
		new_ch.target_gain = 1.0
		new_ch.fade_duration = 0.0
		new_ch.fade_elapsed = 0.0
		new_ch.stop_on_zero = false
	_active_index = new_index
	if is_loop:
		loop_crossfade_started.emit(_current_slot, track_path)
	return true


func _begin_fade(ch: Dictionary, target_gain: float, duration: float, stop_on_zero: bool) -> void:
	ch.fade_start = float(ch.gain)
	ch.target_gain = clampf(target_gain, 0.0, 1.0)
	ch.fade_duration = maxf(duration, 0.0)
	ch.fade_elapsed = 0.0
	ch.stop_on_zero = stop_on_zero
	if ch.fade_duration <= 0.0:
		ch.gain = ch.target_gain
		_apply_channel_volume(ch)
		if stop_on_zero and ch.gain <= MIN_GAIN:
			_stop_channel(ch)


func _step_channels(delta: float) -> void:
	_step_duck(delta)
	for ch in _channels:
		if not ch.playing:
			continue
		ch.virtual_pos = float(ch.virtual_pos) + delta
		var dur := float(ch.fade_duration)
		if dur > 0.0:
			ch.fade_elapsed = minf(float(ch.fade_elapsed) + delta, dur)
			var t := clampf(float(ch.fade_elapsed) / dur, 0.0, 1.0)
			# 等功率正弦/余弦曲线：交叉淡入淡出期间感知音量平滑不塌陷。
			var start_g := float(ch.fade_start)
			var end_g := float(ch.target_gain)
			if end_g >= start_g:
				ch.gain = lerpf(start_g, end_g, sin(t * PI * 0.5))
			else:
				ch.gain = lerpf(end_g, start_g, cos(t * PI * 0.5))
			_apply_channel_volume(ch)
			if t >= 1.0:
				ch.fade_duration = 0.0
				ch.gain = end_g
				_apply_channel_volume(ch)
				if bool(ch.stop_on_zero) and end_g <= MIN_GAIN:
					_stop_channel(ch)


func _check_loop_crossfade() -> void:
	if _channels.is_empty() or _current_track.is_empty():
		return
	var active: Dictionary = _channels[_active_index]
	if not bool(active.playing) or bool(active.loop_handoff_started):
		return
	var length := float(active.track_length)
	if length <= 0.15:
		return
	var eff_fade := _effective_loop_fade(length)
	var pos := _channel_position(active)
	if pos <= 0.05:
		return
	var remaining := length - pos
	if remaining <= eff_fade:
		active.loop_handoff_started = true
		_crossfade_to_track(str(active.track_path), eff_fade, true)


func _effective_loop_fade(track_length: float) -> float:
	if track_length <= 0.15:
		return 0.05
	return clampf(_loop_fade_seconds, 0.05, track_length * 0.35)


func _channel_position(ch: Dictionary) -> float:
	var player: AudioStreamPlayer = ch.player
	if not bool(ch.playing):
		return 0.0
	if _use_dummy_clock or not player.playing:
		return minf(float(ch.virtual_pos), float(ch.track_length))
	var pos := player.get_playback_position() + AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency()
	if pos <= 0.0 and float(ch.virtual_pos) > 0.2:
		return minf(float(ch.virtual_pos), float(ch.track_length))
	return clampf(pos, 0.0, float(ch.track_length))


func _on_channel_finished(channel_index: int) -> void:
	if channel_index < 0 or channel_index >= _channels.size():
		return
	var ch: Dictionary = _channels[channel_index]
	if channel_index != _active_index:
		_stop_channel(ch)
		return
	# 兜底：若活跃轨因卡顿或极端短音轨直接播完而未触发提前交叉，立即淡入重播同一单曲。
	var track_path := str(ch.track_path)
	var length := float(ch.track_length)
	_stop_channel(ch)
	if not _enabled or track_path.is_empty() or _current_track != track_path:
		return
	var fallback_fade := minf(0.8, _effective_loop_fade(length))
	_crossfade_to_track(track_path, fallback_fade, true)


func _stop_channel(ch: Dictionary) -> void:
	var player: AudioStreamPlayer = ch.player
	if is_instance_valid(player):
		player.stop()
		player.volume_db = SILENCE_DB
	ch.playing = false
	ch.gain = 0.0
	ch.target_gain = 0.0
	ch.fade_duration = 0.0
	ch.fade_elapsed = 0.0
	ch.stop_on_zero = false
	ch.virtual_pos = 0.0
	ch.loop_handoff_started = false


func _is_active_playing() -> bool:
	if _channels.is_empty():
		return false
	var channel := _channels[_active_index]
	var player: AudioStreamPlayer = channel.player
	# 非自然停止不会发出 finished。下次场景检查时让失去播放实例的曲目恢复。
	return bool(channel.playing) and (_use_dummy_clock or player.playing or player.stream_paused)


func playback_snapshot() -> Dictionary:
	var result := {"slot":_current_slot, "driver":AudioServer.get_driver_name(),
		"muted":_muted, "volume":_master_volume, "duck":_duck_gain, "channels":debug_channel_state()}
	for channel in result.channels:
		var player: AudioStreamPlayer = _channels[channel.index].player
		channel.track = str(channel.track).get_file()
		channel.player_playing = player.playing
		channel.paused = player.stream_paused
	for bus in [&"Master", _audio_bus]:
		var index := AudioServer.get_bus_index(bus)
		if index >= 0:
			result[str(bus)] = {"muted":AudioServer.is_bus_mute(index), "db":AudioServer.get_bus_volume_db(index)}
	return result


func _apply_all_channel_volumes() -> void:
	for ch in _channels:
		_apply_channel_volume(ch)


func _step_duck(delta: float) -> void:
	if _duck_hold_remaining > 0.0:
		_duck_hold_remaining = maxf(_duck_hold_remaining - delta, 0.0)
		if _duck_hold_remaining <= 0.0:
			_duck_target = 1.0
	if is_equal_approx(_duck_gain, _duck_target):
		return
	var rate := 1.0 / (_duck_attack_sec if _duck_target < _duck_gain else _duck_release_sec)
	_duck_gain = move_toward(_duck_gain, _duck_target, delta * rate)
	_apply_all_channel_volumes()


func _apply_channel_volume(ch: Dictionary) -> void:
	var player: AudioStreamPlayer = ch.player
	if not is_instance_valid(player):
		return
	if _muted or _master_volume <= MIN_GAIN:
		player.volume_db = SILENCE_DB
		return
	var effective_gain := float(ch.gain) * _master_volume * _duck_gain
	if effective_gain <= MIN_GAIN:
		player.volume_db = SILENCE_DB
		return
	player.volume_db = _default_volume_db + linear_to_db(effective_gain)
