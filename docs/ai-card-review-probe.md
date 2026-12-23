# 本地 MCP 差异审阅演示

2026-12-23 · 结论为 **表单可用，可信人工确认待验**。Inspector Web 中三种操作的工具状态均为 OK，必须检查独立回包。自动化也能完成勾选和提交。能控制客户端、浏览器或 stdio 的代理可以产生同样的回应，服务端无法据此证明真人在场。当前只能转交制卡器复审。

## 实测能力

Windows x64，Python 3.12.0 标准库，Node 24.22.1，官方 MCP Inspector 2.20.0，协议 2025-11-25。Inspector 需要 Node ^22.23.4、^24.22.1 或 >=26.12.1。机器默认 Node 24.13.0 低于该要求，实验使用独立运行时。

| 客户端 | 实测操作 | 结果 | 限制 |
|---|---|---|---|
| Web，Chrome 159.0.8154.110 | Playwright 勾选后 Submit、Decline、弹窗 Cancel | 分别回显 `accept`、`decline`、`cancel`，控制台未见错误 | 代理操作，无真人证据 |
| CLI | 列工具、空参数调用 | 仅 `review_demo`，无表单能力，返回 `unsupported` 和复审提示 | 调用成功不代表批准 |
| CLI | 传 `confirmed=true` | `invalid_arguments`，工具报错，退出码 1 | 参数被拒，不能批准 |
| 独立 stdio 驱动 | 空环境、1 秒期限、错误 ID、旧回应、数字 1、客户端报错 | 超时、忽略迟到包、`unconfirmed`、`unavailable` | 仅协议级，未测 Web 超时界面 |

服务没有卡库读写接口。所有返回均明确未授权、未写入。转交只展示差异与操作提示，未启动制卡器或传输草稿。演示与 Godot 无依赖，清空子进程环境、用绝对路径启动 Python 通过。未在卸载编辑器的机器或游戏导出包中测试，也未验证其他 AI 客户端。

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

截图取自布尔类型修正前的 Web 自动化。修正后复跑 CLI 列工具和 stdio 七项，包括三种合法回应、伪造参数、超时、数字类型错误和客户端报错。未重新点击 Web。后续需在代理无法代操作的通道中，由本人核对同一份差异并分别同意和拒绝，记录客户端配置、操作人与结果。任何工具参数、聊天文字、日志或本演示结果都不能用于正式授权。
