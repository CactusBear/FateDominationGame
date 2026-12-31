extends RefCounted

## 战斗结算与胜利播报：节点骨架在 battle_board_v2.tscn 的 BattleBroadcast，
## 战板只传自身；本模块按数据生成各战区明细、绑定文案并播放入场与确认节奏。
## 所有数值都读 BattleResolver 写好的 last_battle_result，界面不重算威力/战果/胜负。
const ScoreReveal = preload("res://scripts/game_scene/battle_score_reveal.gd")
const MapPresentation = preload("res://scripts/game_scene/battle_io/map_presentation.gd")
const BROADCAST_OPEN_DELAY := 3.0       # 最后一人战斗阶段结束后等待再显示结算


# --- 战报 ---
## 战斗结算并入日志：日志弹窗按"本次战斗结算 → 历史日志"的顺序展示同一份记录。
## 战报不再是独立入口，避免与日志重复展示同一批信息
static func _battle_result_lines(board, res: Dictionary, header: String) -> Array[String]:
	var out: Array[String] = []
	var details: Dictionary = res.get("details_by_area", {})
	if details.is_empty():
		return out
	out.append(header)
	for area_name in details.keys():
		out.append(_battle_result_line(board, str(area_name), details[area_name]))
	return out


## 单个战区的结算文案：胜者与最高威力，或无需战斗 / 无人获胜
static func _battle_result_line(board, area_name: String, detail: Dictionary) -> String:
	var winners: Array = detail.get("winners", [])
	var needs_win: bool = bool(detail.get("needs_win", true))
	if not needs_win:
		return "【%s】无需战斗，在场者共同获得战果" % area_name
	if winners.is_empty():
		return "【%s】无人可获胜，战区战果保留" % area_name
	var names := PackedStringArray()
	for wid in winners:
		names.append(board._player_name(int(wid)))
	return "【%s】胜者：%s，最高威力 %s" % [area_name, "、".join(names), BaseNumber.display_text(detail.get("highest_power", 0))]


# --- 战斗胜利播报 ---
## 全屏遮罩层：骨架（背板/暗角/粒子/标题/副标题/滚动区/继续按钮）在 tscn 里，脚本只按数据
## 生成每个战场的明细块并绑定文案、播放入场与确认节奏。样式用 v2 既有 Theme 变体 + 自绘金色装饰。
static func _battle_broadcast_node(board) -> Control:
	if board._broadcast_node != null and is_instance_valid(board._broadcast_node):
		return board._broadcast_node
	board._broadcast_node = board.get_node_or_null("BattleBroadcast") as Control
	if board._broadcast_node == null:
		return null
	var btn := board._broadcast_node.get_node("ContinueBtn") as Button
	var continue_cb := Callable(board, "_on_broadcast_continue_pressed")
	if btn != null and not btn.pressed.is_connected(continue_cb):
		btn.pressed.connect(continue_cb)
	var absent := board._broadcast_node.get_node("ConfirmAbsentBtn") as Button
	var absent_cb := Callable(board, "_on_broadcast_absent_pressed")
	if not absent.pressed.is_connected(absent_cb):
		absent.pressed.connect(absent_cb)
	board._broadcast_node.hide()
	return board._broadcast_node


## 每帧检查：结算暂停后等待再弹出；AI 只在入场完成后确认，全部确认后放行。
static func _update_battle_broadcast(board, delta: float) -> void:
	var declaration := _read_broadcast_declaration(board)
	var pending: bool = declaration.get("pending", false)
	var batch: int = declaration.get("batch_id", 0)
	if batch != board._broadcast_batch_id:
		_hide_broadcast(board)
		board._broadcast_wait_elapsed = 0.0
		board._broadcast_reveal_done = false
		board._broadcast_batch_id = batch
	if not pending:
		board._broadcast_wait_elapsed = 0.0
	if pending and not board._broadcast_active:
		board._broadcast_wait_elapsed += maxf(0.0, delta)
		if board._broadcast_wait_elapsed >= BROADCAST_OPEN_DELAY:
			_show_battle_broadcast(board)
	elif not pending and board._broadcast_active:
		# 兜底：引擎已放行但播报还挂着（如外部直接全部确认），收起
		_hide_broadcast(board)
	if board._broadcast_active:
		_refresh_broadcast_continue(board)


