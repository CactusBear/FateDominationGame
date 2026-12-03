extends Control

# 只负责把一次性召唤动画衔接到待机呼吸循环，光效曲线仍由场景 AnimationPlayer 声明。
func _on_opening_animation_finished(animation_name: StringName) -> void:
	if animation_name == &"summon":
		$Opening.play(&"idle")
