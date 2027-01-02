extends RefCounted

const FOCUS_SCALE := 1.25
const FOCUS_MIN_SCALE := 2.0

static func bind_residue(group: Control, row: Control, cards: Array) -> void:
	var ids := {}
	for card in cards:
		if card.has("id"): ids[card.id] = true
	var stacked := false
	for slot in row.get_children():
		var face = slot.get_meta("card")
		var mark := slot.get_node("ResidueMark") as Label
		mark.visible = face is Dictionary and face.get("visible", false) and not face.get("concealed", true) and ids.has(face.get("id"))
		if mark.visible and slot.get_index() < row.get_child_count() - 1:
			stacked = true
	group.set_meta("stacked_residue", stacked)
	_format_marks(row, group.get_meta("expanded", false))

static func _format_marks(row: Control, expanded: bool) -> void:
	for slot in row.get_children():
		var mark := slot.get_node("ResidueMark") as Label
		if not mark.visible: continue
		var narrow := not expanded and slot.get_index() < row.get_child_count() - 1
		mark.text = "残\n留" if narrow else "残留"
		mark.size = Vector2(19, 38) if narrow else Vector2(38, 21)

## 每个战场独立维护展开与滚动。残留牌的小横排由战板单独处理。
static func sync_header(group: Control) -> void:
	var expanded := bool(group.get_meta("expanded", false))
	group.get_node("Who/Avatar/CollapseHint").visible = expanded
	group.get_node("Who").tooltip_text = "点击头像收起牌堆" if expanded else "点击牌堆或头像展开"

static func set_expanded(group: Control, expanded: bool) -> void:
	var list := group.get_parent()
	for sibling in list.get_children():
		if not sibling.has_meta("player_id"): continue
		var open := sibling == group and expanded
		if open == bool(sibling.get_meta("expanded", false)): continue
		sibling.set_meta("expanded", open)
		sync_header(sibling)
		_format_marks(sibling.get_node("Cards/Row"), open)
		var cards := sibling.get_node("Cards") as ScrollContainer
		cards.scroll_horizontal = 0
		cards.scroll_vertical = 0
	list.get_parent().set_meta("focus_group", group.get_instance_id())

static func reset(groups: ScrollContainer) -> void:
	if not groups.has_meta("layout_sig"): return
	groups.remove_meta("layout_sig")
	groups.remove_meta("focus_group")
	groups.get_node("List").custom_minimum_size = Vector2.ZERO
	groups.scroll_vertical = 0
	groups.scroll_horizontal = 0

## 把首行至末行均可见的目标组滚入视口。使用目标矩形，避免读到过渡中的旧位置。
static func _reveal(groups: ScrollContainer, signature: Array, rect: Rect2) -> void:
	if not is_instance_valid(groups) or groups.get_meta("layout_sig", []) != signature: return
	var top := floori(rect.position.y)
	var bottom := ceili(rect.end.y)
	var page := floori(groups.get_v_scroll_bar().page)
	if top < groups.scroll_vertical or bottom - top >= page:
		groups.scroll_vertical = top
	elif bottom > groups.scroll_vertical + page:
		groups.scroll_vertical = bottom - page

