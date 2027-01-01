extends VBoxContainer

const Templates = preload("res://json_maker/ai_prompt_templates.gd")
var _content := {}
var _questions := TextEdit.new()
var answer := TextEdit.new()

func _init() -> void:
	visible = false
	_questions.editable = false
	_questions.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_questions.custom_minimum_size.y = 144
	add_child(_questions)
	answer.placeholder_text = "可以只答一部分，例如「第 2 条只持续本回合，其余按建议来」。"
	answer.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	answer.custom_minimum_size.y = 60
	add_child(answer)

func reset() -> void:
	hide()
	_content = {}
	answer.text = ""

func present(content:Dictionary) -> void:
	_content = content
	_questions.text = Templates.format_clarification(content, "补充回答后，再点「生成提示词」。")
	_questions.scroll_vertical = 0
	show()
	answer.grab_focus.call_deferred()

func merged_request(request:String) -> String:
	return Templates.merge_clarification(request, _content, answer.text)
