extends Node

## 全局 SFX 音效管理器（Autoload）：
## - 完全由 assets/audio/sfx/sfx_manifest.json 数据驱动，零硬编码路径与策略魔数；
## - 内置 16 槽 AudioStreamPlayer 对象池、按 ID 冷却防抖、最大并发限制（polyphony）、
##   随机音高微扰（pitch_jitter）、按总线路由与优雅降级、自动联动 BgmManager 做 Ducking；
## - 统一托管 AudioSettings（user://audio_settings.cfg）并在启动时应用到 AudioServer；
## - 专用服（fate_server）与后台 worker 自动静默，_exit_tree / PREDELETE 严格释放资源。

signal sfx_played(sfx_id: String, bus: StringName)
signal settings_changed(settings: Dictionary)

const MANIFEST_PATH := "res://assets/audio/sfx/sfx_manifest.json"
const ServerBootstrap := preload("res://server/scripts/server_bootstrap.gd")

const DEFAULT_POOL_SIZE := 16
const FALLBACK_BUS_ORDER: Array[StringName] = [&"SFX", &"Master"]

var _enabled := true
var _manifest: Dictionary = {}
var _defaults: Dictionary = {}
var _entries: Dictionary = {}
var _stream_cache: Dictionary = {}
var _pool: Array[Dictionary] = []
var _last_played_msec: Dictionary = {}
var _settings: AudioSettings = AudioSettings.new()
var _rng := RandomNumberGenerator.new()
var _use_virtual_clock := false
var _virtual_msec := 0
var _ui_binder: GlobalUiSfxBinder = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if _should_disable_audio():
		_enabled = false
		return
	_rng.randomize()
	_settings.load_from_disk()
	_settings.apply_to_audio_server()
	_load_manifest(MANIFEST_PATH)
	_setup_pool(DEFAULT_POOL_SIZE)
	preload_priority("P0")
	_ui_binder = GlobalUiSfxBinder.new()
	_ui_binder.name = "GlobalUiSfxBinder"
	add_child(_ui_binder)
	_ui_binder.bind_manager(self)


func _exit_tree() -> void:
	_release_audio_resources()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_release_audio_resources()


func _release_audio_resources() -> void:
	for slot in _pool:
		var player: AudioStreamPlayer = slot.get("player")
		if is_instance_valid(player):
			player.stop()
			player.stream = null
	_pool.clear()
	_stream_cache.clear()
	_last_played_msec.clear()


func is_sfx_enabled() -> bool:
	return _enabled


func has_sfx(sfx_id: String) -> bool:
	return _entries.has(sfx_id)


func get_sfx_ids() -> Array[String]:
	var ids: Array[String] = []
	for key in _entries.keys():
		ids.append(str(key))
	return ids


func get_entry(sfx_id: String) -> Dictionary:
	var entry = _entries.get(sfx_id, {})
	return (entry as Dictionary).duplicate(true) if entry is Dictionary else {}


## 预加载指定优先级（如 "P0"）的音频流，避免对局首次触发时同步读盘卡顿。
func preload_priority(priority: String) -> int:
	if not _enabled:
		return 0
	var loaded := 0
	for sfx_id in _entries:
		var entry: Dictionary = _entries[sfx_id]
		if priority.is_empty() or str(entry.get("priority", "")) == priority:
			if _load_stream(str(entry.get("path", ""))) != null:
				loaded += 1
	return loaded


