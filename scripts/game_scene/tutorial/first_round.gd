extends RefCounted

## 只解释客户端收到的动作和选牌预览，不代替规则校验。
const LOOK := ["先认一张牌", "按住 {zoom_key} 划过下方手牌，或停留 1 秒打开大图。大图打开后直接滚轮缩放。移到大图上右键看说明。用快捷键打开时，请继续按住 {zoom_key}。右键点手牌本身会翻面。"]
const MOVE_TITLE := "常规移动只能向前"
const MOVE_ROUTE := "出牌前，常规移动只能沿魔术工房 → 深山町 → 新都 → 侦察前进，不能逆向。"
const FACE_RULE := "交战时通常至少明置一张，未交战可两张都暗置。"

static func destinations(view: Dictionary, ids: Array, costs: Dictionary = {}) -> String:
	var names := PackedStringArray()
	for area in view.get("areas", []):
		if ids.has(area.id):
			var cost = costs.get(str(area.id))
			names.append(area.name if cost == null else "%s（%s）" % [area.name, cost])
	return "、".join(names)

static func hint(view: Dictionary, actions: Dictionary, group: Dictionary) -> Array:
	if view.get("current_player", -1) != view.get("observer", -2):
		return ["看上方的行动顺位", "每个阶段大家依次行动。等轮到你时再操作。点头像查看详情，再点收起。新回合会轮换先手。"]
	var deploy: Array = actions.get("deploy_areas", [])
	if not deploy.is_empty():
		return ["前哨  /  选择落点", "可部署到%s。工房补魔力，战场争战果。左键展开卷轴，再点卷轴空白处确认。先到优先拿好位置。" % destinations(view, deploy)]
	if view.get("phase") == "action":
		var preview: Dictionary = group.get("preview", {})
		var count: int = group.get("cards", []).size()
		if group.get("submitted", false) or group.get("waiting", false):
			return ["核对出牌中", "等预览更新后再操作。提交前左键再点选中的牌可以撤下。"]
		if count > 0:
			var title := "已选%d张 · 暗置%d张" % [count, group.hidden.count(true)]
			if preview.get("can_submit", false):
				return [title, "消耗 %s 魔力，剩余 %s。核对明暗和预估威力后，点右下「出牌」整组提交。左键再点可撤下。" % [String.num(preview.mana_cost), String.num(preview.remaining_magic)]]
			if preview.get("candidates", []).is_empty():
				return [title, "这组还不能出。再点已选牌撤下，检查费用、张数和明暗。" + FACE_RULE]
			return [title, "继续左键选牌，通常一起出两张。右键点手牌翻面，暗置通常不花魔力、不计威力、也不触发牌面效果。"]
		if not actions.get("cards", []).is_empty() or not preview.get("candidates", []).is_empty():
			var moves: Array = actions.get("move_areas", [])
			var lead := "交战时通常不能常规移动。" if moves.is_empty() else "出牌前可移动到%s，括号内为魔力消耗。" % destinations(view, moves, actions.get("move_costs", {}))
			return [MOVE_TITLE, MOVE_ROUTE + "\n" + lead + "左键选牌，通常选两张。" + FACE_RULE + "点右下「出牌」。"]
	if actions.get("can_end", false):
		return ["完成本阶段", "先看有无想发动的能力。操作完点右下「结束阶段」。没有其他操作时游戏会自动推进。"]
	var reason: String = actions.get("end_block_reason", "")
	return ["等待阶段推进", reason if not reason.is_empty() else "准备阶段通常将手牌补到三张。留意局势牌带来的魔力和规则变化。"]
