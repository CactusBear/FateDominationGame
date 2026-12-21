extends RefCounted

const Files = preload('feedback_files.gd')
var source:WeakRef
var destination:String
var number:String
var on_change:Callable
var timer:SceneTreeTimer

func start(tree:SceneTree, session, folder:String, id:String, update:Callable) -> void:
	number = id
	destination = folder.path_join('authority.json')
	on_change = update
	source = weakref(session)
	if not session.match_connection_live() and not session.local_solo:
		_finish('disconnected','已断线，未请求权威端')
		return
	_publish('pending','等待权威端')
	# 权威端需读回校验复现副本并写完整快照，长局可能超过 8 秒。
	timer = tree.create_timer(30.0,true,false,true)
	timer.timeout.connect(_timeout)
	session.feedback_result.connect(_result)
	if session.request_feedback(id)!=OK and timer != null: _finish('unavailable','权威端请求未发出')

func _timeout() -> void:
	_finish('timeout','权威端未回执')

func _result(id:String, ok:bool) -> void:
	if id != number: return
	if ok: _finish('saved','权威端已在本机或服务器单独保存')
	else: _finish('failed','权威端采集未完成')

func _finish(code:String, text:String) -> void:
	var session = source.get_ref()
	if session != null and session.feedback_result.is_connected(_result): session.feedback_result.disconnect(_result)
	if timer != null:
		timer.timeout.disconnect(_timeout)
		timer = null
	_publish(code,text)

func _publish(code:String, text:String) -> void:
	var saved := Files.write(destination,JSON.stringify({'id':number,'status':code,'utc':Time.get_datetime_string_from_system(true)}))
	if on_change.is_valid(): on_change.call(number,code,text if saved else text+'（回执写入失败）')
