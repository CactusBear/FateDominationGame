# 用本地 MCP 制作卡牌草稿

服务使用 stdio。Python 负责协议和时间限制，每次查询、提交或预览都会在项目目录启动独立的 Godot 进程。草稿保存在本机，游戏继续读取原生 JSON。本阶段没有正式发布工具。

## 启动

准备 Python 3.12 和已经用 Godot 4.7 导入过的项目。Windows 推荐使用 Godot 的控制台可执行文件。将下面示例中的三个路径改为本机的绝对路径，再把配置加入支持 stdio 的客户端。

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

正常使用时省略 `--draft-root`，制卡器与服务共用 `user://ai_card_authoring/drafts`。验收时在启动配置中追加 `--draft-root` 和一个独立的可写空目录。不要选择正式卡库、共享目录或映射到其他数据的目录。客户端调用期限需大于引擎期限，默认引擎期限为 45 秒，启动参数 `--timeout` 可调整到 300 秒以内。

## 制作并修复草稿

1. 调用 `capabilities`，保存 `versions.rules`、`versions.library` 和 `protocol_version`。`client_form` 仅表示客户端声明支持表单。当前 `publish` 为 false，工具参数不能授予写入权限。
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

## 排查

- `stale_environment` 或 `stale_base` 时重新查询资料并对照当前原卡，不要只替换版本号。`stale_revision` 时从 `validate_draft` 取回最新版再合并本地修改。
- `timeout` 时先读回，避免重放已经生效的保存。`write_conflict` 表示保存锁不可用，先确认是否仍有进程在写。不要强删活跃锁。
- `engine_error` 时检查 Godot 可执行文件及项目导入状态，查看 stderr 中的脚本加载错误。客户端的 stdout 仅供 JSON-RPC 使用。
- 传输每行至多 1 MiB，消息嵌套深度至多 40。草稿另受 `capabilities` 返回的大小和深度限制。超限时改为精确的局部修改。
- 服务只接受查询得到的卡牌标识。图片来源必须经本地登记，不要把磁盘路径、脚本或确认字段写入工具参数。
