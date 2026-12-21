class_name AudioSettings
extends RefCounted

## 音频音量与偏好持久化（user://audio_settings.cfg）：
## - 统一管理 Master / BGM / SFX 线性音量、全局静音与回放音效开关；
## - 直接作用于 Godot AudioServer 总线，BgmManager / SfxManager 共用同一份配置；
## - 支持自定义 config_path，便于无头测试隔离，不污染玩家本地配置。

const DEFAULT_CONFIG_PATH := "user://audio_settings.cfg"
const SECTION_AUDIO := "audio"
const DEFAULT_MASTER := 1.0
const DEFAULT_BGM := 1.0
const DEFAULT_SFX := 1.0
const SILENCE_DB := -80.0
const MIN_LINEAR := 0.0001

var config_path: String = DEFAULT_CONFIG_PATH
var master_volume: float = DEFAULT_MASTER
var bgm_volume: float = DEFAULT_BGM
var sfx_volume: float = DEFAULT_SFX
var muted: bool = false
var replay_sfx_enabled: bool = true


func _init(path: String = DEFAULT_CONFIG_PATH) -> void:
	if not path.is_empty():
		config_path = path


func load_from_disk() -> Error:
	var cfg := ConfigFile.new()
	var err := cfg.load(config_path)
	if err != OK:
		return err
	master_volume = clampf(float(cfg.get_value(SECTION_AUDIO, "master_volume", 1.0)), 0.0, 1.0)
	bgm_volume = clampf(float(cfg.get_value(SECTION_AUDIO, "bgm_volume", 1.0)), 0.0, 1.0)
	sfx_volume = clampf(float(cfg.get_value(SECTION_AUDIO, "sfx_volume", 1.0)), 0.0, 1.0)
	muted = bool(cfg.get_value(SECTION_AUDIO, "muted", false))
	replay_sfx_enabled = bool(cfg.get_value(SECTION_AUDIO, "replay_sfx_enabled", true))
	return OK


func save_to_disk() -> Error:
	var cfg := ConfigFile.new()
	cfg.set_value(SECTION_AUDIO, "master_volume", clampf(master_volume, 0.0, 1.0))
	cfg.set_value(SECTION_AUDIO, "bgm_volume", clampf(bgm_volume, 0.0, 1.0))
	cfg.set_value(SECTION_AUDIO, "sfx_volume", clampf(sfx_volume, 0.0, 1.0))
	cfg.set_value(SECTION_AUDIO, "muted", muted)
	cfg.set_value(SECTION_AUDIO, "replay_sfx_enabled", replay_sfx_enabled)
	return cfg.save(config_path)


func apply_to_audio_server() -> void:
	_apply_bus(&"Master", master_volume, muted)
	_apply_bus(&"BGM", bgm_volume, muted)
	_apply_bus(&"SFX", sfx_volume, muted)


func to_dictionary() -> Dictionary:
	return {
		"master_volume": master_volume,
		"bgm_volume": bgm_volume,
		"sfx_volume": sfx_volume,
		"muted": muted,
		"replay_sfx_enabled": replay_sfx_enabled,
	}


static func linear_to_safe_db(linear: float) -> float:
	var clamped := clampf(linear, 0.0, 1.0)
	if clamped <= MIN_LINEAR:
		return SILENCE_DB
	return linear_to_db(clamped)


static func _apply_bus(bus_name: StringName, linear: float, force_mute: bool) -> void:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx < 0:
		return
	var clamped := clampf(linear, 0.0, 1.0)
	var is_silent := force_mute or clamped <= MIN_LINEAR
	AudioServer.set_bus_mute(idx, is_silent)
	AudioServer.set_bus_volume_db(idx, SILENCE_DB if is_silent else linear_to_db(clamped))
