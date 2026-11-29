extends RefCounted
## 只清理失效的索引项；实例号复用时保留同号的新记录。
static func collect(binding_index:Dictionary, context_index:Dictionary, issued_index:Dictionary) -> void:
	for key in binding_index.keys():
		if not is_instance_valid(binding_index[key].subject.get_ref()): binding_index.erase(key)
	for key in context_index.keys():
		if not is_instance_valid(context_index[key].handle.get_ref()): context_index.erase(key)
	for key in issued_index.keys():
		if not is_instance_valid(issued_index[key].get_ref()): issued_index.erase(key)
