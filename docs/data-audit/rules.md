# 对局规则数据化审计

按新局调用链静态核对。下表列出当前执行结果和可复用入口，末列是建议验收场景，未运行对局。

**应分开配置三件事**。默认[总回合数为 11](../../scripts/system/global/game_progress.gd#L7)，[第 8、9、10 回合末按战果保留 4、3、2 人](../../scripts/system/global/game_progress.gd#L27)，[高潮属性](../../scripts/system/global/game_progress.gd#L604)则取局势池的[第 9](../../data/situations/origin/night_of_fate/night_of_fate.json#L10)、[第 10](../../data/situations/origin/gate_of_hell/gate_of_hell.json#L10)、[第 11](../../data/situations/origin/heavens_feel/heavens_feel.json#L10)回合。[视图](../../scripts/match/view_builder.gd#L129)展示局势日程，[AI 估值](../../scripts/system/ai/bot_tactical_evaluator.gd#L19)还合并淘汰日程和末段估计，不能用估值反推规则。

## 开局与回合牌库

| 环节 | 实际执行、默认值与复用点 | 建议验收 |
|---|---|---|
| 建局 | [GameStart](../../scripts/main_menu/game_start.gd#L30)入口缺省 `[0,1]`，未传顺序时沿用名单，继承已声明随机流。[重建玩家](../../scripts/system/global/game_data.gd#L235)后写入[顺位与角色](../../scripts/main_menu/game_start.gd#L63)。模板为[魔力 4、战果 0、生命 1](../../scripts/system/global/game_data.gd#L74)、[令咒 3/3](../../scripts/system/global/game_data.gd#L115)，[技能区魔力门槛 8、魔力上限 12、手牌上限 3](../../scripts/system/global/game_data.gd#L10)，后两项可[按玩家覆盖](../../scripts/system/global/game_data.gd#L166)。 | 传入逆序名单及单人手牌上限，核对顺位和首轮补牌。 |
| 发牌 | [御主先发](../../scripts/main_menu/game_start.gd#L100)，按[初始数量与三个游戏外区域](../../scripts/system/global/master_manager.gd#L116)分发。随后[重建事件、局势，再逐人发从者牌](../../scripts/system/global/game_progress_flow.gd#L22)。[攻击洗入 deck，技能不洗进 servant_skills](../../scripts/system/global/game_progress.gd#L32)，两项均不强制暗置。[重发](../../scripts/system/global/game_progress.gd#L403)先退旧从者牌，克隆、洗牌、写区并注册效果。 | 同种子核对牌序，换从者只影响当事人。 |
| 首轮与续轮 | 可选[初始捕获在 GAME_START 前](../../scripts/system/global/game_progress_flow.gd#L58)，[等待选择后只开一次回合](../../scripts/system/global/game_progress_flow.gd#L85)。[轮初](../../scripts/system/global/game_progress_flow.gd#L106)逐人清临时地点并派重置时点，进入 DAY，按序补手、激活局势、派 DAY_START、放事件。[补手](../../scripts/system/operations/RefillHand.gd#L51)达标即停，牌库空则洗弃牌。 | 开局挂起再答复，检查无重复补牌。超上限不弃牌。 |
| 局势 | [加载器](../../scripts/system/global/load_situation.gd#L47)按 `is_climax` 分池，同轮高潮键后写覆盖。[普通池](../../scripts/system/map_data.gd#L279)洗后仅当超过 2 张才去前 2 张。[抽取](../../scripts/system/global/situation_resolver.gd#L86)优先指定轮高潮，否则取普通堆首，空堆无局势。[激活可取消](../../scripts/system/global/situation_resolver.gd#L21)，取消进弃牌区，轮次仍算高潮。 | 普通池分别放 2、3 张，应保留 2、1 张。取消高潮后检查玩家窗口。 |
| 事件 | [开局克隆洗牌](../../scripts/system/map_data.gd#L245)，按[深山町明、新都暗](../../scripts/system/global/game_progress.gd#L36)的计划[每项放 1 张](../../scripts/system/global/event_resolver.gd#L41)。[耗尽时洗弃牌，双空停止](../../scripts/system/operations/AddEventFromDeck.gd#L45)。[行动阶段开始前](../../scripts/system/global/game_progress.gd#L636)按[计划区域翻暗牌](../../scripts/system/global/event_resolver.gd#L61)。 | 改暗置区后验证翻牌目标和时序，跳过行动时不触发该入口。 |

## 阶段、行动与战斗

| 环节 | 实际执行、默认值与复用点 | 建议验收 |
|---|---|---|
| 阶段分派 | [阶段表](../../scripts/system/global/game_progress.gd#L40)依次为 `prepare → outpost → action → battle`，各含 start/mid/end。[全局开始](../../scripts/system/global/game_progress.gd#L647)后[逐人派发](../../scripts/system/global/game_progress.gd#L819)，跳过出局者。[phase_as](../../scripts/system/global/game_progress.gd#L208)替换个人有效阶段，实际阶段名仍控制翻牌和[战斗收尾](../../scripts/system/global/game_progress_flow.gd#L233)。[整阶段跳过](../../scripts/system/global/game_progress.gd#L576)只记事实，跳战斗清旧战报。 | 个人视为行动不重复全局翻牌。全跳直达轮末，跳战斗后平分不得沿用旧结果。 |
| 行动完成 | [统一检查](../../scripts/system/global/game_progress.gd#L913)前哨须有地点，行动查要求和常规出牌。[令咒要求](../../scripts/system/action_rules.gd#L43)无可用令咒时放行，未知要求也放行。常规[最低、上限均 2](../../scripts/system/global/game_data.gd#L120)，[按可支付组合下调最低数](../../scripts/system/regular_play_queries.gd#L161)。[需争胜区域](../../scripts/system/regular_play_rules.gd#L77)有可行明置组合时要求明置，否则[允许暗置兜底](../../scripts/system/regular_play_queries.gd#L205)。[无合法追加时可结束](../../scripts/system/regular_play.gd#L268)。 | 无牌、仅暗牌、追加牌可明置、令咒被禁分别核对。仅有地点不应产生[部署事实对应的时点](../../scripts/system/global/game_progress.gd#L848)。 |
| 胜者 | [按地点对象归区，先锁定各区胜者再发分](../../scripts/system/global/battle_resolver.gd#L85)。[排除效果、losers_only、replace、add](../../scripts/system/global/battle_resolver_ops.gd#L14)可改比较名单或胜者，默认取总威力最高者，允许并列。[结算后清所有区改写](../../scripts/system/global/battle_resolver.gd#L139)。 | 两区同时结算，先得分不影响另一区排名加成。无人区改写也应清除。 |
| 战果 | [战区默认分](../../scripts/system/map_data.gd#L14)按[构造参数](../../scripts/system/base_map_area.gd#L77)读取。深山町 2、新都 3，均[需争胜](../../scripts/system/map_data.gd#L175)。[事件分合计，原始在场人数至少 2 才加区域分](../../scripts/system/global/battle_resolver_ops.gd#L62)，[向上取整平分，记给被代表者](../../scripts/system/global/battle_resolver_ops.gd#L94)。[非争胜区仅直接发正分](../../scripts/system/global/battle_resolver.gd#L298)，侦察 2、工房 0。 | 独占只取事件分。两人在场即使一人被排除仍加竞争分。总分 3 两人并列各得 2。 |
| 收尾 | [战后等待并封存](../../scripts/system/global/game_progress_flow.gd#L233)，[按前后差值更新实得](../../scripts/system/global/battle_resolver.gd#L223)，再派玩家和全局结束。若开启[战报确认](../../scripts/system/global/game_progress_flow.gd#L269)则暂停推进。 | 战后选择改分后再确认，检查实得、结束时点和发分各一次。 |

## 轮末、胜利与重置

| 环节 | 实际执行、默认值与复用点 | 建议验收 |
|---|---|---|
| 清场与淘汰 | [轮末](../../scripts/system/global/game_progress_flow.gd#L177)依次离场、清场牌和败北、处理残留与限次牌、还原数值、派 DAY_END，再按淘汰表执行并清新出局者残留。[同分压线全留，非正名额逐人尝试淘汰](../../scripts/system/global/climax_resolver.gd#L14)，[可取消淘汰](../../scripts/system/global/climax_resolver.gd#L46)。 | 第 8 回合末同分跨线，检查存活人数可高于 4。免淘汰者应仍在活跃名单。 |
| 自然终局 | [轮末等于总轮数或活跃人数 ≤1 时判胜，否则轮序变更 −1](../../scripts/system/global/game_progress_flow.gd#L211)。[下轮自增后超限也判胜](../../scripts/system/global/game_progress.gd#L479)。[活跃者胜利覆盖优先，可多人](../../scripts/system/global/victory_resolver.gd#L10)，否则最高战果。并列与[深山町胜者求交](../../scripts/system/global/victory_resolver.gd#L44)，恰一人胜，否则全负。 | 深山町平局但交集唯一仍胜。覆盖多人、无人存活、局中缩短总轮数分别验。 |
| 立即终局 | [EndGame](../../scripts/system/operations/EndGame.gd#L8)过滤未知和重复 ID，未过滤已出局者，直接走[统一写胜者、日志和 GAME_END](../../scripts/system/global/game_progress.gd#L446)。 | 空名单全负，重复结束被拒。与延迟生效的 `victory_override` 分测。 |
| 局间隔离 | [进度清理](../../scripts/system/global/game_progress.gd#L353)清游标、跳阶段、确认与战报，未重建总轮数、淘汰表、阶段表、发牌表或事件计划。[总轮数可原地改写](../../scripts/system/operations/EditTotalRounds.gd#L14)。[释放对象](../../scripts/system/global/game_data.gd#L279)另行断引用并[清牌池](../../scripts/system/global/game_data.gd#L325)。[恢复入口](../../scripts/main_menu/game_start.gd#L158)使用已重建的图，[回放字段清单](../../scripts/match/replay_state_policy.gd#L23)包含上述表。 | 同进程改轮数再开默认局，验证应回 11，当前有串局风险。恢复旧局应保留改值且不重发牌。 |

**仅声明或透传**。[内置效果名表](../../scripts/system/global/rule_conventions.gd#L10)只列约定，新增名称还需对应检查分支。[战斗入口传入 1](../../scripts/system/global/game_progress_flow.gd#L234)，但 [exec_result 的 area_battle_score](../../scripts/system/global/battle_resolver.gd#L53) 未参与[计分](../../scripts/system/global/battle_resolver_ops.gd#L62)。验收时单改该参数不应改变得分。新模式宜在建局时分别实例化规则表，沿用以上执行入口，尤其要核对阶段名、事件区域名与决胜区引用。
