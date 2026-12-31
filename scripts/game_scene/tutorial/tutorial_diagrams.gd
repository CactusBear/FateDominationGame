extends RefCounted

## 标注位置相对原卡，实战放大与可选回看共用。回看只举标准牌例，不推断当前局面。
const ATTR := [0.015, 0.015, 0.33, 0.14]
const NAME := [0.01, 0.73, 0.51, 0.07]
const COST := [0.55, 0.73, 0.225, 0.07]
const POWER := [0.775, 0.73, 0.215, 0.07]
const BODY := [0.04, 0.81, 0.92, 0.165]
const CORNER := [0.74, 0.008, 0.25, 0.18]
const GOLD := "f3d594"
const BLUE := "59d5ef"
const GREEN := "6fe09a"
const RED := "ff8a75"
const VIOLET := "c496ff"
const SABER := "res://data/servants/00001_artoria_pendragon/00001_artoria_pendragon_"
const TIE := "并列第一的人中，若恰有一人赢下最后一回合的深山町，那个人夺杯。否则圣杯溢出，全员判负。"
const CUTOFF := "本局规则设有淘汰线时，低于界线的玩家会淘汰，踩线同分的玩家都留下。留意战果榜。"
const SKILL := "从技能区打出牌默认要先有 8 点魔力，牌面或效果可以豁免。例如已有 8 点、出牌预览的两张牌合计花 3 点，提交后剩 5 点。直接发动可用的【被动／阶段】能力只看其条件和费用，纯被动满足条件会自动处理。"
const FACE := "暗置手牌通常不耗魔力，也不计威力或发动效果。" + preload("res://scripts/game_scene/tutorial/first_round.gd").FACE_RULE
const MOVE := "交战时通常不能移走。离开会失去席位地利，移动进入也拿不到地利。"

static func _note(id: int, rect: Array, color: String, side: String, title: String, text: String) -> Dictionary:
	return {"id": str(id), "rect": rect, "color": color, "side": side, "title": title, "text": text}

static func _card(image: String, caption: String, notes: Array) -> Dictionary:
	return {"image": image, "caption": caption, "callouts": notes}

static func _pair(title: String, subtitle: String, cards: Array, tip: String) -> Dictionary:
	return {"layout": "card_anatomy", "badge": "卡面示例", "title": title, "subtitle": subtitle, "cards": cards, "footer_note": tip}

