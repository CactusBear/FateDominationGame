# T1 · 原版四人局逐步对照

[逐步记录](seed-1223.jsonl)采集于 2026-12-23，Godot 4.7.2 stable Windows headless，初采 HEAD `2c8173f`，补采 HEAD `bef0884`，工作区另有未提交的棋盘、教程、AI 卡牌、加载器和服务端修改。仅记录这份工作区的实际运行。两次独立 APPDATA 目录的补采与回注输出逐字节相同，LF 文件 SHA-256 为 `95833fa134e3518876691f37862ad9b0b49531e657fce6088571ac229fa83d14`。引擎提示根证书存储读取失败，未测试网络。

## 输入

沿用[权威模拟入口](../../scripts/net/validation/rule_random_simulation.gd#L50-L86)的建局步骤。等首帧后读取[选人声明](../../data/selection_modes.json)第一项，执行 `GameStart.end_session()`，`RuleRandom.start_seed(1223)`。座位顺序为 0、1、2、3，全部控制者为 0，全部由 AI 决策。选人取 `GameStart.get_masters_can_use()` 和 `get_servants_can_use()`。权威启动保护为 enabled=true、steps=0、seconds=40，独立归档路径 `user://p1.fatesave`，检查初始捕获成功。

驱动参数 `step_interval=0.0`、`ai_fast_mode=true`、`ai_search_budget=16`、`ai_search_timeout_usec=8000`。第 0 步在开局完成后采样。连续 165 次 `authority.step(1.0/60.0)`，每次随后等待一次 `process_frame` 并采样，到 `is_game_over` 即停，无真人命令。

`roster` 固定席位对应的御主和从者。每行 `inputs` 记录该步[权威驱动](../../scripts/net/authority/authority_ai_pump.gd#L7-L48)入口的有序输入，共 170 条，含一次关闭战报确认、165 次 ai_turn 和四次 answer_effect。复跑时在权威对象的 `_run_recorded_driver` 入口逐条比对类型、动作与参数，JSON 解析出的 ai_turn 座位转回整数，再将记录参数传给原实现，终局确认序列用尽。AI 内部仍执行原策略。`effects` 为按出现顺序去重的累计效果名，来自 GameLog 的 effect 记录，终局共 34 个。`winners` 为最近战斗结果的分区胜者表。

补采与回注逐步差异为 0。去掉上述四个补采字段后，与最初独立采集的全部 166 步也一致。这是迁移前对照，后续每次更改仍须另跑并报告首个差异。

## 对照方式

每行是一个 JSON 对象。第一个对象给出完整采样，随后按 `step` 递增，用当行顶层字段整体覆盖前值，缺省键沿用上一行，空数组表示清空。逐步比较合并后的同名字段，忽略对象键顺序。数组保留顺序，牌用 `_name`，同名副本按名称比较。具体范围如下。

- `round`、`phase`、`player`、`end` 和 `revision` 取回合、阶段索引、当前玩家、结束标记和权威修订号。`rng` 取 [随机流快照](../../scripts/match/rule_random.gd#L340)，整数按十进制字符串保存。
- `players` 按座位给出魔力、战果、令咒、顺位、位置、出局与胜利。位置为区域名和从零起的席位序号，空数组表示无位置。
- 座位号前缀的五种牌区为 `deck`、`hand_cards`、`discard`、`played_cards`、`servant_skills`。`events` 与 `situations` 为公共牌库，`active` 是当前局势的单元素数组，四个区名对应各区事件。

两次均得到 0–165 共 166 条记录，终局第 11 回合，座位 0–3 战果依次为 35、10、30、6，0 号位获胜。此记录用于定位首个玩法差异，完整对象引用、内部效果队列、网络传输和图形展示另行验证。
