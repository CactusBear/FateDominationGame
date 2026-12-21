extends BaseObject
class_name BaseCard

func clone_data(context:CloneContext):
	if not context.is_copying():
		return context.copy(self)
	if context.prepare_card(self) == null:
		return null
	var cloned = BaseCard.new()
	copy_clone_fields(cloned, context)
	return context.finish_card(self, cloned)


func copy_clone_fields(cloned, context) -> void:
	super.copy_clone_fields(cloned, context)
	cloned._card_img = _card_img
	cloned._card_back_img = _card_back_img
	cloned._attributes = context.copy_value(_attributes)
	cloned._relate_buff = _relate_buff
	cloned._is_concealed = false
	#曾暴露随牌复制，不是重置：复制出来的同一张牌仍是公开过的
	cloned._is_revealed = _is_revealed
	cloned._keywords = context.copy_value(_keywords)
	cloned._initial_zone = _initial_zone
	cloned._initial_count = _initial_count
	cloned.set_effects(context.copy_effects(_effects, cloned))
	#附属牌是独立的卡对象，随宿主复制时各复制一份；双面数据是纯字典，按值复制
	cloned._attached_cards = context.copy(_attached_cards)
	cloned._faces = context.copy_value(_faces)
	cloned._face_index = _face_index
	cloned._text_disabled = _text_disabled



var _card_img:String
#卡背图。JSON里card_back_img为空时，用data/card_backs里的通用卡背
var _card_back_img:String = ""
var _effects:Array#[BaseEffect]
#属性。属性主要出现在攻击卡上，但事件、目标等非手牌卡也可能带有属性，所以放在卡牌基类上
var _attributes:Array#[String]
#明置/暗置状态。手牌以外，新都的暗置事件牌等也要能翻面，所以放在卡牌基类上。
#手牌暗置时不计入合计威力、也不消耗魔力(伊莉雅斯菲尔暗置检查等效果依赖此字段)，
#翻面统一走SetCardConcealed，不要在效果里手动加减威力
var _is_concealed:bool = false
#曾暴露：规则要求向他人展示过这张牌（明置打出、主动发动即明置、隐藏牌的纯被动先展示）。
#一旦 true 永不复位，随复制/存档/录像带着。只在"规则要求展示"的入口置真，
#不放 set_concealed：开局技能区、回合末回技能区、关闭离场、事件翻面都会程序性设明置，那不算暴露。
var _is_revealed:bool = false
#这张卡展示的是哪个buff的状态(御主物品卡：黑泥、宝石、天之衣等)。没有对应buff时为空。
#物品卡和buff是两个独立对象，这里存引用而不是拷状态——buff的激活状态会变，
#渲染时要读的是它此刻的值(未激活的卡面要盖深红遮罩)。对应关系写在JSON的relate_buff里
var _relate_buff
#这张卡带的词条(如真名解放)。词条是"一类牌共有的规则行为"，
#由卡自己在JSON里显式声明词条名，引擎按词条名执行对应规则——
#不去扫卡面文案里的【xx】字样(文案是给人看的，措辞一变行为就跟着错)，
#也不在每张带词条的牌里把同一段规则复制一遍。
#未识别的词条不做任何事，只当说明用，加新词条不必改老数据
var _keywords:Array = []
#开局放置区域由卡牌数据显式声明；空值表示不自动放置。
#当前支持的路径由开局流程白名单解释，未知值不产生行为。
var _initial_zone:String = ""
var _initial_count:int = 1
#附属在这张牌下面的牌（叠放、临摹、酒壶、征服……）。进出用 draw_card_by_card 在数组之间搬运，
#宿主离场时附属牌怎么处理由卡牌效果自己写，引擎不代做
var _attached_cards:Array = []
#双面卡各面的数据：与 JSON 里单张卡同格式的字典数组（卡面字段 + effects）。
#空数组表示单面卡；切换由 flip_card_face 执行，面的顺序由数据声明
var _faces:Array = []
#当前是 _faces 里的第几面
var _face_index:int = 0
#失去文字：为 true 时这张牌的效果全部不结算（封印、覆盖、失去文字），
#恢复时置回 false 即可，效果本身不删
var _text_disabled:bool = false

func has_keyword(keyword:String) -> bool:
	return _keywords.has(keyword)

func edit_card_name(card_name:String):
	_name = card_name

func set_effects(effects:Array):
	var before = _effects
	_effects = effects
	ReplayChanges.track(self, "BaseCard._effects", before, effects, "array")

func set_concealed(T_or_F:bool):
	var before := _is_concealed
	_is_concealed = T_or_F
	ReplayChanges.track(self, "BaseCard._is_concealed", before, _is_concealed, "bool")

#规则要求向他人展示这张牌的**唯一**置真入口。已暴露不再重复记账。
#调用点只有：明置打出（常规/追加）、主动发动（EffectManager 成功分支）、
#对他人隐藏的牌纯被动触发前的展示、真名解放。
func mark_revealed():
	if _is_revealed:
		return
	_is_revealed = true
	ReplayChanges.track(self, "BaseCard._is_revealed", false, true, "bool")

func edit_attribute(add_attributes:Array = [], del_attributes:Array = [], set_attributes:Array = [""]):
	var before := _attributes.duplicate(true)
	if set_attributes != [""]:
		#复制一份，否则后面的增删会改到调用方传进来的数组
		_attributes = set_attributes.duplicate()
	_attributes.append_array(add_attributes)
	for del in del_attributes:
		var i = _attributes.find(del)
		if i != -1:
			_attributes.pop_at(i)
	ReplayChanges.track(self, "BaseCard._attributes", before, _attributes, "array")

func has_attribute(attribute:String) -> bool:
	return _attributes.has(attribute)
