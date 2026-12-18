extends RefCounted

const Paths = preload('res://server/scripts/recovery_path_safety.gd')
const Files = preload('res://scripts/feedback/feedback_files.gd')
const STALE_MS := 5000
var observed := {}

# 与停服、进程回收分开。只保留同一实例实际写出的最后一份记录。
func poll(rooms:Dictionary) -> void:
	for id in observed.keys():
		if not rooms.has(id): observed.erase(id)
	for room in rooms.values():
		var instance:String = room.instance_id
		if not preload('res://scripts/feedback/feedback_protocol.gd').valid_id(instance): continue
		var directory:String = room.directory.path_join('feedback').path_join(instance)
		var path := directory.path_join('latest.json')
		if not FileAccess.file_exists(path) or not Paths.checked(room.directory,path): continue
		var stamp := FileAccess.get_modified_time(path)
		var entry:Dictionary = observed.get(room.id,{})
		var now := Time.get_ticks_msec()
		if entry.get('instance') != instance or entry.get('stamp') != stamp:
			entry = {'instance':instance,'stamp':stamp,'since':now,'reason':''}
			observed[room.id] = entry
		var reason := 'exited' if room.pid <= 0 else 'stale'
		if reason == entry.reason or (reason == 'stale' and now-entry.since < STALE_MS): continue
		var file := FileAccess.open(path,FileAccess.READ)
		if file == null or file.get_length() > 131072: continue
		var data = JSON.parse_string(file.get_as_text())
		file.close()
		if not data is Dictionary or data.get('instance_id') != instance: continue
		data.observed_utc = Time.get_datetime_string_from_system(true)
		data.reason = reason
		var output := directory.path_join(reason+'.json')
		if Paths.checked(room.directory,output,true) and Files.write(output,JSON.stringify(data)):
			entry.reason = reason
