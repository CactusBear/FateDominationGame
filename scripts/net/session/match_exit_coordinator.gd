extends RefCounted

## 只持运行期投票与保存结果。Session 提供真实成员/控制席；不持有 Session，避免引用环。
const Vote = preload("res://scripts/net/authority/match_exit_vote.gd")
const ArchiveSave = preload("res://scripts/net/authority/match_archive_save.gd")
const DiscardExecutor = preload("res://scripts/net/authority/match_discard_executor.gd")
const DiscardExit = preload("res://scripts/net/session/match_discard_exit.gd")
var vote = Vote.new()
var generation:String = ""
var phase:String = "idle"
## 本次投票的目的：save_exit（保存并退出）或 discard（作废本局存档）；投票/暂停/变更取消两者共用同一套。
var purpose:String = "save_exit"
var _leave_tag := ""
var _leave_owner := -1
var _keep_working_file := false
var _discard_ready:bool = false
var _discard_error:String = ""
var reason:String = ""
var _authority:WeakRef
var _recorder:WeakRef
var _bindings:Dictionary = {}
var _actors:Dictionary = {}
var _save_receipt:Dictionary = {}
var _membership:Dictionary = {}
var _voted_membership:Dictionary = {}

static func handles(kind:String) -> bool:
	return kind in ["match_exit_start", "match_save_start", "local_leave_unsaved", "match_discard_start", "match_exit_answer", "match_exit_cancel"]

func blocked() -> bool:
	return phase in ["pending", "ready", "saving", "saved"]

## 非匿名身份按真实身份合票；匿名房按稳定成员合票，绝不用昵称识别人。
func _current_bindings(s) -> Dictionary:
	var bindings:Dictionary = {}
	var identities:Dictionary = {}
	_actors.clear()
	_membership.clear()
	# 终局改由录像归档和房主回房请求收尾，迟到的保存投票不能再暂停回房。
	if GameProgress.is_game_over: return bindings
	var seats:Array = s.match_authority.controllers.keys()
	# 联机已淘汰者可以回房，不再等其表决。仍控制其他在场座位的成员照常计一人。
	if not s.local_solo:
		seats = seats.filter(func(seat): return not GameData.player_data_library.get(seat, {}).get("is_out", false))
	seats.sort()
	var members:Array = s.room.members.keys()
	members.sort()
	for member in members:
		var row:Dictionary = s.room.members[member]
		if row.get("spectator", false): continue
		var owned:Array = []
		for seat in seats:
			if s.match_authority.controllers[seat] == member and member > 0: owned.append(seat)
		if owned.is_empty(): continue
		var identity:String = s._member_identities.get(member, "")
		_membership[member] = {"identity":identity,"seats":owned.duplicate()}
		var actor:int = int(identities.get(identity, member)) if not identity.is_empty() else int(member)
		if not identity.is_empty(): identities[identity] = actor
		_actors[member] = actor
		if not bindings.has(actor): bindings[actor] = {"identity":identity, "seats":[]}
		bindings[actor].seats.append_array(owned)
	for actor in bindings: bindings[actor].seats.sort()
	return bindings

## 每个请求、发布和帧推进前重核；断线不改变绑定，因此未答者重连仍须回答。
func synchronize(s) -> bool:
	var authority = s.match_authority
	var recorder = authority.recorder
	if not authority.started or recorder == null:
		return false
	_discard_ready = not str(authority.archive_claim.get("identity", "")).is_empty()
	_discard_error = str(authority.archive_claim.get("error", "存档身份未登记")) if not _discard_ready else ""
	if _authority == null or _authority.get_ref() != authority or _recorder == null or _recorder.get_ref() != recorder:
		_authority = weakref(authority)
		_recorder = weakref(recorder)
		generation = Crypto.new().generate_random_bytes(32).hex_encode()
		vote = Vote.new()
		phase = "idle"
		purpose = "save_exit"
		reason = ""
		_save_receipt.clear()
		_bindings = _current_bindings(s)
		authority.set_exit_vote_paused(false)
		return true
	var current:Dictionary = _current_bindings(s)
	# 先让 vote 同步取消，避免成员变化时短路而留下 ready 状态。
	if phase in ["pending", "ready", "saving"] and (not vote.check_bindings(generation, current) or _membership != _voted_membership):
		phase = "cancelled"
		reason = "参与对局的玩家有变化，本次%s投票已取消" % _label()
		_bindings = current
		authority.set_exit_vote_paused(false)
		return true
	_bindings = current
	return false

