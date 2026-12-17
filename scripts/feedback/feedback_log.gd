extends Logger

var lines:Array[String] = []
var mutex := Mutex.new()
var host_port := RegEx.create_from_string('(?i)[a-z0-9-]+[.](?!(?:gd|cpp|cs|h|tscn):)[a-z]{2,}:\\d+')
var sensitive := RegEx.create_from_string('(?i)bearer|@|房间码|短码|passphrase|api.?key|token|cookie|authorization|secret|password|credential|ticket|identity|private.?key|savedkeys|configkeys|invite|口令|密码|邀请码|凭据|[a-z]:[\\\\/]|[/\\\\](users|home)[/\\\\]|(?:[0-9]{1,3}\\.){3}[0-9]{1,3}|https?://|[0-9a-f]{32,}|(?:[0-9a-f]{0,4}:){3,}|\\{.*:')

func _log_message(message:String, error:bool) -> void:
	append_line('stderr' if error else 'stdout', message)

func _log_error(function:String, file:String, line:int, code:String, rationale:String, _notify:bool, kind:int, traces:Array) -> void:
	var text := '%s:%d %s %s %s' % [file.get_file(),line,function,code,rationale]
	for trace in traces:
		for i in mini(trace.get_frame_count(),12):
			text += ' <- %s:%d %s' % [trace.get_frame_file(i).get_file(),trace.get_frame_line(i),trace.get_frame_function(i)]
	append_line('error/%d' % kind,text)

func append_line(level:String, text:String) -> void:
	mutex.lock()
	var omit := text.length() > 2048 or sensitive.search(text) != null or host_port.search(text) != null or text.contains('::') or text.contains('://') or text.to_lower().contains('session_id')
	lines.append('%d [%s] %s' % [Time.get_ticks_msec(),level,'[已过滤敏感日志]' if omit else text.strip_edges()])
	if lines.size() > 400: lines.pop_front()
	mutex.unlock()

func snapshot() -> String:
	mutex.lock()
	var copy := lines.duplicate()
	mutex.unlock()
	return '\n'.join(copy)