static func arrange(board, groups: ScrollContainer, rows: Array, bands: Array[Rect2], base: Rect2, aspect: float, pad: float) -> Dictionary:
	var cap := maxi(1, int(groups.get_meta("max_groups_per_row")))
	var signature := [base, bands, aspect, pad, cap]
	var specs := []
	var focus_id := int(groups.get_meta("focus_group", 0))
	var focus_index := -1
	for group: Control in rows:
		var row := group.get_node("Cards/Row") as Control
		var n := row.get_child_count()
		var expanded := bool(group.get_meta("expanded", false))
		var cols := maxi(1, int(group.get_meta("expanded_columns")))
		var lines := maxi(1, int(group.get_meta("expanded_visible_rows")))
		var step: float = board._played_step_ratio(group, n, aspect)
		var reserve := clampf(float(group.get_meta("collapsed_reserve_ratio")), 0.0, 1.0)
		var slots := PackedInt64Array()
		var buttons := false
		for slot in row.get_children():
			slots.append(slot.get_instance_id())
			var btn := slot.get_node_or_null("EffectButton") as Control
			if btn != null and btn.visible: buttons = true
		if group.get_instance_id() == focus_id: focus_index = specs.size()
		signature.append([group.get_instance_id(), group.has_meta("shown"), expanded, cols, lines, step, reserve, buttons, slots])
		var shown := mini(n, cols)
		var spread: float = shown * aspect + maxi(0, shown - 1) * board.PLAYED_CARD_GAP_RATIO
		var stack := aspect + maxi(0, n - 1) * step
		var width := spread if expanded else lerpf(stack, maxf(stack, spread), reserve)
		var visible_rows := mini(lines, ceili(float(n) / cols))
		specs.append({"count": n, "columns": cols, "expanded": expanded, "width": width, "max_lines": lines,
			"lines": visible_rows if expanded else 1, "reserve": reserve if not expanded and visible_rows > 1 else 0.0,
			"pad": pad if buttons else 0.0})
	if groups.get_meta("layout_sig", []) == signature: return {}
	groups.set_meta("layout_sig", signature)
	var list := groups.get_node("List") as Control
	groups.clip_contents = true
	list.clip_contents = true
	var result := solve(board, bands, specs, aspect, cap)
	var placements: Array[Rect2] = result.placements
	var scrolling: bool = result.height < board.PLAYED_CARD_MIN_H
	groups.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if scrolling else ScrollContainer.SCROLL_MODE_SHOW_NEVER
	groups.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	var viewport := base
	var content := Vector2.ZERO
	if scrolling:
		# 滚动后各行都会经过下方席位，不能沿用仅上半段可用的左侧辅带。
		var band := bands[-1]
		viewport = Rect2(base.position + band.position, band.size)
		var bar_width := groups.get_v_scroll_bar().get_combined_minimum_size().x
		var width := maxf(1.0, viewport.size.x - bar_width - 4.0)
		# 纵向已经需要滚动时，按每行组数分配宽度，避免挤成一小团。
		var height: float = maxf(board.PLAYED_CARD_MIN_H, minf(float(board.PLAYED_CARD_MAX_H), minf(viewport.size.y / 5.0, width / cap / 4.0)))
		# 视口很窄时先减少展开列数，保留滚动查看全部牌的能力。
		for spec in specs:
			if not spec.expanded: continue
			var size := _size(board, spec, height, aspect)
			while spec.columns > 1 and size.x > width:
				spec.columns -= 1
				var shown := mini(spec.count, spec.columns)
				spec.width = shown * aspect + maxi(0, shown - 1) * board.PLAYED_CARD_GAP_RATIO
				spec.lines = mini(spec.max_lines, ceili(float(spec.count) / spec.columns))
				size = _size(board, spec, height, aspect)
		placements = _pack(board, specs, height, width, cap, aspect, true)
		result.height = height
		result.counts.fill(0)
		result.counts[-1] = specs.size()
	else:
		groups.scroll_vertical = 0
		groups.scroll_horizontal = 0
	groups.position = viewport.position - Vector2(0, pad)
	groups.size = viewport.size + Vector2(0, pad)
	for i in placements.size():
		placements[i].position.y += pad
		content = content.max(placements[i].end)
		var spec: Dictionary = specs[i]
		spec.height = _height(board, spec, result.height)
		spec.gap = maxf(spec.height * board.PLAYED_ROW_GAP_RATIO, spec.pad)
		var box := rows[i].get_node("Cards") as ScrollContainer
		box.mouse_force_pass_scroll_events = true
	if scrolling and content.x > viewport.size.x - groups.get_v_scroll_bar().get_combined_minimum_size().x:
		groups.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	list.custom_minimum_size = content.ceil()
	groups.set_meta("layout_bands", bands)
	groups.set_meta("layout_band_counts", result.counts)
	if focus_index >= 0 and scrolling:
		var focus_rect := placements[focus_index].grow_side(SIDE_TOP, pad)
		_reveal.call_deferred(groups, signature, focus_rect)
	groups.remove_meta("focus_group")
	return {"placements": placements, "specs": specs}

## 展开组的牌更大，普通组保持最小可读高度。测量和最终渲染共用这一尺寸。
static func _height(board, spec: Dictionary, base: float) -> float:
	return maxf(base * FOCUS_SCALE, board.PLAYED_CARD_MIN_H * FOCUS_MIN_SCALE) if spec.expanded else base

static func _size(board, spec: Dictionary, base: float, aspect: float) -> Vector2:
	var h := _height(board, spec, base)
	var side := maxf(h * board.PLAYED_SIDE_GAP_RATIO, board.PLAYED_SIDE_GAP_MIN)
	var badge := maxf(0.0, 1.0 - board.POWER_BADGE_INSET_RATIO) * 0.46
	var w: float = h * (board.PLAYED_AVATAR_W_RATIO * (1.0 + badge) + spec.width) + side + board._played_badge_left_padding(h * aspect)
	var gap := maxf(h * board.PLAYED_ROW_GAP_RATIO, spec.pad)
	return Vector2(w, h * (spec.lines + spec.reserve) + gap * maxi(0, spec.lines - 1))

