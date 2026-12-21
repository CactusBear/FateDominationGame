class_name GlobalUiSfxBinder
extends Node

## 全局 UI 按钮与演出场景自动音效绑定器（挂载在 SfxManager 下，零业务耦合）。
## 职责：
## 1. 监听 SceneTree.node_added，为全项目 BaseButton 自动挂接语义化点击音效（支持 meta 覆写或禁用）；
## 2. 自动识别开场跃迁、圆弧选御主、从者召唤、等待大厅、3D 掷骰决序与战板暂停菜单，零侵入连接表现信号；
## 3. 进入战板（非回放模式）时自动敲响圣杯战争开幕钟声（SEL-04），并向 PauseMenu 零增容注入「音频设置」入口。

const META_BOUND_VIEW := &"_sfx_view_bound"
const META_SFX_ID := &"sfx_id"
const META_SFX_DISABLED := &"sfx_disabled"

const OPENING_WARP_SCRIPT := "res://scripts/main_menu/opening_warp.gd"
const MASTER_SELECT_SCRIPT := "res://scripts/selection/visual/master_select_view.gd"
const SERVANT_SUMMON_SCRIPT := "res://scripts/selection/visual/servant_summon_view.gd"
const SUMMON_WAITING_SCRIPT := "res://scripts/selection/visual/summon_waiting_view.gd"
const DICE_ORDER_SCRIPT := "res://scripts/selection/visual/dice_order_view.gd"
const DICE_ACTOR_SCRIPT := "res://scripts/selection/visual/dice_actor.gd"
const BATTLE_BOARD_SCRIPT := "res://scripts/game_scene/battle_board_v2.gd"
const BattleSfxBridgeScript := preload("res://scripts/audio/battle_sfx_bridge.gd")

const CANCEL_NAME_TOKENS := [
	"cancel", "close", "back", "quit", "exit", "reject", "discard", "leave", "dismiss", "btnno",
]
const CANCEL_TEXT_TOKENS := [
	"取消", "返回", "关闭", "退出", "拒绝", "作废", "不保存", "离开",
]
const CONFIRM_NAME_TOKENS := [
	"confirm", "start", "proceed", "resume", "accept", "agree", "btnyes", "enterbattle",
]
const CONFIRM_TEXT_TOKENS := [
	"确认", "开始游戏", "进入战局", "继续", "同意", "保存并退出", "完成",
]

var _sfx: Node = null
var _tree_connected := false
var _last_war_bell_board_id := 0


func bind_manager(manager: Node) -> void:
	_sfx = manager
	process_mode = Node.PROCESS_MODE_ALWAYS
	if is_inside_tree():
		_attach_tree()


func _enter_tree() -> void:
	if _sfx != null:
		_attach_tree()


func _exit_tree() -> void:
	var tree := get_tree()
	if _tree_connected and tree != null and tree.node_added.is_connected(_on_node_added):
		tree.node_added.disconnect(_on_node_added)
	_tree_connected = false


func _attach_tree() -> void:
	var tree := get_tree()
	if tree == null or _tree_connected:
		return
	tree.node_added.connect(_on_node_added)
	_tree_connected = true
	_scan_subtree(tree.root)


