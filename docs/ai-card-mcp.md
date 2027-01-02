# 用本地 MCP 制作卡牌与定义草稿

服务使用 stdio。Python 负责协议和时间限制，每次引擎检查或提交均使用独立的 Godot 进程。草稿保存在本机，游戏继续读取原生 JSON。普通客户端将发布请求转交制卡器。只有本人独占的 Inspector Web 会话可按下文显式启用人工发布。网页 AI 用户可直接参阅[制卡指南](ai-card-authoring.md)。

## 启动

准备 Python 3.12，只需标准库。使用 Windows 客户端包时，打开制卡器的 MCP 面板，复制配置到支持 stdio 的客户端。服务脚本位于游戏目录的 `tools/ai_card/mcp_server.py`，`--godot` 指向同一包的 `FateDomination.exe`。移动游戏目录后请重新复制配置。

使用源码时，先用 Godot 4.7 导入项目。Windows 推荐使用 Godot 的控制台可执行文件。将下面示例中的三个路径改为本机的绝对路径，再把配置加入支持 stdio 的客户端。

```json
{
  "mcpServers": {
    "card-authoring": {
      "command": "D:/miniconda3/python.exe",
      "args": [
        "-I", "-B",
        "E:/Projects/Godot/FateDominationGame-master/tools/ai_card/mcp_server.py",
        "--godot", "D:/Godot4/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64_console.exe"
      ]
    }
  }
}
```

正常使用时省略 `--draft-root`，制卡器与服务共用 `user://ai_card_authoring/drafts`。`--draft-root` 只改变草稿目录，**不会隔离卡库**。演练时另加 `--isolated`，先将项目的 `data` 复制到 `user://ai_card_authoring/sandbox/data`。不要用目录联接。客户端调用期限需大于引擎期限，默认引擎期限为 45 秒，启动参数 `--timeout` 可调整到 300 秒以内。

## 制作并修复草稿

1. 调用 `capabilities`，保存 `versions.rules`、`versions.library` 和 `protocol_version`。检查 `library_mode` 为 `isolated`（隔离）或 `live`（正式）。`client_form` 仅表示客户端声明支持表单，`publish` 表示本次连接可以请求本人确认。工具参数不能授予写入权限。
2. 用 `query_rules` 指定 `kind`，子牌还要带 `host`。例如从者技能使用 `skill` 和 `servant`。`position` 可取 `funcs`、`option`、`requirement` 或适用的 `power_query`。用 `operation` 查询精确签名。历史示例只供参考，`unknown` 表示资料不足。`list_cards` 和操作列表用 `offset`、`limit` 翻页，每次最多 50 项，直到 `next_offset` 为 null。
3. 新建时参考模板补齐 `content.card`，子牌需随完整宿主提交。修改时先用 `list_cards` 选中宿主，再用 `read_card` 读取 `id`、`version` 和原始结构，核对数组顺序后填写 `base.path`。修改第三张技能的示例如下。替换尖括号字段，按当前实际结构核对目标字段存在。首次保存使用未占用的草稿标识。

```json
{
  "input": {
    "draft_id": "skill-edit-001",
    "protocol_version": "ai-card-draft/v1",
    "rules": "<rules>",
    "library": "<library>",
    "kind": "editable_draft",
    "card_kind": "skill",
    "host": "servant",
    "mode": "modify",
    "request": "只修改第三张技能的显示名称",
    "base": {"id": "<id>", "version": "<version>", "path": ["specials", "SKILLS", 2]},
    "content": {"changes": [{"path": ["shown_skill_name"], "value": "联调技能"}]},
    "resources": [],
    "assumptions": [],
    "scenarios": ["确认技能列表仍按原顺序显示"]
  }
}
```

