extends BaseObject
class_name BaseBuff

func clone_data(context):
	var cloned = BaseBuff.new(_name, _buff_img)
	copy_clone_fields(cloned, context)
	cloned._is_active = _is_active
	cloned._related_effect_names = _related_effect_names.duplicate()
	cloned.set_buff_level(context.copy(_buff_level))
	cloned.set_effects(context.copy_effects(_effects, cloned))
	return cloned

var _buff_img:String
var _buff_level:BaseNumber
var _effects:Array#[BaseEffect]
# 说明中需展示的持有者效果名；只存引用键，不复制规则或文案。
var _related_effect_names:Array = []
var _is_active:bool
var _self_vars:Array


func _init(buff_name:String, buff_img:String, register_object:bool = true):
	_name = buff_name
	_buff_img = buff_img
	_buff_level = BaseNumber.new(1)
	_effects = []
	_is_active = true
	if register_object:
		super.add_object()


func add_buff_effect(_effect:BaseEffect):
	_effects.append(_effect)
	ReplayChanges.track_container(_effects)

func set_effects(effects:Array):
	var before = _effects
	_effects = effects
	ReplayChanges.track(self, "BaseBuff._effects", before, effects, "array")


func set_active(T_or_F:bool):
	var before:bool = _is_active
	_is_active = T_or_F
	ReplayChanges.track(self, "BaseBuff._is_active", before, T_or_F)

func set_buff_level(level:BaseNumber):
	var before:BaseNumber = _buff_level
	_buff_level = level
	ReplayChanges.track(self, "BaseBuff._buff_level", before, level)
