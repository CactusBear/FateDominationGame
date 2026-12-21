extends RefCounted

# 只管理调用方传入的进程内现场；来源准入和执行由调用方负责。
static func pending(run:Dictionary) -> bool:
	return run.has("choice_frames")

static func valid(run:Dictionary) -> bool:
	if not pending(run): return true
	var saved = run.choice_frames
	if not saved is Array or saved.is_empty(): return false
	for frame in saved:
		if not frame is Dictionary or not is_same(frame.get("effect"), run.get("effect")) or not is_same(frame.get("context"), run.get("context")):
			return false
	return true

static func capture(run:Dictionary, frames:Array) -> bool:
	if pending(run) or frames.is_empty(): return false
	var candidate:Dictionary = {"effect":run.get("effect"), "context":run.get("context"), "choice_frames":frames}
	if not valid(candidate): return false
	run["choice_frames"] = frames.duplicate()
	return true

static func owns_frame(run:Dictionary, frame:Dictionary) -> bool:
	if not pending(run) or not valid(run): return false
	for saved in run.choice_frames:
		if is_same(saved, frame): return true
	return false

static func frames(run:Dictionary) -> Array:
	return run.choice_frames if pending(run) and valid(run) else []

static func take(run:Dictionary) -> Array:
	if not pending(run) or not valid(run): return []
	var saved:Array = run.choice_frames
	discard(run)
	return saved

static func discard(run:Dictionary) -> void:
	run.erase("choice_frames")