static func review() -> Array:
	return [
		{
			"layout": "diagram_flow", "badge": "回合流程",
			"title": "战场比合计威力，夺杯看累计战果",
			"subtitle": "每个阶段按顺位行动。所有人都完成后，再进入下一个阶段。",
			"flow_steps": [
				{"name": "准备", "color": BLUE, "desc": "手牌通常补到 3 张\n按局势牌回复魔力\n查看公开的事件"},
				{"name": "前哨", "color": GOLD, "desc": "部署御主\n去工房补魔力\n或去战场抢地利"},
				{"name": "行动", "color": GREEN, "desc": "查看新都翻开的事件\n先决定是否移动\n通常同时打出 2 张牌"},
				{"name": "战斗", "color": RED, "desc": "先发动战斗阶段能力\n各战场分别比较威力\n结算战果"},
			],
			"footer_note": "回合末通常弃掉打出的普通攻击牌，技能牌明置回到技能区。残留牌继续生效，不占下回合的常规出牌名额。",
		},
		{
			"layout": "diagram_timeline", "badge": "标准对局",
			"title": "谁能留到最后？", "subtitle": CUTOFF,
			"timeline": [
				{"label": "第 1–7 回合", "tag": "累积战果", "color": BLUE, "desc": "赢得战斗\n或前往侦察"},
				{"label": "第 8 回合末", "tag": "首次淘汰", "color": GOLD, "desc": "看第 4 名战果"},
				{"label": "第 9 回合末", "tag": "高潮回合", "color": GOLD, "desc": "看第 3 名战果"},
				{"label": "第 10 回合末", "tag": "高潮回合", "color": RED, "desc": "看第 2 名战果"},
				{"label": "第 11 回合末", "tag": "决胜", "color": GREEN, "desc": "仍在场的玩家中\n累计战果最高者夺杯"},
			],
			"callouts": [
				{"title": "终局同分", "color": GOLD, "text": TIE},
				{"title": "特殊胜利", "color": VIOLET, "text": "例如第 11 回合，《誓约胜利之剑》处于激活状态时赢得战斗，可凭这张牌的效果获胜。"},
			],
			"footer_note": "例如第 8 回合末，第 4 名和第 5 名都有 12 战果，两人都留下。",
		},
		{
			"layout": "diagram_warnings", "badge": "常见疑问", "title": "确认出牌前，先看费用、朝向和限制",
			"warnings": [
				{"icon": "01", "title": "为什么付得起却打不出？", "color": GREEN, "text": SKILL},
				{"icon": "02", "title": "怎样省魔力？", "color": BLUE, "text": FACE},
				{"icon": "03", "title": "可以换战场吗？", "color": GOLD, "text": MOVE},
				{"icon": "04", "title": "只有我在战场上呢？", "color": RED, "text": "无人交战且未败北时仍算赢，可以拿事件战果，但没有战场奖励战果。"},
				{"icon": "05", "title": "禁令会影响哪些能力？", "color": VIOLET, "text": "普通属性禁令只限制打出。宝具禁止还限制宝具的阶段能力，包括【被动/阶段】能力。"},
				{"icon": "06", "title": "中了【败北】会出局吗？", "color": RED, "text": "它持续到回合末。你不能赢，也不阻碍别人获胜。尚未出牌时不能再出，已打出的牌不受影响。"},
			],
			"footer_note": "效果写着「加入攻击」时，通常无需另付魔力，不占常规出牌名额，也不触发「打出时」的能力。",
		},
		_pair("一张牌要花多少魔力，能提供多少威力？", "看牌名右边的两组数字。绿阵表示费用，剑徽表示基本威力。", [
			_card(SABER + "excalibur.png", "技能牌 · 誓约胜利之剑", [
				_note(1, ATTR, RED, "left", "属性", "这张牌同时有力量和宝具属性。局势或事件可能对它们加成或施加限制。"),
				_note(2, NAME, BLUE, "left", "牌名", "用牌名核对战报和效果指定的目标。"),
				_note(3, BODY, VIOLET, "left", "词条与效果", "触发【真名解放】会公开你的从者总览和技能区全部技能牌。"),
				_note(4, COST, GREEN, "right", "魔力消耗", "这张牌印着 8。整组牌的费用要一起支付。"),
				_note(5, POWER, GOLD, "right", "基本威力", "这张牌的基本威力是 12，之后还要算各种修正。"),
			]),
			_card("res://data/attacks/basic/physical_attack_0_2/physical_attack_0_2.png", "基础攻击牌 · 迫击", [
				_note(6, [0.79, 0.925, 0.185, 0.05], GOLD, "right", "Basic 标记", "这是一张基础攻击牌。明置打出通常花 0 魔力，提供 2 基本威力。"),
			]),
		], "按住 {zoom_key} 划过牌面打开大图，继续按住 {zoom_key}，直接滚轮缩放。移到大图上右键看说明，右键点手牌本身会翻面。"),
		_pair("不打出技能牌，也能发动能力吗？", "先看能力前面有没有【被动】，再看阶段和条件。", [
			_card(SABER + "mana_resistance.png", "对魔力", [
				_note(1, [0.04, 0.812, 0.92, 0.095], VIOLET, "left", "被动/战斗阶段", "满足条件时可从技能区发动，无需打出这张牌，也不受 8 魔力门槛限制。"),
				_note(2, [0.04, 0.910, 0.92, 0.062], BLUE, "right", "战斗阶段", "要让对手的魔术攻击威力变为 0，通常得先明置打出这张牌，再在战斗阶段发动。"),
			]),
			_card(SABER + "wind_barrier.png", "风王结界", [
				_note(3, COST, GREEN, "right", "费用可以变化", "印刷费用为 4。真名隐藏时减 2，通常只需支付 2 点魔力。"),
				_note(4, BODY, GOLD, "left", "战斗阶段", "这项能力针对对手的力量攻击。若这张牌提前关闭，持续的威力修正也会失效。"),
			]),
		], SKILL),
		_pair("同样写着 2，分别代表什么？", "局势影响全局，事件通常只影响所在战场。", [
			_card("res://data/situations/origin/calm_before_storm/calm_before_storm.png", "局势牌 · 暴风雨前的宁静", [
				_note(1, CORNER, GREEN, "left", "全员回复魔力", "翻开时每人回复 2 点魔力，超过上限的部分不保留。"),
				_note(2, BODY, BLUE, "left", "本回合的规则", "这张局势牌让两个战场的迅捷攻击都获得 2 点威力。"),
			]),
			_card("res://data/events/origin/cooperation/cooperation.png", "事件牌 · 协同", [
				_note(3, CORNER, GOLD, "right", "事件战果", "这张事件牌给本战场提供 2 战果。若有多张激活事件牌，战果相加。"),
				_note(4, BODY, RED, "right", "所在战场的效果", "至少有两张激活的攻击，且所有攻击都有一个共同属性时，合计威力 +4。"),
			]),
		], "深山町通常先公开事件。新都的暗置事件到行动阶段开始才翻开。"),
		_pair("令咒该用在哪一步？", "普通令咒在自己的行动阶段使用。每枚只能选一项，用后移出游戏。", [
			_card("res://data/masters/00001_emiya_shirou/00001_emiya_shirou_cd.png", "御主 · 卫宫士郎", [
				_note(1, BODY, GOLD, "left", "御主能力常驻激活", "士郎开局有 2 点魔力，技能区多一张需追加打出的《干将·莫邪》。首次将被淘汰时，他会失去全部魔力并留在场上。"),
			]),
			_card("res://data/command_spells/normal_command_spell.png", "普通令咒", [
				_note(2, [0.04, 0.818, 0.92, 0.034], GREEN, "right", "回复 4 魔力", "例如有 5 点魔力时，补到 9 点就能达到常规技能区门槛。"),
				_note(3, [0.04, 0.854, 0.92, 0.058], RED, "right", "本回合合计威力 +2", "赢得战斗还能额外获得 2 战果。"),
				_note(4, [0.04, 0.916, 0.92, 0.064], BLUE, "right", "无视交战移动", "从深山町或新都移至可选地点，失去原席位地利。"),
			]),
		], "开局通常有 3 枚令咒。结束行动阶段前，先决定这回合要不要用。"),
		{
			"layout": "diagram_board", "badge": "版图与结算", "title": "常规移动路线与威力结算", "subtitle": MOVE,
			"areas": [
				{"name": "魔术工房", "tag": "通常 4 席", "color": BLUE, "desc": "部署时回复魔力\n首席 +2，其余 +1\n不进行战斗"},
				{"name": "深山町", "tag": "交战获胜额外 +2 战果", "color": GOLD, "desc": "通常先公开事件\n地利席 +3、+1\n终局同分看这里"},
				{"name": "新都", "tag": "交战获胜额外 +3 战果", "color": RED, "desc": "暗置事件在行动阶段翻开\n地利席 +3、+1"},
				{"name": "侦察", "tag": "通常 1 席", "color": GREEN, "desc": "不能直接部署\n可通过移动或效果进入\n战斗结算时通常得 2 战果"},
			],
			"power_steps": ["① 修改基本威力", "② 修改单卡威力", "③ 计算地利", "④ 激活的攻击威力加上地利", "⑤ 增减合计威力", "⑥ 将合计威力设为指定值"],
			"footer_note": "例如两张激活的攻击威力是 3 和 4，地利为 1，没有其他修正时合计威力为 8。",
		},
	]