## 按逻辑 ID 播放一条音效。overrides 可选键：
##   volume_db (float, 相对偏移), pitch_scale (float, 覆盖基准音高),
##   bus (StringName), ignore_cooldown (bool), duck_bgm (bool)
func play(sfx_id: String, overrides: Dictionary = {}) -> bool:
	if not _enabled or sfx_id.is_empty() or not _entries.has(sfx_id):
		return false
	if _settings.muted:
		return false
	var entry: Dictionary = _entries[sfx_id]
	var pb := _merged_playback(entry)
	var now_msec := _now_msec()
	var ignore_cd := bool(overrides.get("ignore_cooldown", false))
	var cooldown_ms := int(pb.get("cooldown_ms", 0))
	if not ignore_cd and cooldown_ms > 0 and _last_played_msec.has(sfx_id):
		if now_msec - int(_last_played_msec[sfx_id]) < cooldown_ms:
			return false
	var stream := _load_stream(str(entry.get("path", "")))
	if stream == null:
		return false
	var max_poly := maxi(int(pb.get("max_polyphony", 1)), 1)
	var slot := _acquire_slot(sfx_id, str(entry.get("priority", "P1")), max_poly)
	if slot.is_empty():
		return false
	var player: AudioStreamPlayer = slot.player
	var requested_bus := StringName(str(overrides.get("bus", entry.get("bus", "SFX"))))
	var resolved_bus := _resolve_bus(requested_bus)
	var base_offset_db := float(pb.get("volume_offset_db", 0.0))
	var extra_db := float(overrides.get("volume_db", 0.0))
	var pitch := float(overrides.get("pitch_scale", 1.0))
	var jitter := absf(float(pb.get("pitch_jitter", 0.0)))
	if not overrides.has("pitch_scale") and jitter > 0.0:
		pitch = clampf(1.0 + _rng.randf_range(-jitter, jitter), 0.5, 2.0)

	player.stop()
	player.stream = stream
	player.bus = resolved_bus
	player.volume_db = base_offset_db + extra_db
	player.pitch_scale = clampf(pitch, 0.25, 4.0)
	player.play(0.0)

	slot.busy = true
	slot.sfx_id = sfx_id
	slot.bus = resolved_bus
	slot.priority = str(entry.get("priority", "P1"))
	slot.started_msec = now_msec
	slot.expected_end_msec = now_msec + int(ceilf(maxf(float(entry.get("duration_sec", 0.5)), 0.05) * 1000.0))
	_last_played_msec[sfx_id] = now_msec

	if bool(overrides.get("duck_bgm", true)):
		var duck_db := float(pb.get("duck_bgm_db", 0.0))
		var duck_hold := float(pb.get("duck_hold_sec", 0.0))
		if duck_db < -0.05 and duck_hold > 0.0:
			_trigger_bgm_duck(duck_db, duck_hold)

	sfx_played.emit(sfx_id, resolved_bus)
	return true


func stop_id(sfx_id: String) -> void:
	for slot in _pool:
		if bool(slot.busy) and str(slot.sfx_id) == sfx_id:
			_clear_slot(slot)


func stop_bus(bus_name: StringName) -> void:
	for slot in _pool:
		if bool(slot.busy) and slot.bus == bus_name:
			_clear_slot(slot)


func stop_all() -> void:
	for slot in _pool:
		_clear_slot(slot)


## ===== 统一音频设置接口（同步应用 AudioServer + 持久化） =====

func get_audio_settings() -> AudioSettings:
	return _settings


func set_master_volume(linear: float, persist: bool = true) -> void:
	_settings.master_volume = clampf(linear, 0.0, 1.0)
	_apply_and_emit_settings(persist)


func set_bgm_volume(linear: float, persist: bool = true) -> void:
	_settings.bgm_volume = clampf(linear, 0.0, 1.0)
	_apply_and_emit_settings(persist)


func set_sfx_volume(linear: float, persist: bool = true) -> void:
	_settings.sfx_volume = clampf(linear, 0.0, 1.0)
	_apply_and_emit_settings(persist)


func set_muted(muted: bool, persist: bool = true) -> void:
	_settings.muted = muted
	_apply_and_emit_settings(persist)


func set_replay_sfx_enabled(enabled: bool, persist: bool = true) -> void:
	_settings.replay_sfx_enabled = enabled
	_apply_and_emit_settings(persist)


