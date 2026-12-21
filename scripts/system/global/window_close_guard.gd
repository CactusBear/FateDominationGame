class_name WindowCloseGuard
extends RefCounted

## 窗口关闭拦截引用计数守卫：
## 多个界面（联机大厅、对局保存退出层）都需要关闭 auto_accept_quit。
## 切场景先 add_child(新场景) 后 queue_free(旧场景) 时，若各自保存并还原 _previous_auto_quit，
## 旧场景滞后一帧 _exit_tree 会把 auto_accept_quit 覆写回 true，导致对局点 X 直接退出。
## 改为按持有者实例 ID 计数：只要仍有活跃持有者，就保持 auto_accept_quit = false；全部释放后才恢复 true。

static var _holders: Dictionary = {}

static func acquire(tree: SceneTree, owner: Object) -> void:
	if tree == null or owner == null:
		return
	_prune_dead()
	_holders[owner.get_instance_id()] = true
	tree.auto_accept_quit = false

static func release(tree: SceneTree, owner: Object) -> void:
	if owner != null:
		_holders.erase(owner.get_instance_id())
	_prune_dead()
	if tree != null:
		tree.auto_accept_quit = _holders.is_empty()

static func active_count() -> int:
	_prune_dead()
	return _holders.size()

static func _prune_dead() -> void:
	for id in _holders.keys():
		if instance_from_id(int(id)) == null:
			_holders.erase(id)
