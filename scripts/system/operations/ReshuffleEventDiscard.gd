class_name ReshuffleEventDiscard
extends RefCounted

#规则：事件牌堆抽空时，把事件弃牌堆洗混重组成新的事件牌堆。
#单一职责：只负责把 MapData.event_discard 重洗回 MapData.event_deck，不负责抽牌；
#可供 AddEventFromDeck 与未来任何需要重洗事件弃牌堆的效果独立调用。
#牌堆还有牌或事件弃牌堆也为空时返回 false（未发生洗牌）。
func exec(context:SessionContext = null):
	var captured:Dictionary = DrawCardFromPlDeckToHand.capture_source(context)
	if not captured.ok:
		return captured
	context = captured.context
	var deck:Array = MapData.event_deck
	var discard:Array = MapData.event_discard
	if not deck.is_empty() or discard.is_empty():
		return false
	var shuffle := ShuffleArray.new()
	if not shuffle.can_shuffle():
		return DrawCardFromPlDeckToHand.rejection(context, &"unknown_random_stream")
	var rebuilt:Dictionary = _rebuild_clean_events(discard, context)
	if not rebuilt.get("ok", false):
		return rebuilt
	var fresh_events:Array = rebuilt.object
	if shuffle.exec(fresh_events) == null:
		return DrawCardFromPlDeckToHand.rejection(context, &"unknown_random_stream")
	var checked:Dictionary = DrawCardFromPlDeckToHand.source_status(context)
	if not checked.ok:
		return checked
	if not is_same(deck, MapData.event_deck) or not is_same(discard, MapData.event_discard):
		return DrawCardFromPlDeckToHand.rejection(context, &"unbound_origin")
	var count:int = fresh_events.size()
	var old_events:Array = discard.duplicate()
	# 原子提交：全部构建与洗牌完成后再改容器，先摘后删避免弃牌堆旧对象泄漏。
	deck.append_array(fresh_events)
	discard.clear()
	SetLocation.ReplayChanges.track_container(deck)
	SetLocation.ReplayChanges.track_container(discard)
	for old_event in old_events:
		if old_event is BaseObject:
			old_event.del()
	GameLog.record("reshuffle_event_discard", -1, -1, "", null, ["reshuffle_event_discard"], {"count": count})
	var logged:Dictionary = DrawCardFromPlDeckToHand.source_status(context)
	if not logged.ok:
		return logged
	EffectManager.push_message("事件牌堆已抽空，事件弃牌堆 %d 张洗混作为新牌堆" % count)
	var returned:Dictionary = DrawCardFromPlDeckToHand.source_status(context)
	if not returned.ok:
		return returned
	if not is_same(deck, MapData.event_deck) or not is_same(discard, MapData.event_discard):
		return DrawCardFromPlDeckToHand.rejection(context, &"unbound_origin")
	return true


# 弃牌堆旧实例保留过上一轮的 _trigger_player_id、REGISTRATION_SUBJECT_META、旧战场 from 及可能的战果修改；
# 标准事件从模板库按印刷基线克隆干净本局实例，动态生成的自定义事件回退克隆自身并清空归属与暗置标记。
static func _rebuild_clean_events(discard:Array, context:SessionContext) -> Dictionary:
	var templates_by_name:Dictionary = {}
	for tpl in LoadEvent.events:
		if tpl is BaseEvent and not templates_by_name.has(tpl._name):
			templates_by_name[tpl._name] = tpl
	var fresh:Array = []
	var matched_templates:Array = []
	var custom_cards:Array = []
	for card in discard:
		if not (card is BaseEvent):
			continue
		if templates_by_name.has(card._name):
			matched_templates.append(templates_by_name[card._name])
		else:
			custom_cards.append(card)
	if not matched_templates.is_empty():
		var copied_tpl:Dictionary = MapData.copy_event_templates(matched_templates, context)
		if not copied_tpl.get("ok", false):
			return copied_tpl
		fresh.append_array(copied_tpl.object)
	for custom_card in custom_cards:
		var copied_custom:Dictionary = CloneContext.new().copy_result(custom_card, context)
		if not copied_custom.get("ok", false):
			return copied_custom
		var cloned:BaseEvent = copied_custom.object as BaseEvent
		if cloned != null:
			cloned.from = null
			cloned.set_concealed(false)
			fresh.append(cloned)
	return {"ok": true, "object": fresh, "context": context, "reason": &"current"}
