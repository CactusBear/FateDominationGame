class_name SfxIds
extends RefCounted

## FateDomination 全部 34 项封箱音效的逻辑 ID 常量（与 assets/audio/sfx/sfx_manifest.json 严格一一对应）。
## 业务/表现层统一引用本常量调用 SfxManager.play(...)，不散落音频文件路径。

# 1. 开场与全局 UI（6）
const UI_CONFIRM_HEAVY := "UI-01"
const OPENING_WARP := "UI-02"
const UI_CLICK := "UI-03"
const UI_CANCEL := "UI-04"
const UI_ERROR_WARN := "UI-05"
const UI_NOTIFY := "UI-06"

## 交互语义音效映射：各界面统一引用这里，不直接绑定具体素材 ID。
## 当前约定：确认动作用原返回音，返回/取消动作用原设置按钮点击音。
const UI_CONFIRM_SFX := UI_CANCEL
const UI_BACK_SFX := UI_CLICK

# 2. 选人召唤与掷骰（4）
const SERVANT_SUMMON := "SEL-01"
const DICE_HIT_HEAVY := "SEL-02"
const DICE_BOUNCE := "SEL-03"
const WAR_BELL := "SEL-04"

# 3. 棋盘回合与阶段（5）
const SCROLL_UNROLL := "TRN-01"
const PHASE_CHANGE := "TRN-02"
const YOUR_TURN := "TRN-03"
const PHASE_BATTLE := "TRN-04"
const CLIMAX_START := "TRN-05"

# 4. 卡牌与手牌拟音（6）
const CARD_HOVER_SELECT := "CRD-01"
const CARD_DRAW := "CRD-02"
const CARD_PLAY_SLAM := "CRD-03"
const CARD_SET_HIDDEN := "CRD-04"
const CARD_FLIP := "CRD-05"
const CARD_SHUFFLE := "CRD-06"

# 5. 棋子魔力与状态（4）
const PIECE_DEPLOY := "MAP-01"
const PIECE_MOVE := "MAP-02"
const BUFF_SCORE := "MAP-05"
const DEBUFF_SEAL := "MAP-06"

# 6. 战斗技能与终局（9）
const SKILL_ACTIVATE := "CMB-05"
const EFFECT_COUNTER := "CMB-06"
const TRUE_NAME_REVEAL := "CMB-07"
const COMMAND_SPELL := "CMB-08"
const BATTLE_WIN := "RES-01"
const BATTLE_LOSE_DMG := "RES-02"
const PLAYER_ELIMINATED := "RES-03"
const END_VICTORY := "RES-04"
const END_DEFEAT := "RES-05"


static func all() -> Array[String]:
	return [
		UI_CONFIRM_HEAVY, OPENING_WARP, UI_CLICK, UI_CANCEL, UI_ERROR_WARN, UI_NOTIFY,
		SERVANT_SUMMON, DICE_HIT_HEAVY, DICE_BOUNCE, WAR_BELL,
		SCROLL_UNROLL, PHASE_CHANGE, YOUR_TURN, PHASE_BATTLE, CLIMAX_START,
		CARD_HOVER_SELECT, CARD_DRAW, CARD_PLAY_SLAM, CARD_SET_HIDDEN, CARD_FLIP, CARD_SHUFFLE,
		PIECE_DEPLOY, PIECE_MOVE, BUFF_SCORE, DEBUFF_SEAL,
		SKILL_ACTIVATE, EFFECT_COUNTER, TRUE_NAME_REVEAL, COMMAND_SPELL,
		BATTLE_WIN, BATTLE_LOSE_DMG, PLAYER_ELIMINATED, END_VICTORY, END_DEFEAT,
	]