func receive(s, member:int, kind:String, args:Dictionary) -> Dictionary:
	synchronize(s)
	if s.room.phase != "playing" or not s.match_authority.started or not _actors.has(member):
		return _reject("只有本局玩家可以参与保存退出")
	var actor:int = _actors[member]
	if kind in ["match_exit_start", "match_save_start", "local_leave_unsaved", "match_discard_start"]:
		var leave_tag := ""
		if not args.is_empty():
			if kind != "match_discard_start" or args.size() != 1 or not args.get("leave_tag") is String: return _reject("退出请求参数无效")
			leave_tag = args.leave_tag
			if leave_tag.length() != 32 or not leave_tag.is_valid_hex_number(false): return _reject("退出请求标识无效")
		if not leave_tag.is_empty() and (s.local_solo or GameProgress.is_game_over): return _reject("当前不是进行中的联机局")
		if blocked(): return _reject("已有保存退出投票或保存操作")
		if kind == "local_leave_unsaved" and (not s.local_solo or not s._host or member != s.room.owner or GameProgress.is_game_over):
			return _reject("只有进行中的单机局可不保存离开")
		if kind in ["match_discard_start","local_leave_unsaved"]:
			# 无登记身份只能确认离开并保留文件，仍禁止直接作废。
			if member != s.room.owner: return _reject("只有房主可以发起作废本局")
			if kind == "match_discard_start" and leave_tag.is_empty() and not _discard_ready: return _reject("本局无法作废：" + str(s.match_authority.archive_claim.get("error", "存档身份未登记")))
		if s.match_authority._archive_pulse_running: return _reject("当前动作正在结算，请稍后重试")
		vote = Vote.new()
		if not vote.start(generation, actor, _bindings).get("ok",false): return _reject("无法发起保存退出投票")
		_save_receipt.clear()
		purpose = {"local_leave_unsaved":"leave_unsaved", "match_discard_start":"discard", "match_save_start":"save_continue", "match_exit_start":"save_exit"}[kind]
		_leave_tag = leave_tag
		_keep_working_file = not _discard_ready and (purpose == "leave_unsaved" or not leave_tag.is_empty())
		_leave_owner = member if not leave_tag.is_empty() else -1
		_voted_membership = _membership.duplicate(true)
		reason = ""
	elif kind == "match_exit_answer":
		if args.size() != 2 or not args.get("vote_id") is String or not args.get("agree") is bool:
			return _reject("投票答复参数无效")
		if phase != "pending" or not vote.respond(generation, args.vote_id, actor, args.agree): return _reject("投票已变化或已答复")
		reason = "有人拒绝，已取消" + _label() if not args.agree else ""
	elif kind == "match_exit_cancel":
		if args.size() != 1 or not args.get("vote_id") is String: return _reject("取消投票参数无效")
		if phase not in ["pending", "ready"] or not vote.cancel(generation, args.vote_id, actor): return _reject("投票已变化，不能取消")
		reason = "已取消" + _label()
	else: return _reject("未知保存退出请求")
	phase = vote.status().state
	s.match_authority.set_exit_vote_paused(blocked())
	return {"ok":true,"reason":""}

