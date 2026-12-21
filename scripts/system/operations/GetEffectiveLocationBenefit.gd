class_name GetEffectiveLocationBenefit
extends RefCounted

#查玩家此刻真正享有的地利。基础规则：部署到地利位置、且在结算时仍位于该位置，
#获得等同该位置标注地利数的合计威力。所有例外与修正都由这里统一处理：
#  ① 战区级例外（"此战场的各地利位置不提供地利"）按战区上的 no_location_benefit 效果名查询；
#  ② 只有"部署"到该位置的玩家才算，部署之后移动（或经效果搬运）到同一位置的不算；
# ③ 席位取当前值，合并玩家额外地利后，按加法、乘法、设值应用玩家和事件修正。
#    远隔操作等玩家修正不改动席位，也不会转移给后续占位者。
#部署事实查本回合的部署日志，不给玩家加"是否部署"的状态字段。
#界面显示合计威力与战力结算共用它，避免两边各判一套导致"界面显示有地利、结算却不给"。
func exec(player_id:int = -1) -> int:

	var id = EffectManager.resolve_player_id(player_id)
	var player_data:Dictionary = GameDataManager.get_player_data_readonly(id)
	var loc = player_data.get("location")
	if loc == null:
		return 0
	var area := loc.get_from() as BaseMapArea
	var seat_blocked:bool = area != null and MapAreaHasEffect.new().exec(area, NoLocationBenefitEffect.EFFECT_NAME)
	#同一主战区中，成员占席与本回合部署事实共同确认席位地利资格；
	#战区 no_location_benefit 与非部署进场仅使战场席位地利为 0，不影响玩家级非战场来源地利（GLOSSARY.md / FAQ.md）。
	var benefit := 0
	if not seat_blocked:
		var seats: Array = area._locations if area != null else [loc]
		for seat in seats:
			if !seat._players.has(id) or !_deployed_here(id, seat):
				continue
			benefit += current_benefit(seat)
	var bonus = player_data.get("location_benefit_bonus")
	benefit += int(bonus.number) if bonus is BaseNumber else 0
	return preload("res://scripts/system/power_modifiers.gd").terrain(id, benefit)


#某席位此刻的地利数：效果改过就用改后的值，没改过就是印刷值。
#单独抽出来供界面与其它查询复用，避免各处自己判断该读哪个字段
static func current_benefit(loc) -> int:
	if loc == null:
		return 0
	var area:BaseMapArea = loc.get_from() as BaseMapArea
	if MapAreaHasEffect.new().exec(area, NoLocationBenefitEffect.EFFECT_NAME):
		return 0
	var current = loc._benefit
	if current is BaseNumber:
		return int(current.number)
	var printed = loc._printed_benefit
	if printed is BaseNumber:
		return int(printed.number)
	return 0


#本回合该玩家是否通过部署进入该位置，且之后未曾发生非部署移动或离场（GameLog.query 返回时间正序，倒序从新到旧扫描）。
func _deployed_here(player_id:int, loc) -> bool:
	if loc == null:
		return false
	# Deploy 内部先由 SetLocation 写一条 move 再写一条 deploy；倒序从新到旧扫描：
	# 兼容多席位连续部署（如双占两处地利），跳过每条 deploy 紧邻的内部配对 move；
	# 遇到任意未配对的 move 或 leave_board 即判已移离失去地利。
	var logs:Array = GameLog.query({"actor": player_id}, 0)
	var skip_deploy_move := false
	for i in range(logs.size() - 1, -1, -1):
		var entry:Dictionary = logs[i]
		var t:String = str(entry.get("type", ""))
		if t == "deploy":
			if entry.get("object") == loc:
				return true
			skip_deploy_move = true
		elif t == "move":
			if skip_deploy_move:
				skip_deploy_move = false
				continue
			return false
		elif t == "leave_board":
			return false
	return false
