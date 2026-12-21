extends BaseObject
class_name  BaseMaster

func clone_data(context):
	var cloned = BaseMaster.new(_name, get_shown_name(), _header_img, _master_card_img, _command_spell_img)
	copy_clone_fields(cloned, context)
	cloned._card_back_img = _card_back_img
	cloned.set_effects(context.copy_effects(_effects, cloned))
	cloned._specials = context.copy_specials(_specials, cloned)
	cloned._upgrade_skill = context.copy(_upgrade_skill)
	cloned._other_things = context.copy(_other_things)
	for item in cloned._upgrade_skill + cloned._other_things:
		if item is Object and item.has_method("set_from"):
			item.set_from(cloned)
	var orig_buffs:Array = _specials.get("BUFFS", []) if _specials is Dictionary else []
	var cloned_buffs:Array = cloned._specials.get("BUFFS", []) if cloned._specials is Dictionary else []
	CloneContext.rebind_related_buffs(cloned._upgrade_skill, orig_buffs, cloned_buffs)
	CloneContext.rebind_related_buffs(cloned._other_things, orig_buffs, cloned_buffs)
	return cloned

var _header_img:String
var _master_card_img:String
var _command_spell_img:String
#卡背图。为空时用通用卡背
var _card_back_img:String = ""
var _effects:Array
var _specials:Dictionary
var _upgrade_skill:Array
#不能归类为技能/攻击/buff的御主附带物件(如宝石卡)，放other_master_things
var _other_things:Array




func _init(master_name:String, shown_master_name:String, header_img:String, master_card_img:String, command_spell_img:String, register_object:bool = true):
	_name = master_name
	_shown_name = shown_master_name
	_header_img = header_img
	_master_card_img = master_card_img
	_command_spell_img = command_spell_img
	_effects = []
	_specials = {}
	_upgrade_skill = []
	_other_things = []
	
	if register_object:
		super.add_object()
	


func set_effects(effects:Array):
	var before = _effects
	_effects = effects
	ReplayChanges.track(self, "BaseMaster._effects", before, effects, "array")