## ready 与 saving 分帧发布，让客户端先得到遮罩；不使用超时或自动投票。
func advance(s) -> bool:
	if synchronize(s): return true
	if phase == "ready":
		phase = "saving"
		return true
	if phase != "saving": return false
	if s.match_authority._archive_pulse_running: return false
	if purpose == "leave_unsaved":
		if not s.local_solo or not s._host or GameProgress.is_game_over:
			phase = "failed"
			reason = "对局状态已变化，没有删除存档"
			s.match_authority.set_exit_vote_paused(false)
			return true
		var cleanup:Dictionary = _close_unsaved(s.match_authority)
		phase = "idle"
		s.match_authority.set_exit_vote_paused(false)
		DiscardExit.leave(s, cleanup.ok, "已离开，之前的存档保持不变" if cleanup.ok and not _keep_working_file else str(cleanup.reason))
		return false
	if purpose == "discard":
		# 收尾要把房间迁回大厅，须由在线房主执行；房主已离线则取消，不删任何文件、对局继续。
		if not _leave_tag.is_empty() and (s.local_solo or GameProgress.is_game_over or s.room.owner != _leave_owner):
			phase = "failed"
			reason = "对局或房主已变化，没有删除存档"
			s.match_authority.set_exit_vote_paused(false)
			return true
		if not s.room.members.has(s.room.owner) or not s.room.members[s.room.owner].connected:
			phase = "failed"
			reason = "房主已离线，作废已取消，存档保留"
			s.match_authority.set_exit_vote_paused(false)
			return true
		return _discard(s)
	var persist:Callable = s._persist_recovery_state
	# 单机没有外部房间恢复配置：人机座位和随机状态已在同一 fatesave 内。
	if s.local_solo: persist = func() -> bool: return true
	var result:Dictionary = ArchiveSave.save(s.match_authority, persist, true, purpose == "save_continue")
	if not result.ok:
		phase = "failed"
		reason = str(result.get("error", "保存失败，未退出"))
		s.match_authority.set_exit_vote_paused(false)
		return true
	if purpose == "save_continue":
		phase = "retained"
		reason = str(result.notice) if not str(result.notice).is_empty() else "本局已存档，可以继续对局"
		s.match_authority.set_exit_vote_paused(false)
		return true
	_save_receipt = result.duplicate(true)
	phase = "saved"
	reason = "本局已保存，正在确认退出"
	return true

func _close_unsaved(authority) -> Dictionary:
	if not _keep_working_file: return DiscardExecutor.run(authority, true)
	var closed:bool = authority.close_archive()
	return {"ok":closed, "reason":"已不保存离开，工作档保留。" if closed else "未确认记录器关闭，工作档未删除。"}

## 作废：关闭写入并按登记身份删除本局那一个文件，再由会话收尾（结束本局、回执给所有真人）。
## 成败都结束本局（记录器已关闭，对局无法继续录制）；失败原因如实随回执送出，不重试。
## 返回 false：收尾已自行发布，调用方不必再发布。
func _discard(s) -> bool:
	var result:Dictionary = DiscardExecutor.run(s.match_authority) if _leave_tag.is_empty() else _close_unsaved(s.match_authority)
	phase = "idle"
	purpose = "save_exit"
	reason = ""
	s.match_authority.set_exit_vote_paused(false)
	DiscardExit.leave(s, result.ok, str(result.reason), str(vote.status().vote_id), _leave_tag)
	return false

func _label() -> String:
	if purpose == "save_continue": return "存档"
	return "作废本局" if purpose == "discard" else "保存退出"

## can_diagnose 即“请求者是当前房主”：诊断细节与发起作废都只给房主。
func projection(member:int, can_diagnose:bool = false) -> Dictionary:
	var status:Dictionary = vote.status()
	var actor:int = int(_actors.get(member, -1))
	var agreed:Array = status.agreed
	var show_discard:bool = can_diagnose and _actors.has(member)
	var public_reason:String = "保存失败，未退出；详细原因请房主查看，对局继续" if phase == "failed" and purpose in ["save_exit","save_continue"] and not can_diagnose else reason
	return {"state":phase,"vote_id":status.vote_id,"paused":blocked(),"reason":public_reason,
		"can_start":_actors.has(member) and not blocked(), "purpose":purpose, "unsaved_leave":purpose == "discard" and not _leave_tag.is_empty(),
		"show_discard":show_discard, "discard_error":_discard_error if show_discard else "",
		"can_discard":show_discard and _discard_ready and not blocked(),
		"can_leave_unsaved":show_discard and not blocked(),
		"can_answer":phase == "pending" and _actors.has(member) and not agreed.has(actor),
		"can_cancel":phase in ["pending", "ready"] and _actors.has(member),
		"agreed":agreed.size(),"total":_bindings.size(),"saved":phase == "saved"}

func confirmed_save() -> Dictionary:
	return _save_receipt.duplicate(true) if phase == "saved" else {}

static func _reject(text:String) -> Dictionary:
	return {"ok":false,"reason":text}