4. 将上面的对象作为 `submit_draft` 的参数。更新时在 `input` 同级附 `expected_revision`，值取最近读到的 `draft.revision`。`validation_failed` 可能已经保存了待修稿，先读回版本。保留原始需求、无关字段和效果数字下标。按 `diagnostics` 中的路径、预期值和建议修复，再用 `validate_draft` 和 `preview_draft` 传 `{"draft_id":"skill-edit-001"}`。查看 `preview.changes`、`preview.images` 和 `stages`，`not_run` 表示尚未执行，`unknown` 仍需核实。
5. 收到 `repair: stop` 时交还草稿和诊断。遇到待澄清或能力缺口，分别使用 `clarification` 或 `capability_gap`，不要删去无法表达的部分。正式写入必须经人工审阅。

## 独立定义

`query_rules` 传 `{"kind":"map"}` 可获取地图的 `guide`、`template`、子项样例 `items` 和可引用内容 `references`。有向路线的 `from` 和 `to` 填战区 id。可选的 `background_img` 和 `board_img` 分别控制全屏背景和版图，填 `references.images` 中相对于 `maps/` 的路径，空串恢复该层默认图。旧地图可直接补写这两个字段。

规则集传 `{"kind":"ruleset"}`。`phases` 定义阶段，`phase_flow.entry` 指向 `phase_flow.nodes` 中的入口。按 `references.operations` 和 `references.targets` 选择流程操作与目标，核对 `references.time_points`、`references.climax` 和对应地图的 `references.areas`。例如 `{"changes":[{"path":["route_max_steps"],"value":4}]}` 只调整路线步数上限。

对局模式传 `{"kind":"game_mode"}`。`map`、`ruleset`、`selection`、`card_pool` 分别填写 `references.maps`、`references.rulesets`、`references.selections`、`references.card_pools` 中的 id。核对所选地图的 `references.areas`、规则集和 `area_roles`，确保战区引用有效。新建的地图或规则集需先发布，再查询模式资料。

沿用上面的草稿协议，`card_kind` 填定义类型，`host` 填空字符串，`resources` 填空数组。新建用 `create`，省略 `base`，将完整定义放入 `content.card`。修改或另存先按类型调用 `list_cards`，再用 `read_card` 获取原件。`base.id` 使用返回的文件标识，`base.version` 使用原件版本，`base.path` 填 `[]`。定义内的 `card.id` 用于内容引用，和文件标识用途不同。

`modify` 保持定义 id，`save_as` 必须改成新 id。例如另存地图时可用下面的 `content`，保留所有其他字段。提交、预览、拒绝及确认发布与卡牌使用相同的工具。发布后再次调用 `capabilities`，用新版本制作下一份草稿。

```json
{"changes":[{"path":["id"],"value":"harbor_copy"},{"path":["name"],"value":"港湾副本"}]}
```

## 人工审阅草稿

调用 `request_review` 时只传 `{"draft_id":"skill-edit-001"}`。默认返回 `review_in_editor`，请在制卡器中打开对应草稿并审阅。服务不会自动打开制卡器或搬运草稿。若指定了 `--draft-root`，制卡器默认目录可能不同。转交前必须确认双方共用同一草稿目录，并核对草稿标识和版本，切勿直接同意另一目录中的同名草稿。客户端不支持表单、身份不符或表单报错时也按此处理。`review_draft` 仅供服务内部复核使用。

只有本人独占本机 Inspector Web、浏览器和服务输入时，才在启动命令中加入 `--trust-inspector-web`。请勿写进通用 AI 客户端配置或交给代理代点。服务会核对客户端声明的名称 `mcp-inspector` 和表单能力，但能控制客户端或 stdin 的程序也能模拟应答。仅凭回包无法证明真人在场。

使用 Node 24.22.1 和 Inspector 2.20.0 在本机复验时，替换下列两个路径，指定隔离的草稿目录，保留 Inspector 默认的本地身份校验。不要分享终端中的启动链接。

