extends RefCounted

## 出牌区多方案动态装箱求解器：
## 支持单栏/双栏/旧三栏以及多行多列（按 max_per_row 枚举横向并排与跨栏合并），
## 选取能让统一卡高最大且真实落位居中贴合可用矩形的方案。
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

static func _best_band_solution(board, band: Rect2, units: Array[Vector2], max_per_row: int, aspect: float) -> Dictionary:
	if units.is_empty() or band.size.x <= 1.0 or band.size.y <= 1.0:
		return {"height": 0.0, "per_row": 1}
	var cap := clampi(max_per_row, 1, units.size())
	var best_h := 0.0
	var best_per_row := 1
	for per_row in range(1, cap + 1):
		var h: float = board._band_card_h(band, units, per_row, aspect)
		if h > best_h + 0.01:
			best_h = h
			best_per_row = per_row
	return {"height": best_h, "per_row": best_per_row}

static func solve(board, bands: Array[Rect2], units: Array[Vector2], aspect: float, max_per_row: int = 3) -> Dictionary:
	if bands.is_empty() or units.is_empty():
		return {"height": 0.0, "placements": [] as Array[Rect2], "counts": [] as Array[int]}
	var cap := clampi(max_per_row, 1, units.size())
	var best_height := 0.0
	var best_counts: Array[int] = []
	var best_per_rows: Array[int] = []
	var best_use_full := false
	var best_full_rect := Rect2()
	var best_full_per_row := 1

	# 方案 A：分栏分配（双栏时为“席位上方辅带 + 席位右侧高主带”，单栏时即全区域），每栏各自尝试 1..cap 组并行
	for counts in _distributions(bands.size(), units.size()):
		var start := 0
		var height := INF
		var per_rows: Array[int] = []
		per_rows.resize(bands.size())
		per_rows.fill(1)
		for i in bands.size():
			if counts[i] > 0:
				var sub := _best_band_solution(board, bands[i], units.slice(start, start + counts[i]), cap, aspect)
				height = minf(height, float(sub.height))
				per_rows[i] = int(sub.per_row)
			start += counts[i]
		if height < INF and height > best_height + 0.01:
			best_height = height
			best_counts.assign(counts)
			best_per_rows.assign(per_rows)

	# 方案 B：跨栏横向大通栏（取所有栏公共纵向交集与整体横向并集），解决“宽屏横向并排比单侧竖排更大”的场景
	if bands.size() > 1:
		var left_x := INF
		var right_x := -INF
		var top_y := -INF
		var bottom_y := INF
		for band in bands:
			left_x = minf(left_x, band.position.x)
			right_x = maxf(right_x, band.end.x)
			top_y = maxf(top_y, band.position.y)
			bottom_y = minf(bottom_y, band.end.y)
		var shared := Rect2(left_x, top_y, maxf(0.0, right_x - left_x), maxf(0.0, bottom_y - top_y))
		if shared.size.x > 1.0 and shared.size.y > 1.0:
			var merged := _best_band_solution(board, shared, units, cap, aspect)
			if float(merged.height) > best_height + 0.01:
				best_height = float(merged.height)
				best_use_full = true
				best_full_rect = shared
				best_full_per_row = int(merged.per_row)
				best_counts.resize(bands.size())
				best_counts.fill(0)
				best_counts[mini(1, bands.size() - 1)] = units.size()

	var placements: Array[Rect2] = []
	var padding: float = board._played_badge_left_padding(best_height * aspect) if aspect > 0.0 else 0.0
	if best_use_full:
		var packed: Array[Rect2] = board._packed_play_rows(units, best_height, best_full_rect.size.x, best_full_per_row, padding)
		var content_h := 0.0
		for r in packed:
			content_h = maxf(content_h, r.end.y)
		var offset_y := maxf(0.0, (best_full_rect.size.y - content_h) * 0.5)
		for placed in packed:
			placed.position += best_full_rect.position + Vector2(0.0, offset_y)
			placements.append(placed)
		return {"height": best_height, "placements": placements, "counts": best_counts}

	var start := 0
	for i in best_counts.size():
		if best_counts[i] == 0: continue
		var region := bands[i]
		var batch := units.slice(start, start + best_counts[i])
		var per_row := best_per_rows[i] if i < best_per_rows.size() else 1
		var packed: Array[Rect2] = board._packed_play_rows(batch, best_height, region.size.x, per_row, padding)
		var content_h := 0.0
		for r in packed:
			content_h = maxf(content_h, r.end.y)
		var offset_y := maxf(0.0, (region.size.y - content_h) * 0.5)
		for placed in packed:
			placed.position += region.position + Vector2(0.0, offset_y)
			placements.append(placed)
		start += best_counts[i]
	return {"height": best_height, "placements": placements, "counts": best_counts}