## UI 只消费显式屏障声明，不从核心补齐资格。
static func _read_broadcast_declaration(board) -> Dictionary:
	return board._source.read_view().get("battle_broadcast", {}) if board._source != null else {}


## 预先填好完整战报，地图动画结束或跳过时直接显示。
static func _show_battle_broadcast(board) -> void:
	var overlay := _battle_broadcast_node(board)
	if overlay == null:
		return
	var view: Dictionary = board._source.read_view()
	var details: Dictionary = view.get("battle_result", {})
	var list := overlay.get_node("AreaScroll/List") as VBoxContainer
	board._clear(list)
	# 稳定分组：只按有无战果分前后，两组内部均保留地图默认顺序。
	for scored in [true, false]:
		for area in view.get("areas", []):
			var area_name := str(area.get("name", ""))
			var detail: Dictionary = details.get(area_name, {})
			if (float(detail.get("total_score", 0)) > 0) == scored:
				list.add_child(_build_broadcast_area_row(board, area_name, detail))
	board._broadcast_active = true
	board._broadcast_reveal_done = false
	overlay.get_node("ContinueBtn").hide()
	overlay.get_node("AreaScroll").scroll_vertical = 0
	overlay.hide()
	var reveal := ScoreReveal.new()
	board._score_reveal = reveal
	board.add_child(reveal)
	reveal.finished.connect(Callable(board, "_finish_score_reveal"))
	var bridge := board.get_node_or_null("BattleSfxBridge") as BattleSfxBridge
	if bridge != null:
		bridge.bind_battle_report(reveal.finished, board._broadcast_batch_id, view)
	reveal.play(board._strips, board._select_scroll, board._main_area_index, details, board._broadcast_style.font(true), board._player_name, board.get_node("Top"))


static func _finish_score_reveal(board) -> void:
	_remove_score_reveal(board)
	var overlay := _battle_broadcast_node(board)
	board.move_child(overlay, board.get_child_count() - 1)
	overlay.show()
	board._broadcast_reveal_done = true
	_refresh_broadcast_continue(board)


static func _remove_score_reveal(board) -> void:
	if board._score_reveal != null:
		board._score_reveal.restore()
		board._score_reveal.finished.disconnect(Callable(board, "_finish_score_reveal"))
		board._score_reveal.queue_free()
		board._score_reveal = null


## 亮起「继续」按钮并实时刷新「已确认 n/7」提示。
static func _refresh_broadcast_continue(board) -> void:
	var overlay := _battle_broadcast_node(board)
	if overlay == null:
		return
	var btn := overlay.get_node("ContinueBtn") as Button
	var absent := overlay.get_node("ConfirmAbsentBtn") as Button
	absent.visible = board._broadcast_reveal_done and not _broadcast_absent_declaration(board).is_empty()
	absent.disabled = not board._battle_command_input_available("broadcast_confirm_absent")
	if not board._broadcast_reveal_done:
		return
	if not btn.visible:
		btn.visible = true
		btn.modulate.a = 0.0
		var tw := btn.create_tween()
		tw.tween_property(btn, "modulate:a", 1.0, 0.3)
	var declaration := _read_broadcast_declaration(board)
	var confirmed: Array = declaration.get("confirmed", [])
	var confirmers: Array = declaration.get("confirmers", [])
	btn.text = "继续（已确认 %d/%d）" % [confirmed.size(), confirmers.size()]
	btn.disabled = not _broadcast_confirm_available(board, declaration)


## 「继续」按钮：本地玩家确认自己；AI 玩家由上面的逐人自动确认补齐。
static func _on_broadcast_continue_pressed(board) -> void:
	var declaration := _read_broadcast_declaration(board)
	if not _broadcast_confirm_available(board, declaration): return
	board._submit_battle_command("confirm_broadcast", {"batch_id": declaration.batch_id})