```powershell
npx --yes @modelcontextprotocol/inspector@2.20.0 --web python -I -B tools/ai_card/mcp_server.py --godot "D:/Godot4/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64_console.exe" --draft-root "D:/Temp/ai-card-review" --isolated --trust-inspector-web --review-timeout 120
```

1. 连接后调用 `capabilities`，确认 `inspector_review` 和 `publish` 为 true，`library_mode` 为 `isolated`。准备一份已通过实际加载核对的草稿。调用 `request_review`，检查模式、目录、宿主、基准、字段及图片差异、诊断和未验证场景。内容不完整时请取消。
2. 分别发起独立请求，亲自执行 Decline、Cancel 和勾选「我已审阅并同意」后 Submit。在 Results 或 History 查看回包正文，依次应为 `declined`、`cancelled`、`review_consumed`。同意后会重新读取同一草稿并核对指纹。指纹有变化时返回 `review_changed`，复核失败时返回具体原因。成功只表示本次授权已经核对并消费，没有写入，也不返回可重复使用的凭据。
3. 等待表单时可从另一个会话修改隔离草稿再同意，确认原请求失效。将 `--review-timeout` 调成 1 秒并保持表单不操作，应得到 `review_timeout`。该期限只用于等待表单回应，默认 45 秒，允许 1 到 300 秒。检查和复核各自使用 `--timeout`。客户端调用期限应大于两次引擎期限与表单期限之和。
4. 每个 stdio 会话同时只能处理一份审阅。期间其他工具调用返回 `review_busy`。取消原工具调用会作废审阅，正在运行的只读引擎检查结束后才能开始下一次。过期、重复和其他会话的回应均无效。工具参数中的 `confirmed` 会被拒绝，未勾选或用数字替代布尔真会得到 `unconfirmed`。

## 发布和查结果

`request_review` 只演练。要写入，使用 `request_publish`，参数仍为 `{"draft_id":"skill-edit-001"}`。确认弹窗开头的卡库和变更，记下请求号。只有针对该次请求的同意才会触发锁内复验。`published` 表示写入和回读成功。发生超时或连接中断，用相同卡库的 `publish_result` 传 `{"request_id":"刚才的请求号"}` 查询，重启后仍可查。不要再点发布碰碰运气。

正式使用时移除 `--isolated`，重新从正式库获取版本并创建草稿。若不能确保只有本人控制表单，请省略 `--trust-inspector-web`，转到制卡器审阅。`recovery_conflict` 时停止发布，按[恢复说明](ai-card-authoring.md#发布中断后)核对备份。

### 自动化验证记录

2026-12-23，Windows、Python 3.12、Godot 4.7.2。独立 stdio 驱动配合引擎替身通过 13 组检查，覆盖信任开关、客户端能力、并发、取消、超时、拒绝、伪造与重复回应、检查失败及指纹变化。另用真实引擎和空临时草稿目录，按上面的示例修改阿尔托莉雅·潘德拉贡第三张技能的显示名，使用 1 秒表单期限分别自动回送拒绝和即时同意，得到 `declined` 和 `review_consumed`，原卡回读一致。自动回包只验证协议，真人审阅须按上面的步骤另验。

## 排查

- `stale_environment` 或 `stale_base` 时重新查询资料并对照当前原卡，不要只替换版本号。`stale_revision` 时从 `validate_draft` 取回最新版再合并本地修改。
- `timeout` 时先读回，避免重放已经生效的保存。`write_conflict` 表示保存锁不可用，先确认是否仍有进程在写。不要强删活跃锁。
- `engine_error` 时检查 Godot 可执行文件及项目导入状态，查看 stderr 中的脚本加载错误。客户端的 stdout 仅供 JSON-RPC 使用。
- 传输每行至多 1 MiB，消息嵌套深度至多 40。草稿另受 `capabilities` 返回的大小和深度限制。超限时改为精确的局部修改。
- 服务只接受查询得到的卡牌标识。图片来源必须经本地登记，不要把磁盘路径、脚本或确认字段写入工具参数。
