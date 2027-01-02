extends RefCounted

const MAX_VISIBLE_ROUNDS := 15

static func render_timeline(board, center: Node, round_id: int, phase_id: String, state: Dictionary) -> void:
	var phases := center.get_node("Phases")
	board._clear(phases)
	var labels: Dictionary = state.get("phase_labels", {})
	var passed := true
	for key in state.get("phases", []):
		var on: bool = key == phase_id
		if on: passed = false
		var tag = board._spawn("PhaseOn" if on else ("PhasePassed" if passed else "PhasePending"), phases)
		board._set_text(tag, "Label", "%s阶段" % labels.get(key, board._phase_cn(key)))
	render(board, center.get_node("Dots"), round_id, int(state.get("total_rounds", 0)), state.get("climax_rounds", []))

static func render(board, dots: Node, current: int, total: int, climax: Array) -> void:
	dots.show()
	board._clear(dots)
	var count := mini(MAX_VISIBLE_ROUNDS, total)
	var first := clampi(current - (count >> 1), 1, maxi(1, total - count + 1))
	for round_id in range(first, first + count):
		var dot = board._spawn("Dot", dots).get_node("Diamond")
		var is_climax := climax.has(round_id)
		if round_id < current:
			board._set_variation(dot, "DotClimaxPassed" if is_climax else "DotPassed")
		elif round_id == current:
			board._set_variation(dot, "DotCurrent")
		else:
			board._set_variation(dot, "DotClimaxPending" if is_climax else "DotPending")
