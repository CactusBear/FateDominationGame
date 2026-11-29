extends RefCounted

## Only the trusted host uses identity keys; the UI gets labels and current member numbers.
static func describe(saved:Dictionary, live_members:Dictionary, identities:Dictionary) -> Dictionary:
	var selected := {}
	var rows:Array[String] = []
	var missing:Array[String] = []
	var used := {}
	var by_key := {}
	for member in live_members:
		var row:Dictionary = live_members[member]
		var key:String = identities.get(member, "")
		if key.is_empty() or not row.get("connected",false) or row.get("spectator",true): continue
		by_key[key] = -1 if by_key.has(key) else int(member)
	for seat in saved.bindings:
		var old:int = int(saved.bindings[seat])
		if old == 0:
			selected[str(seat)] = 0
			rows.append("电脑玩家")
			continue
		var original:Dictionary = saved.room.members.get(str(old), {})
		var label:String = str(original.get("name", "")).strip_edges()
		if label.is_empty(): label = "第 %d 位玩家" % (int(seat)+1)
		var key:String = saved.member_identities.get(str(old), "")
		var member:int = by_key.get(key,-1)
		if member <= 0 or used.has(member):
			missing.append(label)
			rows.append(label + "　等待加入")
		else:
			used[member] = true
			selected[str(seat)] = member
			rows.append(label + "　已就位")
	return {"bindings":selected,"rows":rows,"missing":missing,"complete":not selected.is_empty() and missing.is_empty() and selected.size()==saved.bindings.size()}