func _scan_subtree(node: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	_inspect_node(node)
	for child in node.get_children():
		_scan_subtree(child)


func _on_node_added(node: Node) -> void:
	_inspect_node(node)


func _inspect_node(node: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node is BaseButton:
		_bind_button(node as BaseButton)
	# 识别战板暂停菜单（零增容注入「音频设置」按钮，不修改 battle_board_v2.gd）。
	if node.name == &"PauseMenu" and node is Control:
		var parent := node.get_parent()
		if parent != null and parent.name == &"ModalLayer":
			call_deferred("_inject_pause_menu_audio", node)
	var script_res = node.get_script()
	if script_res is Script:
		var path := str((script_res as Script).resource_path)
		if not path.is_empty():
			_bind_scripted_view(node, path)


func _inject_pause_menu_audio(pause_menu: Node) -> void:
	if is_instance_valid(pause_menu) and pause_menu is Control:
		AudioSettingsDialog.attach_to_pause_menu(pause_menu as Control)


# ---------------- 全局按钮语义音效 ----------------

func _bind_button(button: BaseButton) -> void:
	for connection in button.pressed.get_connections():
		var callback: Callable = connection["callable"]
		if callback.get_object() == self and callback.get_method() == &"_on_button_pressed":
			return
	button.pressed.connect(_on_button_pressed.bind(weakref(button)))


func _on_button_pressed(btn_ref: WeakRef) -> void:
	var btn := btn_ref.get_ref() as BaseButton
	if btn == null or not is_instance_valid(btn):
		return
	if bool(btn.get_meta(META_SFX_DISABLED, false)):
		return
	var explicit := str(btn.get_meta(META_SFX_ID, ""))
	if explicit == "none":
		return
	if not explicit.is_empty():
		_play(explicit)
		return
	var sfx_id := classify_button_sfx(btn)
	if not sfx_id.is_empty():
		_play(sfx_id)


static func classify_button_sfx(button: BaseButton) -> String:
	if button == null:
		return ""
	if button is OptionButton or button is CheckBox or button is CheckButton:
		return SfxIds.UI_CONFIRM_SFX
	var low_name := str(button.name).to_lower()
	var text := ""
	if button is Button:
		text = (button as Button).text.strip_edges()
	var low_text := text.to_lower()

	for tok in CANCEL_NAME_TOKENS:
		if low_name.contains(tok):
			return SfxIds.UI_BACK_SFX
	for tok in CANCEL_TEXT_TOKENS:
		if text.contains(tok) or low_text.contains(tok):
			return SfxIds.UI_BACK_SFX

	for tok in CONFIRM_NAME_TOKENS:
		if low_name.contains(tok):
			return SfxIds.UI_CONFIRM_SFX
	for tok in CONFIRM_TEXT_TOKENS:
		if text.contains(tok):
			return SfxIds.UI_CONFIRM_SFX

	return SfxIds.UI_CONFIRM_SFX


# ---------------- 演出场景零侵入绑定 ----------------

func _bind_scripted_view(node: Node, script_path: String) -> void:
	if node.has_meta(META_BOUND_VIEW):
		return
	match script_path:
		OPENING_WARP_SCRIPT:
			node.set_meta(META_BOUND_VIEW, true)
			if node.has_signal("feedback_started"):
				node.connect("feedback_started", _on_opening_feedback)
			if node.has_signal("warp_started"):
				node.connect("warp_started", _on_opening_warp_started)
		MASTER_SELECT_SCRIPT:
			node.set_meta(META_BOUND_VIEW, true)
			if node.has_signal("master_selection_rejected"):
				node.connect("master_selection_rejected", _on_master_rejected)
		SERVANT_SUMMON_SCRIPT:
			node.set_meta(META_BOUND_VIEW, true)
			if node.has_signal("summoning_started"):
				node.connect("summoning_started", _on_summon_started)
			call_deferred("_mute_summon_button", node)
		SUMMON_WAITING_SCRIPT:
			node.set_meta(META_BOUND_VIEW, true)
			if node.has_signal("player_arrived_visual"):
				node.connect("player_arrived_visual", _on_waiting_player_arrived)
		DICE_ORDER_SCRIPT:
			node.set_meta(META_BOUND_VIEW, true)
			if node.has_signal("turn_order_decided"):
				node.connect("turn_order_decided", _on_turn_order_decided)
		DICE_ACTOR_SCRIPT:
			node.set_meta(META_BOUND_VIEW, true)
			if node.has_signal("table_impacted"):
				node.connect("table_impacted", _on_dice_table_impacted)
		BATTLE_BOARD_SCRIPT:
			node.set_meta(META_BOUND_VIEW, true)
			call_deferred("_on_battle_board_entered", node)


func _on_opening_feedback() -> void:
	_play(SfxIds.UI_CONFIRM_SFX)


func _on_opening_warp_started() -> void:
	_play(SfxIds.OPENING_WARP)


func _on_master_rejected(_master_id: String) -> void:
	_play(SfxIds.UI_ERROR_WARN)


func _mute_summon_button(summon_view: Node) -> void:
	if not is_instance_valid(summon_view):
		return
	var btn := summon_view.get_node_or_null("SummonButton") as BaseButton
	if btn != null:
		btn.set_meta(META_SFX_ID, "none")


func _on_summon_started() -> void:
	_play(SfxIds.SERVANT_SUMMON)


func _on_waiting_player_arrived(_player_id: Variant) -> void:
	_play(SfxIds.UI_NOTIFY)


func _on_turn_order_decided(_order: Array) -> void:
	_play(SfxIds.UI_NOTIFY)


func _on_dice_table_impacted(_player_id: int, impact_strength: float, bounce_index: int) -> void:
	var strength := clampf(impact_strength, 0.15, 1.0)
	if bounce_index <= 0:
		var vol_db := lerpf(-4.0, 0.5, strength)
		_play(SfxIds.DICE_HIT_HEAVY, {"volume_db": vol_db})
	else:
		# 后续弹跳逐步减弱并微抬音高，还原树脂骰子轻跳滚停质感。
		var decay_db := -2.5 * float(mini(bounce_index, 4)) + lerpf(-3.0, 0.0, strength)
		var pitch := clampf(1.0 + 0.04 * float(mini(bounce_index, 4)), 0.92, 1.22)
		_play(SfxIds.DICE_BOUNCE, {"volume_db": decay_db, "pitch_scale": pitch})


func _on_battle_board_entered(board: Node) -> void:
	if not is_instance_valid(board) or not board.is_inside_tree():
		return
	if board is Control:
		BattleSfxBridgeScript.attach(board as Control, _sfx)
	var iid := board.get_instance_id()
	if iid == _last_war_bell_board_id:
		return
	var session = board.get("network_session")
	var is_replay: bool = session != null and session.get("read_only_replay") == true
	if is_replay:
		return
	_last_war_bell_board_id = iid
	_play(SfxIds.WAR_BELL)


func _play(sfx_id: String, overrides: Dictionary = {}) -> void:
	if _sfx != null and is_instance_valid(_sfx) and _sfx.has_method("play"):
		_sfx.call("play", sfx_id, overrides)
