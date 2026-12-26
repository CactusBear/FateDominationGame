extends RefCounted

static func add_members(session, state: Dictionary) -> void:
	state.dedicated = session.dedicated
	state.authority_host_mode = session.authority_host_mode
	if not session.feedback_instance.is_empty(): state.feedback_instance = session.feedback_instance
	# 网络字典的键只能为字符串，使用带稳定编号的成员数组。
	var members: Array = []
	for id in state.members:
		var member: Dictionary = state.members[id].duplicate(true)
		member.data_synced = session.member_data_ready(id)
		member.id = id
		members.append(member)
	state.members = members
