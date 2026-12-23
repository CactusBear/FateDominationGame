# 地图、卡池与视图审计

## 原版可比对的事实

依据 [初始值](../../scripts/system/map_data.gd#L9-L42)、[连接与部署](../../scripts/system/map_data.gd#L153-L209)、[席位构造参数](../../scripts/system/base_location.gd#L65-L80)。原版按表中顺序单向相连。费用取离开的战区，末区没有下一站。席位序号从 0 开始。

|战区|战果 / 离开费用|战斗计分|常规部署|常规移动落点|额外说明|
|---|---|---|---|---|---|
|魔术工房|0 / 1|否|0–3|0–3|魔力 2、1、1、1，来源 workshop。4 号不限人数，仅效果放置|
|深山町|2 / 2|是|0–2|2|地利 3、1、0，2 号不限人数|
|新都|3 / 2|是|0–2|2|地利 3、1、0，2 号不限人数|
|侦察|2 / 0|否|无|0|0 号限一人。1 号不限人数，仅效果放置|

### M1　现有战区加载器不能无损重建基础地图【实测】

复现方法为遍历初始四区，将战果、费用、席位魔力与地利按现有数字格式编码，保留区域部署、连接名、席位容量和移动资格，另外传入 `score_need_win`、`magic_source` 和每席 `can_deploy`。用 JSON 序列化再解析，在独立进程调用 [LoadGame.load_map_areas](../../scripts/system/global/load_game.gd#L444-L445)，按索引比较这三类字段。新增键是探针尝试的输入，现行接口没有承诺支持。

|区域|实际差异|可观察后果|
|---|---|---|
|魔术工房|战斗计分 false → true，来源 workshop → 空，4 号部署 false → true|影响交战判定、来源限制和常规席位候选|
|侦察|战斗计分 false → true，1 号部署 false → true|改变战斗语义。区域仍禁止部署，席位差异暂被遮蔽|
|深山町、新都|上述三类字段一致|不代表所有属性已等价|

[加载器](../../scripts/system/global/load_game_entities.gd#L132-L166)只给区域赋部署资格，席位使用四参数构造。对照[部署与来源检查](../../scripts/system/deploy_rules.gd#L16-L26)、[魔力发放](../../scripts/system/deploy_rules.gd#L75-L84)、[交战](../../scripts/system/operations/IsEngaged.gd#L22)、[战斗结算](../../scripts/system/global/battle_resolver.gd#L128)。[编辑器现有结构](../../json_maker/types.json#L1180-L1250)可用作迁移起点。

另一个实测结果是表中区域数由 4 变 8，调用 [reset_board](../../scripts/system/map_data.gd#L217-L241) 后又变 4。[构造器默认登记到当前地图](../../scripts/system/base_map_area.gd#L77-L88)，这是[动态建区](../../scripts/system/operations/AddMapArea.gd#L11-L29)所需的行为。建议解析和交叉校验时不登记，全部成功后一次安装。保留动态建区的登记行为。重置按本局定义恢复印刷值，清除效果新增区域。验收需覆盖加载失败不污染当前局、换图开第二局、席位反向归属及重放。

### M2　数组顺序和实际路线可能不同【实测结构，未提交移动命令】

调用 `AddMapArea.exec(新区数据, 深山町, 新都)` 后，深山町至新都下标差仍为 1，实测第一跳为新区，第二跳才到新都。重置后第一跳恢复新都。即使只支持单链也需要处理这一点。没有证据表明现有官卡必然触发此情形。

- [选项构造](../../scripts/match/match_seat_query.gd#L145-L148)、[命令分发](../../scripts/match/match_command_dispatcher.gd#L194-L202)、[界面](../../scripts/game_scene/battle_board_v2.gd#L4935-L4938)、[合法性](../../scripts/system/area_action_rules.gd#L96-L114)使用下标或下标差。合法性还单独预检侦察满位。
- [实际移动](../../scripts/system/operations/MoveLocation.gd#L30-L78)沿连接逐段扣减折扣，反向遇多个前驱时跳过该步。工房离开折扣同时出现在[报价](../../scripts/system/operations/MoveLocation.gd#L89-L112)和[预估](../../scripts/system/area_action_rules.gd#L12-L26)。常规付费移动、效果免费移动和直接放置要保留各自语义。
- 建议复用同一条路径查询，按目标身份核对落点和费用。验收含插区、不可达、起终点锁定、途经锁区、普通区满位、额外席位、逐段减免后再扣起点折扣。分支、环路和多前驱如何选路留作范围决策。

### M3　名称参与规则和结果索引【全量 JSON 扫描】

递归解析 data 下 71 份 JSON（69 份卡牌、2 份根配置），只计字符串值精确等于四个中文区名的叶子。19 份共 39 处，深山町 17、新都 13、工房 5、侦察 4。其中按名查询 31、条件比较 5、允许起点 2、禁止目标 1。未把展示文案、图片名、技能名或含 workshop 的效果标识计入。数字为出现次数，不是缺陷数。间接依赖需另查，例如[葛木的工房相关效果](../../data/masters/00007_kuzuki_souichirou/00007_kuzuki_souichirou.json#L120-L217)。

|文件或组别|对应行与用途|
|---|---|
|[令咒](../../data/command_spells/normal_command_spell.json#L83)|83 两个允许起点|
|[间桐慎二](../../data/masters/00003_matou_shinji/00003_matou_shinji.json#L46)|46、1195、1603、1643 深山町，含 3 次条件比较|
|[言峰绮礼](../../data/masters/00006_kotomine_kirei/00006_kotomine_kirei.json#L612)|612、676 侦察|
|[葛木宗一郎](../../data/masters/00007_kuzuki_souichirou/00007_kuzuki_souichirou.json#L280)、[美狄亚](../../data/servants/00005_medea/00005_medea.json#L242)、[库丘林](../../data/servants/00003_cu_chulainn/00003_cu_chulainn.json#L50)|前两者比较工房，后者排除工房|
|[新都](../../data/situations/origin/battle_of_shinto/battle_of_shinto.json#L27)、[深山町](../../data/situations/origin/killer_in_miyama/killer_in_miyama.json#L27)|各第 27 行单区查询|
|[gate_of_hell](../../data/situations/origin/gate_of_hell/gate_of_hell.json#L72)、[heavens_feel](../../data/situations/origin/heavens_feel/heavens_feel.json#L72)|各 72、128、184、308 查询四区|
|[night_of_fate](../../data/situations/origin/night_of_fate/night_of_fate.json#L27)、[turnaround](../../data/situations/origin/turnaround/turnaround.json#L27)|各 27、44 查询深山町和新都|
|[calm_before_storm](../../data/situations/origin/calm_before_storm/calm_before_storm.json#L32)、[curse_of_angra_mainyu](../../data/situations/origin/curse_of_angra_mainyu/curse_of_angra_mainyu.json#L32)、[hope_for_future](../../data/situations/origin/hope_for_future/hope_for_future.json#L32)、[outrage](../../data/situations/origin/outrage/outrage.json#L32)、[perfect_flow](../../data/situations/origin/perfect_flow/perfect_flow.json#L32)、[shadow_of_angra_mainyu](../../data/situations/origin/shadow_of_angra_mainyu/shadow_of_angra_mainyu.json#L32)、[substance_of_angra_mainyu](../../data/situations/origin/substance_of_angra_mainyu/substance_of_angra_mainyu.json#L32)|各 32、48 查询深山町和新都|

全部 13 份局势都命中。[按名查找](../../scripts/system/operations/GetMapAreaByName.gd#L5-L10)、[战斗结果](../../scripts/system/global/battle_resolver_ops.gd#L58-L71)和[终局决胜](../../scripts/system/global/victory_resolver.gd#L44-L53)还共用区名。仅给查找函数加别名，仍会漏掉直接比较和结果字典。建议先确定原版兼容名、稳定 ID 和具体卡的适用范围。缺必要战区时在开始前指出卡和字段，明确替换、禁用或拒绝组合，不自动猜测等价战场。

### M4　视图、机器人与教学【静态追踪】

[卷轴和背景数量](../../scripts/game_scene/battle_board_v2.gd#L1961-L1964)随区域数生成，可复用。[底图与英文名](../../scripts/game_scene/battle_board_v2.gd#L13-L21)按顺序和名字配置。[本地焦点](../../scripts/game_scene/battle_board_v2.gd#L434)和[联网焦点](../../scripts/net/ui/v2_view_presenter.gd#L541)回退到工房。[弃牌构建](../../scripts/match/view_builder.gd#L167-L174)、[镜像校验](../../scripts/match/view_mirror.gd#L254-L255)及[按钮](../../scripts/game_scene/battle_board_v2.gd#L1611)固定三组，单改发送端会与校验不一致。保留三组时新增区域落入其他。

[机器人](../../scripts/system/ai/bot_tactical_evaluator.gd#L177-L189)通过[战场属性](../../scripts/system/regular_play_rules.gd#L77-L81)判断战斗，高潮估计还取总轮数末段。策略权重不应当作玩法常量迁移。[教程](../../scripts/game_scene/tutorial/battle_step_builder.gd#L162-L168)有原版名称分支，属教学适用范围。验收时用调整顺序、无工房和第五区样例检查焦点、弃牌、布局、AI 合法行动和教学提示。
