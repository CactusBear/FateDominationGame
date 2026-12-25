extends RefCounted

const ROUNDING := ["ceil", "floor"]
const STANDARD := {"competition_min_players":2, "tie_rounding":"ceil"}

static func valid(value: Variant) -> bool:
	if not value is Dictionary or value.size() != 2: return false
	var minimum = value.get("competition_min_players")
	return (minimum is int or minimum is float) and is_finite(minimum) and floor(minimum) == minimum \
		and minimum >= 1 and minimum <= 2147483647 and value.get("tie_rounding") in ROUNDING


static func competition_score(area_score: float, players: int, rules: Dictionary) -> float:
	return area_score if players >= rules.competition_min_players else 0.0


static func split_score(score: int, winners: int, rules: Dictionary) -> int:
	var share := float(score) / winners
	return floori(share) if rules.tie_rounding == "floor" else ceili(share)
