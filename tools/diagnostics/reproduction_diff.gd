extends RefCounted

## 两边各自从零分配战板视图编号。忽略通知队列、传输序号和读档新建的战报批次号。
static func capture(reader:MatchReplay) -> Dictionary:
	var views := {}
	for seat in EffectManager.get_player_order_ids():
		var view := MatchViewBuilder.new().build(seat)
		if view.is_empty(): return {}
		view.erase('notifications')
		view.erase('seq')
		view.battle_broadcast.erase('batch_id')
		views[str(seat)] = view
	if views.is_empty(): return {}
	return {'seats':views,'rng':reader.RandomCheckpoint.capture(reader._entropy),
		'broadcast_required':GameProgress.battle_broadcast_requires_confirm,
		'facts':GameLog.query({},null,-1).size(), 'pending':EffectManager.archive_pending_description().get('kind','')}

static func summary(state:Dictionary) -> Dictionary:
	var first:Dictionary = state.seats.values()[0]
	return {'round':first.round,'phase':first.phase,'player':first.current_player,'game_over':first.game_over,
		'facts':state.facts,'seats':state.seats.keys(),'pending':state.pending}

static func compare(expected:Dictionary, actual:Dictionary) -> Dictionary:
	var output := {'equal':true,'differences':[],'truncated':false,
		'scope':['seat_board_views_without_transport_notifications_or_batch_ids','fact_count','pending_kind','rng','broadcast_required','ai_checkpoint','pending_checkpoint']}
	_walk(expected,actual,'$',output)
	return output

static func _walk(a,b,path:String,output:Dictionary) -> void:
	if output.truncated: return
	if a is Dictionary and b is Dictionary:
		var keys:Dictionary = a.duplicate()
		keys.merge(b)
		for key in keys:
			var child := path+'.'+str(key)
			if a.has(key) and b.has(key): _walk(a[key],b[key],child,output)
			else: _difference(child,a.get(key,'<missing>'),b.get(key,'<missing>'),output)
	elif a is Array and b is Array:
		if a.size()!=b.size(): _difference(path+'.length',a.size(),b.size(),output)
		for i in mini(a.size(),b.size()): _walk(a[i],b[i],path+'[%d]'%i,output)
	elif typeof(a)!=typeof(b) or a!=b: _difference(path,a,b,output)

static func _difference(path:String,a,b,output:Dictionary) -> void:
	output.equal = false
	if output.differences.size()>=64:
		output.truncated = true
		return
	output.differences.append({'path':path,'expected':str(a).left(256),'actual':str(b).left(256)})