func is_replay_sfx_enabled() -> bool:
	return _settings.replay_sfx_enabled


func _apply_and_emit_settings(persist: bool) -> void:
	_settings.apply_to_audio_server()
	if persist:
		_settings.save_to_disk()
	settings_changed.emit(_settings.to_dictionary())


## ===== 调试与无头测试辅助接口 =====

func debug_use_virtual_clock(enabled: bool, start_msec: int = 1000) -> void:
	_use_virtual_clock = enabled
	_virtual_msec = start_msec


func debug_advance_msec(delta_msec: int) -> void:
	_virtual_msec += maxi(delta_msec, 0)
	_reclaim_expired_slots()


func debug_active_slot_count(sfx_id: String = "") -> int:
	_reclaim_expired_slots()
	var count := 0
	for slot in _pool:
		if not bool(slot.busy):
			continue
		if sfx_id.is_empty() or str(slot.sfx_id) == sfx_id:
			count += 1
	return count


func debug_pool_size() -> int:
	return _pool.size()


func debug_reload_settings(path: String) -> Error:
	_settings = AudioSettings.new(path)
	var err := _settings.load_from_disk()
	_settings.apply_to_audio_server()
	return err


## ===== 内部实现 =====

func _should_disable_audio() -> bool:
	if OS.has_feature("fate_server"):
		return true
	if ServerBootstrap.is_background_process(OS.get_cmdline_user_args()):
		return true
	return false


func _load_manifest(path: String) -> void:
	_manifest = {}
	_defaults = {}
	_entries = {}
	var parsed: Variant = null
	if FileAccess.file_exists(path):
		parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	elif ResourceLoader.exists(path):
		var json_res := ResourceLoader.load(path)
		if json_res is JSON:
			parsed = (json_res as JSON).data
	else:
		push_warning("[SfxManager] 缺少 SFX 配置文件: " + path)
		return
	if not parsed is Dictionary:
		push_warning("[SfxManager] SFX 配置 JSON 格式无效: " + path)
		return
	_manifest = parsed
	if _manifest.get("defaults") is Dictionary:
		_defaults = (_manifest.get("defaults") as Dictionary).duplicate(true)
	var raw_list = _manifest.get("sfx", [])
	if raw_list is Array:
		for item in raw_list:
			if item is Dictionary and not str(item.get("id", "")).is_empty():
				_entries[str(item.get("id"))] = item


func _setup_pool(size: int) -> void:
	_pool.clear()
	for i in maxi(size, 1):
		var player := AudioStreamPlayer.new()
		player.name = "SfxChannel%02d" % i
		player.bus = _resolve_bus(&"SFX")
		player.process_mode = Node.PROCESS_MODE_ALWAYS
		add_child(player)
		player.finished.connect(_on_slot_finished.bind(i))
		_pool.append({
			"index": i,
			"player": player,
			"busy": false,
			"sfx_id": "",
			"bus": player.bus,
			"priority": "P1",
			"started_msec": 0,
			"expected_end_msec": 0,
		})


func _merged_playback(entry: Dictionary) -> Dictionary:
	var out := _defaults.duplicate(true)
	var override = entry.get("playback")
	if override is Dictionary:
		for k in override:
			out[k] = override[k]
	return out


func _load_stream(res_path: String) -> AudioStream:
	if res_path.is_empty():
		return null
	if _stream_cache.has(res_path):
		return _stream_cache[res_path] as AudioStream
	if not ResourceLoader.exists(res_path):
		push_warning("[SfxManager] 音效资源不存在: " + res_path)
		return null
	var res := load(res_path)
	if not res is AudioStream:
		push_warning("[SfxManager] 资源不是 AudioStream: " + res_path)
		return null
	_stream_cache[res_path] = res
	return res as AudioStream


