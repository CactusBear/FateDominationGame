extends RefCounted

const MAX_VISIBLE_ROUNDS := 15

static func render(board, dots: Node, current: int, total: int, climax: Array) -> void:
	dots.show()
	board._clear(dots)
	var count := mini(MAX_VISIBLE_ROUNDS, total)
	var first := clampi(current - (count >> 1), 1, maxi(1, total - count + 1))
	for round_id in range(first, first + count):
		var dot = board._spawn("Dot", dots)
		var is_climax := climax.has(round_id)
		if round_id < current:
			board._set_variation(dot, "DotClimaxPassed" if is_climax else "DotPassed")
		elif round_id == current:
			board._set_variation(dot, "DotCurrent")
		else:
			board._set_variation(dot, "DotClimaxPending" if is_climax else "DotPending")
