extends RefCounted
## 本地演出只读公开视图。牌从牌堆翻开，随后收进左侧局势栏。
const RevealStage = preload("res://scripts/game_scene/v2/situation_reveal_stage.gd")
const ENTER := 0.58
const EXIT := 0.48
var _seen := {}
var _current := Vector2i.ZERO
var _layer: CanvasLayer
var _stage: RevealStage
var _elapsed := 0.0
var _hold := 0.0

func playing() -> bool:
	return is_instance_valid(_layer) and _layer.visible

func sync(board: Control, view: Dictionary, delta: float, covered: bool) -> void:
	var card: Dictionary = view.get("situation", {})
	var key := Vector2i(int(view.get("round", 0)), int(card.get("id", 0)))
	var replay: bool = board.network_session != null and board.network_session.get("read_only_replay") == true
	if replay or view.get("game_over", false) or key.x <= 0 or key.y <= 0 or not card.get("visible", false) or card.get("concealed", true):
		_clear()
		return
	if key != _current:
		_clear()
		if covered or _seen.has(key) or not board._source.read_pending().is_empty(): return
		if not is_instance_valid(_layer):
			_layer = CanvasLayer.new()
			_layer.name = "SituationReveal"
			_layer.layer = 80
			board.add_child(_layer)
			_stage = RevealStage.new()
			_layer.add_child(_stage)
			_stage.dismiss.connect(_dismiss)
		_current = key
		_elapsed = 0.0
		_hold = clampf(2.45 + str(card.get("description", "")).length() * 0.025, 2.8, 5.0)
		_stage.bind(board, view, card)
	_layer.visible = not covered and board._source.read_pending().is_empty()
	if not _layer.visible: return
	_elapsed += delta
	var remaining := ENTER + _hold - _elapsed
	if remaining <= -EXIT:
		_seen[key] = true
		_clear()
		return
	_stage.pose(clampf(_elapsed / ENTER, 0.0, 1.0), clampf(-remaining / EXIT, 0.0, 1.0), clampf(remaining / _hold, 0.0, 1.0), _elapsed)

func _dismiss() -> void:
	_seen[_current] = true
	_elapsed = maxf(_elapsed, ENTER + _hold)

func _clear() -> void:
	if _current == Vector2i.ZERO: return
	_current = Vector2i.ZERO
	if is_instance_valid(_layer): _layer.hide()