func _acquire_slot(sfx_id: String, priority: String, max_polyphony: int) -> Dictionary:
	_reclaim_expired_slots()
	# 1) 若同 ID 活跃通道已达并发上限，直接顶替该 ID 最早的一条，防止无限叠音。
	var same_id_slots: Array[Dictionary] = []
	for slot in _pool:
		if bool(slot.busy) and str(slot.sfx_id) == sfx_id:
			same_id_slots.append(slot)
	if same_id_slots.size() >= max_polyphony:
		return _oldest_slot(same_id_slots)
	# 2) 优先使用空闲槽。
	for slot in _pool:
		if not bool(slot.busy):
			return slot
	# 3) 池满时优先抢占非 P0 且最早开始的通道。
	var non_p0: Array[Dictionary] = []
	for slot in _pool:
		if str(slot.priority) != "P0":
			non_p0.append(slot)
	if not non_p0.is_empty():
		return _oldest_slot(non_p0)
	# 4) 全是 P0 时，允许 P0 抢占全局最早的一条；非 P0 则不打断高优关键音。
	if priority == "P0":
		return _oldest_slot(_pool)
	return {}


func _oldest_slot(slots: Array[Dictionary]) -> Dictionary:
	var best: Dictionary = slots[0]
	for slot in slots:
		if int(slot.started_msec) < int(best.started_msec):
			best = slot
	return best


func _reclaim_expired_slots() -> void:
	var now_msec := _now_msec()
	for slot in _pool:
		if not bool(slot.busy):
			continue
		var player: AudioStreamPlayer = slot.player
		if not is_instance_valid(player):
			slot.busy = false
			continue
		# 虚拟时钟模式（测试）按预期时长回收；真实模式以播放器停止或超时双保险回收。
		if _use_virtual_clock:
			if now_msec >= int(slot.expected_end_msec):
				_clear_slot(slot)
		elif not player.playing or now_msec >= int(slot.expected_end_msec) + 500:
			_clear_slot(slot)


func _on_slot_finished(index: int) -> void:
	if index < 0 or index >= _pool.size():
		return
	_clear_slot(_pool[index])


func _clear_slot(slot: Dictionary) -> void:
	var player: AudioStreamPlayer = slot.get("player")
	if is_instance_valid(player):
		player.stop()
	slot.busy = false
	slot.sfx_id = ""
	slot.started_msec = 0
	slot.expected_end_msec = 0


func _resolve_bus(requested: StringName) -> StringName:
	if AudioServer.get_bus_index(requested) >= 0:
		return requested
	for fallback in FALLBACK_BUS_ORDER:
		if AudioServer.get_bus_index(fallback) >= 0:
			return fallback
	return &"Master"


## 为单个按钮显式指定逻辑音效 ID（传 "none" 可关闭自动接声）。
func mark_button_sfx(button: BaseButton, sfx_id: String) -> void:
	if button != null and is_instance_valid(button):
		button.set_meta(GlobalUiSfxBinder.META_SFX_ID, sfx_id)


## 关闭单个按钮的全局自动点击音效（例如手牌卡槽或已有专属演出音的按钮）。
func disable_button_sfx(button: BaseButton) -> void:
	if button != null and is_instance_valid(button):
		button.set_meta(GlobalUiSfxBinder.META_SFX_DISABLED, true)


## 打开共享音量设置弹窗（主菜单 SETTINGS 与战板暂停菜单共用）。
func open_settings_dialog(host: Node = null) -> AudioSettingsDialog:
	var anchor := host if host != null and is_instance_valid(host) else self
	return AudioSettingsDialog.open(anchor)


func _trigger_bgm_duck(reduction_db: float, hold_sec: float) -> void:
	var bgm := get_node_or_null("/root/BgmManager")
	if bgm != null and bgm.has_method("request_duck"):
		bgm.call("request_duck", reduction_db, hold_sec)


func _now_msec() -> int:
	return _virtual_msec if _use_virtual_clock else Time.get_ticks_msec()
