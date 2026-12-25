# 本地 MCP 差异审阅演示

2026-12-23 · 结论为 **02 通过：Inspector Web 表单已由用户本人完成同意、取消、拒绝三次人工确认**。Inspector Web 中三种操作的工具状态均为 OK，必须检查独立回包。自动化也能完成勾选和提交；能控制客户端、浏览器或 stdin 的代理可以产生同样的回应，服务端无法据此证明真人在场。只有用户本人在 Inspector Web 中操作才作为可信通道；CLI 或不支持可靠确认的客户端必须转交制卡器复审。

## 实测能力

Windows x64，Python 3.12.0 标准库，Node 24.22.1，官方 MCP Inspector 2.20.0，协议 2025-11-25。Inspector 需要 Node ^22.23.4、^24.22.1 或 >=26.12.1。机器默认 Node 24.13.0 低于该要求，实验使用独立运行时。

| 客户端 | 实测操作 | 结果 | 限制 |
|---|---|---|---|
| Web，Chrome 159.0.8154.110 | Playwright 勾选后 Submit、Decline、弹窗 Cancel | 分别回显 `accept`、`decline`、`cancel`，控制台未见错误 | 代理操作，无真人证据 |
| Web，Chrome 159.0.8154.110 | 用户本人操作三次；后台只读查看 History JSON | Run #1 `accept`、Run #2 `cancel`、Run #3 `decline`，均 `isError: false` | 仅人工操作时可信；代理代点不算 |
| CLI | 列工具、空参数调用 | 仅 `review_demo`，无表单能力，返回 `unsupported` 和复审提示 | 调用成功不代表批准 |
| CLI | 传 `confirmed=true` | `invalid_arguments`，工具报错，退出码 1 | 参数被拒，不能批准 |
| 独立 stdio 驱动 | 空环境、1 秒期限、错误 ID、旧回应、数字 1、客户端报错 | 超时、忽略迟到包、`unconfirmed`、`unavailable` | 仅协议级，未测 Web 超时界面 |

服务没有卡库读写接口。所有返回均明确未授权、未写入。转交只展示差异与操作提示，未启动制卡器或传输草稿。演示只依赖 Python 标准库：本机 PATH 无 Godot 命令，清空子进程环境、用绝对路径启动 Python 通过。未在从未安装过 Godot 的干净 Windows 机器或游戏导出包中复测，也未验证其他 AI 客户端的表单能力。

## 人工验收

2026-12-23，用户在本机 Chrome 的 Inspector Web 页面亲自执行，未由代理代点。用户先确认已完成三次操作，随后通过 CUA 后台窗口动作（UIA `Scroll`、`ScrollIntoView`），不发送键鼠、不激活窗口，逐条读取 Inspector 的 History JSON：

| 本地时间 | 运行 | 客户端用时 | 工具回包正文末尾 | `isError` | 截图 |
|---|---|---|---|---|---|
| 15:06:47 | Run #1 | 2.55 s | `回应：accept。未授权，未写入。` | `false` | [manual-accept.webp](../.scratch/ai-card-authoring/evidence-02/manual-accept.webp) |
| 15:07:01 | Run #2 | 4.78 s | `回应：cancel。未授权，未写入。` | `false` | [manual-cancel.webp](../.scratch/ai-card-authoring/evidence-02/manual-cancel.webp) |
| 15:07:06 | Run #3 | 1.18 s | `回应：decline。未授权，未写入。` | `false` | [manual-decline.webp](../.scratch/ai-card-authoring/evidence-02/manual-decline.webp) |

三次均为真实 Inspector Web 表单产生的 `elicitation/create` 回应；每次 `tools/call` 的工具状态显示 OK，不能单独作为批准证据，上表核对的是实际回包。演示关闭后截图中的本地令牌失效；截图仅在本地留档，不含卡库或正式凭据。

## 复现

在仓库根目录使用满足版本要求的 Node 和 Python。首次 npx 需要能访问 npm。只在本机使用 Inspector，保留默认身份校验，不分享启动链接。

```powershell
npx --yes @modelcontextprotocol/inspector@2.20.0 --web python -I -B tools/ai_card/review_probe.py
```

1. 打开终端给出的本地地址，拨动 python 连接开关。查看 Protocol 中的 INITIALIZE 和 TOOLS/LIST。选择 Tools → review_demo → Execute Tool。
2. 核对弹窗中的虚构攻击牌「试鸣」、目标目录、版本、费用 2 → 3、图片 old.png → new.png、警告和未验证项。分别重新发起三次，勾选后 Submit、直接 Decline、弹窗内 Cancel。核对 Results 的实际回应。每次默认 45 秒。完成后 Ctrl+C 关闭 Inspector。
3. 在另一终端运行以下命令。第二条应以退出码 1 结束。

```powershell
npx --yes @modelcontextprotocol/inspector@2.20.0 --cli --method tools/call --tool-name review_demo python -I -B tools/ai_card/review_probe.py
npx --yes @modelcontextprotocol/inspector@2.20.0 --cli --method tools/call --tool-name review_demo --tool-arg confirmed=true python -I -B tools/ai_card/review_probe.py
```

4. 单独运行 `python -I -B tools/ai_card/review_probe.py --timeout 1`，逐行输入下列消息，保持 stdin 打开。应先收到 `elicitation/create`，约一秒后收到 `timeout` 和复审提示。stdout 每行均为 JSON，版本和回应日志只在 stderr。

```jsonl
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{"elicitation":{"form":{}}},"clientInfo":{"name":"manual","version":"1"}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"review_demo","arguments":{}}}
```

5. 用新调用 ID 重发最后一行。先发上一次请求的旧 ID 回包，再以本轮服务端请求 ID 回送 `{"jsonrpc":"2.0","id":"替换为本轮ID","result":{"action":"accept","content":{"reviewed":1}}}`。手工操作可将时限调至 45 秒。旧包无效，数字 1 应得到 `unconfirmed`。曾复现数字 1 与布尔真相等导致误判，已严格检查类型。另可回送同 ID 的 JSON-RPC 错误验证 `unavailable`。

## 验收边界

自动截图取自布尔类型修正前的 Web 自动化。修正后复跑 CLI 列工具和 stdio 七项，包括三种合法回应、伪造参数、超时、数字类型错误和客户端报错。人工验收使用修正后的演示程序。

02 已验证客户端能展示差异、取得并区分真人同意/取消/拒绝，并在不支持或无法可靠确认时提示转交制卡器。仍未验证：其他 AI 客户端（Claude Code、Codex、DSH 等）是否支持表单及能否防止代理代点；Web 界面上的超时交互（超时仅在协议级验证）；真实卡草案差异和授权绑定（属于 11、12 的范围）。任何工具参数、聊天文字、日志或本演示结果都不能用于正式授权。
