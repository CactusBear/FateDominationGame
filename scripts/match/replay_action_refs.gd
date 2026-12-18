extends NetIds

## 复用参数格式校验。建立索引时只检查编号覆盖，重试时还要求对象在操作前已经存在。
var mapping:Dictionary
var objects:Variant

func unpack(row:Dictionary, bindings:Variant = null) -> Dictionary:
	if not row.get('archive_refs') is Dictionary: return {'ok':false,'error':'缺少存档对象映射'}
	mapping = row.archive_refs
	objects = bindings
	error = ''
	var args = decode(row.get('args'))
	if error.is_empty() and not args is Array: error = '动作参数必须是数组'
	return {'ok':error.is_empty(),'error':error,'args':args}

func object_for(id:int):
	var key = mapping.get(id)
	if id<=0 or not key is int or key<=0:
		error = '动作参数缺少存档对象编号'
		return null
	if objects == null: return key
	var obj = objects.get(key)
	if not obj is Object or not is_instance_valid(obj):
		error = '操作前未找到存档对象 %d' % key
		return null
	return obj