## 同一装箱算法用于一屏排布和溢出排布。每行单独居中，不截断过宽的单组。
static func _pack(board, specs: Array, height: float, width: float, limit: int, aspect: float, distribute := false) -> Array[Rect2]:
	var gap := maxf(height * board.PLAYED_SIDE_GAP_RATIO, board.PLAYED_SIDE_GAP_MIN)
	var result: Array[Rect2] = []
	var y := 0.0
	while result.size() < specs.size():
		var first := result.size()
		var remaining := specs.size() - first
		var quota := ceili(float(remaining) / ceili(float(remaining) / limit))
		var x := 0.0
		var row_h := 0.0
		var top := 0.0
		for i in range(first, first + quota):
			var spec: Dictionary = specs[i]
			var size := _size(board, spec, height, aspect)
			if x > 0.0 and x + size.x > width: break
			result.append(Rect2(Vector2(x, y), size))
			top = maxf(top, spec.pad)
			row_h = maxf(row_h, size.y)
			x += size.x + gap
		var shift := maxf(0.0, (width - x + gap) * 0.5)
		var spare := shift * 2.0 / (result.size() - first) if distribute else 0.0
		var extra := maxf(0.0, top - height * board.PLAYED_ROW_GAP_RATIO) if first > 0 else 0.0
		for i in range(first, result.size()):
			var offset_x := (i - first + 0.5) * spare if distribute else shift
			result[i].position += Vector2(offset_x, extra + (row_h - result[i].size.y) * 0.5)
		y += extra + row_h + height * board.PLAYED_ROW_GAP_RATIO
	return result

static func _best(board, band: Rect2, specs: Array, cap: int, aspect: float) -> Dictionary:
	var best := 0.0
	var per_row := 1
	for limit in range(1, mini(cap, specs.size()) + 1):
		var low: float = maxf(best, board.PLAYED_CARD_MIN_H)
		var high := minf(band.size.y, float(board.PLAYED_CARD_MAX_H))
		for iteration in 19:
			var h := low if iteration == 0 else (high + low) * 0.5
			var fits := true
			for r in _pack(board, specs, h, band.size.x, limit, aspect):
				if r.end.x > band.size.x or r.end.y > band.size.y:
					fits = false
					break
			if fits:
				low = h
				if h > best:
					best = h
					per_row = limit
			elif iteration == 0: break
			else: high = h
	return {"height": best, "per_row": per_row}

## 先尝试高主带与上半部通栏。只有存在席位旁的辅带时才需要枚举分配。
static func solve(board, bands: Array[Rect2], specs: Array, aspect: float, cap: int) -> Dictionary:
	var best := 0.0
	var counts: Array[int] = []
	counts.resize(bands.size())
	counts.fill(0)
	var placements: Array[Rect2] = []
	var max_rows := 0
	for band in bands:
		max_rows += floori(band.size.y / board.PLAYED_CARD_MIN_H)
	if specs.size() > max_rows * cap:
		return {"height": best, "placements": placements, "counts": counts}
	var regions: Array[Rect2] = [bands[-1]]
	if bands.size() == 2:
		var top := maxf(bands[0].position.y, bands[1].position.y)
		var bottom := minf(bands[0].end.y, bands[1].end.y)
		regions.append(Rect2(bands[0].position.x, top, bands[1].end.x - bands[0].position.x, bottom - top))
	for band in regions:
		var plan := _best(board, band, specs, cap, aspect)
		if plan.height > best:
			best = plan.height
			counts[-1] = specs.size()
			placements = _center(board, band, specs, best, plan.per_row, aspect)
	if bands.size() == 2:
		var max_left := mini(specs.size(), cap * floori(bands[0].size.y / board.PLAYED_CARD_MIN_H))
		for n in range(1, max_left+1):
			var left := specs.slice(0, n)
			var right := specs.slice(n)
			var a := _best(board, bands[0], left, cap, aspect)
			if a.height <= best: continue
			var b := _best(board, bands[1], right, cap, aspect) if not right.is_empty() else a
			var h := minf(a.height, b.height)
			if h <= best: continue
			best = h
			counts.assign([n, specs.size() - n])
			placements = _center(board, bands[0], left, h, a.per_row, aspect)
			if not right.is_empty(): placements.append_array(_center(board, bands[1], right, h, b.per_row, aspect))
	return {"height": best, "placements": placements, "counts": counts}

static func _center(board, band: Rect2, specs: Array, h: float, per_row: int, aspect: float) -> Array[Rect2]:
	var rects := _pack(board, specs, h, band.size.x, per_row, aspect)
	var bottom := 0.0
	for r in rects: bottom = maxf(bottom, r.end.y)
	var offset := band.position + Vector2(0, maxf(0, band.size.y - bottom) * 0.5)
	for i in rects.size(): rects[i].position += offset
	return rects
