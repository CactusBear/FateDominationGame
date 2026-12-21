extends RefCounted

## 单栏为整场，双栏为左侧辅助区和主区，旧三栏才要求左右均衡。
static func _distributions(columns: int, total: int) -> Array:
	if columns == 1: return [[total]]
	var options := []
	for left in range(total + 1):
		if columns == 2:
			options.append([left, total - left])
			continue
		for right in range(maxi(0, left - 1), mini(total - left, left + 1) + 1):
			var middle := total - left - right
			if total == 1 and middle != 1: continue
			options.append([left, middle, right])
	return options

static func solve(board, bands: Array[Rect2], units: Array[Vector2], aspect: float) -> Dictionary:
	var best_height := 0.0
	var best_counts: Array[int] = []
	for counts in _distributions(bands.size(), units.size()):
		var start := 0
		var height := INF
		for i in bands.size():
			if counts[i] > 0:
				height = minf(height, board._band_card_h(bands[i], units.slice(start, start + counts[i]), 1, aspect))
			start += counts[i]
		if height > best_height:
			best_height = height
			best_counts.assign(counts)
	var stacked := false
	var shared := bands[0]
	for band in bands:
		var top := maxf(shared.position.y, band.position.y)
		var bottom := minf(shared.end.y, band.end.y)
		shared = Rect2(shared.position.x, top, band.end.x - shared.position.x, bottom - top)
	if not units.is_empty() and shared.size.y > best_height * units.size():
		var height: float = board._band_card_h(shared, units, 1, aspect)
		if height > best_height:
			best_height = height
			best_counts.resize(bands.size())
			best_counts.fill(0)
			best_counts[mini(1, bands.size() - 1)] = units.size()
			stacked = true
	var placements: Array[Rect2] = []
	var start := 0
	var padding: float = board._played_badge_left_padding(best_height * aspect) if aspect > 0 else 0.0
	for i in best_counts.size():
		if best_counts[i] == 0: continue
		var region := shared if stacked else bands[i]
		var batch := units.slice(start, start + best_counts[i])
		for placed: Rect2 in board._packed_play_rows(batch, best_height, region.size.x, 1, padding):
			if not stacked: placed.position.x = 0.0
			placed.position += region.position
			placements.append(placed)
		start += best_counts[i]
	return {"height": best_height, "placements": placements, "counts": best_counts}