static func _broadcast_confirm_available(board, declaration: Dictionary) -> bool:
	return board._broadcast_reveal_done and declaration.get("pending", false) and declaration.get("batch_id") == board._broadcast_batch_id and declaration.get("confirmers", []).has(board._battle_command_observer) and not declaration.get("confirmed", []).has(board._battle_command_observer) and board._battle_command_input_available("confirm_broadcast")


## 尚无此授权投影，缺字段保持隐藏，不拿 connection_wait 充当授权。
## 交接 schema: actions.broadcast_confirm_absent = {can_confirm:bool, view_seq:int, batch_id:int, seats:Array[int]}。
static func _broadcast_absent_declaration(board) -> Dictionary:
	if board.network_session == null or board._source == null: return {}
	var view: Dictionary = board._source.read_view()
	var broadcast: Dictionary = view.get("battle_broadcast", {})
	var declared = board._source.read_actions().get("broadcast_confirm_absent")
	if not declared is Dictionary or declared.get("can_confirm") != true or not declared.get("view_seq") is int or not declared.get("batch_id") is int or not declared.get("seats") is Array: return {}
	if not broadcast.get("pending", false) or declared.view_seq != view.get("seq") or declared.batch_id != broadcast.get("batch_id") or declared.seats.is_empty(): return {}
	if board.network_session.view.get("owner") != board.network_session.peer_id(): return {}
	var seats: Array = []
	for seat in declared.seats:
		if not seat is int or seats.has(seat) or not broadcast.get("confirmers", []).has(seat) or broadcast.get("confirmed", []).has(seat): return {}
		seats.append(seat)
	return {"view_seq":declared.view_seq, "batch_id":declared.batch_id, "seats":seats}


static func _on_broadcast_absent_pressed(board) -> void:
	var declaration := _broadcast_absent_declaration(board)
	if not board._broadcast_reveal_done or declaration.is_empty(): return
	board._submit_battle_command("broadcast_confirm_absent", declaration)


static func _hide_broadcast(board) -> void:
	board._broadcast_active = false
	_remove_score_reveal(board)
	var overlay := _battle_broadcast_node(board)
	if overlay != null:
		overlay.visible = false


## 一个战场的结算明细块：结论 + 每名参战者的威力构成 + 战果去向。
static func _build_broadcast_area_row(board, area_name: String, detail: Dictionary) -> Control:
	var row := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.06, 0.11, 0.78)
	sb.border_color = Color(0.72, 0.56, 0.26, 0.5)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	row.add_theme_stylebox_override("panel", sb)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	# 战区地图半透明背景（铺满卡片，垫在内容之下）
	var area_img := _broadcast_area_image(board, area_name)
	if area_img != "" and LoadHelper.texture_exists(area_img):
		var bg := TextureRect.new()
		bg.texture = LoadHelper.load_texture(area_img)
		bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		bg.modulate = Color(1, 1, 1, 0.14)
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(bg)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 7)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 22)
	margin.add_theme_constant_override("margin_right", 22)
	margin.add_theme_constant_override("margin_top", 16)
	margin.add_theme_constant_override("margin_bottom", 16)
	margin.add_child(box)
	row.add_child(margin)

	var winners: Array = detail.get("winners", [])
	var needs_win: bool = bool(detail.get("needs_win", true))
	# 标题只写战区名
	var title := Label.new()
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_override("font", board._broadcast_style.font(true))
	title.add_theme_font_size_override("font_size", 24)
	title.text = area_name
	title.add_theme_color_override("font_color", Color(1.0, 0.85, 0.35))
	box.add_child(title)
	# 结论：仅战斗区域写胜者；魔术工房/侦察（无需比威力）只写标题不写胜者
	if needs_win:
		var concl := Label.new()
		concl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		concl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		concl.add_theme_font_override("font", board._broadcast_style.font(false))
		concl.add_theme_font_size_override("font_size", 16)
		if winners.is_empty():
			concl.text = "无人可获胜，战区战果保留"
			concl.add_theme_color_override("font_color", Color(0.72, 0.76, 0.82))
		else:
			var winner_scores: Array[String] = []
			for pid in winners:
				winner_scores.append("%s（战果 %s）" % [board._player_name(int(pid)), BaseNumber.display_text(detail.get("score_gained", {}).get(str(pid), 0))])
			concl.text = "胜者：%s" % "、".join(winner_scores)
			concl.add_theme_color_override("font_color", Color(1.0, 0.85, 0.35))
		box.add_child(concl)

	# 细分隔线
	var sep := ColorRect.new()
	sep.color = Color(0.72, 0.56, 0.26, 0.32)
	sep.custom_minimum_size = Vector2(0, 1)
	sep.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(sep)

	# 每名参战玩家：头像 + 威力构成
	var powers: Dictionary = detail.get("powers", {})
	var effective: Array = detail.get("effective_players", [])
	for pid in detail.get("players", []):
		var pname: String = board._player_name(int(pid))
		var prow := HBoxContainer.new()
		prow.add_theme_constant_override("separation", 10)
		var avatar := TextureRect.new()
		avatar.custom_minimum_size = Vector2(36, 36)
		avatar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		avatar.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		avatar.material = board._broadcast_style.avatar_mask()
		var himg: String = board._header_img(int(pid))
		avatar.texture = LoadHelper.load_texture(himg) if himg != "" and LoadHelper.texture_exists(himg) else null
		prow.add_child(avatar)
		var line := Label.new()
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_theme_font_override("font", board._broadcast_style.font(false))
		line.add_theme_font_size_override("font_size", 17)
		if powers.has(str(pid)):
			var pw: Dictionary = powers[str(pid)]
			var parts: Array[String] = ["%s 威力 %d ＝ 出牌 %d" % [pname, int(pw.get("total", 0)), int(pw.get("power", 0))]]
			for item in [["bonus", "加成"], ["board", "场上牌"], ["location_benefit", "地利"]]:
				var v: int = int(pw.get(item[0], 0))
				if v != 0:
					parts.append("%s %+d" % [item[1], v])
			line.text = " ＋ ".join(parts)
			line.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5) if winners.has(pid) else Color(0.85, 0.88, 0.95))
		elif not effective.has(pid):
			line.text = "%s 不参与胜负判定" % pname
			line.add_theme_color_override("font_color", Color(0.72, 0.62, 0.62))
		else:
			line.text = "%s 未参与威力比较" % pname
			line.add_theme_color_override("font_color", Color(0.72, 0.74, 0.8))
		prow.add_child(line)
		box.add_child(prow)

	# 战果去向：事件牌 + 竞争 = 总战果，再写每人实得净变化（含令咒 / 扣分）
	var total_score: int = int(detail.get("total_score", 0))
	var score_line := Label.new()
	score_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	score_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	score_line.add_theme_font_override("font", board._broadcast_style.font(false))
	score_line.add_theme_font_size_override("font_size", 16)
	score_line.add_theme_color_override("font_color", Color(1.0, 0.85, 0.45))
	var gained: Dictionary = detail.get("score_gained", {})
	var gained_parts: Array[String] = []
	for pid in gained.keys():
		gained_parts.append("%s %+d" % [board._player_name(int(pid)), int(gained[pid])])
	var source_text: String = "事件牌 %d ＋ 竞争 %d ＝ %d" % [int(detail.get("event_score", 0)), int(detail.get("competition_score", 0)), total_score]
	if gained_parts.is_empty():
		score_line.text = "战果 %s，无人获得" % source_text
	else:
		score_line.text = "战果 %s；%s" % [source_text, "、".join(gained_parts)]
	box.add_child(score_line)
	return row


static func _broadcast_area_image(board, area_name: String) -> String:
	var areas: Array = board._source.read_view().get("areas", []) if board._source != null else []
	for i in range(areas.size()):
		if str(areas[i].get("name", "")) == area_name:
			return MapPresentation.image(areas[i])
	return ""
