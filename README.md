# FateDominationGame

Fate 同人桌游 **Fate/Domination** 的电子化实现，基于 **Godot 4.7** 构建。

A digital adaptation of the fan-made board game **Fate/Domination**, built with **Godot 4.7**.

[中文](#中文) | [English](#english)

---

<a id="中文"></a>

## 中文

### 简介

**FateDominationGame** 实现了圣杯战争桌游 *Fate/Domination* 的核心对局流程，包括 11 个回合、每回合的准备 / 前哨 / 行动 / 战斗四个阶段，以及魔术工房、战场、侦察、地利、战果、令咒、真名解放、局势牌与事件牌等规则。在还原桌游规则之外，项目重点围绕**数据化规则引擎**、**联机内容自动同步**与**可恢复的权威对局架构**进行设计，支持单机、局域网直连、房间码 P2P 与专用服务器部署。

### 核心特性

- **数据化卡牌与规则定义**
  从者、御主、攻击牌、技能牌、令咒、事件牌、局势牌，以及地图、规则集、对局模式、选人模式与属性标签均外置为 `data/` 目录下的 JSON 与图片文件。增改卡牌或规则配置无需重新编译或导出程序。

- **基于时点与 Operation 的效果链引擎**
  引擎内置 220 余个单一职责的 `Operation`（覆盖数值运算、逻辑分支、集合筛选、卡牌位移、状态读写与日志检索），并配套分层的时点系统（全局、阶段、`self_` / `others_`、持续窗口、瞬时时点与结算前拦截点）。自定义卡牌通过 JSON 组合监听时点与效果链即可表达复杂规则与例外，无需修改引擎代码。

- **联机内容自动同步**
  房主与客机无需在进房前手动准备相同的卡包。建房或选档恢复时，权威端依据房间内容清单比对各方规则 JSON 与图片资源，客机自动下载缺失或存在差异的文件。权威端在采用外部内容前执行校验与随机模拟预检，存在风险时交由人工确认。

- **内置编辑器与 AI 辅助制卡**
  运行 `res://json_maker/json_maker.tscn` 可视化编辑卡牌、地图、规则集与对局模式。项目同时提供 AI 辅助制卡流程（网页 AI 提示词草稿与本地 stdio MCP 服务）；AI 仅负责生成草稿和诊断问题，所有变更均须经人工审阅差异并确认后才写入内容库。

- **多种联机模式与进程隔离**
  支持单机 AI、局域网直连、房间码 P2P（WebRTC 信令中继，默认 8 位短码）和独立专用服务器。专用服务器采用“网关 + 房间主管 + 每房独立子进程”的三层结构，单个房间异常不影响其余房间，Windows 端提供管理窗口 `FateServer.exe` 与命令行入口 `FateServer.console.exe`。权威端按座位下发观察视图（遮挡他人手牌、暗置牌及未真名解放的从者），并基于本地密钥认证身份识别玩家。

- **增量存档、恢复、录像与步数保护**
  对局以“初始表 + 变更流”的方式边打边存为 `.fatesave`，支持保存后继续（保留副本）与选档恢复。效果在等待玩家选目标期间存档后，恢复即可继续结算且不重复扣费；规则随机流随存档持久化，确保读档后抽牌顺序一致。引擎同时提供出错撤回、防死循环的步数保护暂停（超限时由房主决定继续或跳过并还原），以及终局自动生成的只读录像（`.fatereplay`）。

### 环境要求

- **运行时 / 引擎**：[Godot 4.7](https://godotengine.org/)（Mobile 渲染器，基准视口 `1920×1080`）
- **开发与工具依赖（可选）**：
  - Python 3.12（用于发布打包脚本、提交前文件大小检查钩子及 AI 制卡 MCP 服务）
  - Git LFS（仓库使用 LFS 追踪二进制资源，请勿修改 `core.hooksPath`）

### 快速开始

前往 [GitHub Releases](https://github.com/CactusBear/FateDominationGame/releases) 下载对应平台的发行包，完整解压后直接运行：

- **客户端**：运行 `client/FateDomination.exe`（请勿单独移动 EXE、PCK、`data/` 或原生依赖）。
- **专用服务端（可选）**：运行 `server/FateServer.exe`（管理窗口）或 `server/FateServer.console.exe`（命令行入口）。

### 运行时数据包（`data/`）

`data/` 是独立于程序包（PCK）的运行时内容与规则目录，默认与客户端、服务端可执行文件同级放置；服务端亦可在 [`server/config/server.cfg`](server/config/server.cfg) 中通过 `data_root` 指定其他路径。

目录主要包含：

- **卡牌与美术资源**：`servants/`（从者）、`masters/`（御主）、`attacks/`（攻击牌）、`command_spells/`（令咒）、`events/`（事件牌）、`situations/`（局势牌）、`card_backs/`（卡背）。
- **版图与规则配置**：`maps/`（地图）、`rulesets/`（规则集）、`game_modes/`（对局模式）、`selection_modes.json`（选人模式）及 `tag_list.json`（标签与属性定义）。

将 `data/` 与 PCK 分离后，玩家可直接编辑本地内容；联机建房或选档恢复时，权威端依据该目录生成内容清单并向客机同步所需文件；`json_maker` 编辑器及 AI 辅助制卡流程发布的产物同样写入此处。

### 专用服务端

默认配置文件为 [`server/config/server.cfg`](server/config/server.cfg)。默认监听端口 `24680`，其中专服游戏流量使用 **UDP**，短码信令服务使用同号 **TCP**，默认角色为 `roles = ["game", "relay"]`。

```bat
:: Windows 管理窗口
server\FateServer.exe

:: 命令行模式
server\FateServer.console.exe
:: 指定配置文件启动
server\FateServer.exe --headless -- --server-gateway --config server.cfg
```

端口放行、短码配置、日常运维与排错说明请参阅 [`docs/Windows服务端使用指南.md`](docs/Windows服务端使用指南.md)。

### 自定义内容与制卡工具

在 Godot 中运行 `res://json_maker/json_maker.tscn` 即可打开内置 JSON 编辑器，用于制作与修改从者、御主、攻击牌、技能牌、令咒、事件牌、局势牌，以及地图、规则集和对局模式。

AI 辅助制卡与 MCP 接入文档：

- [`docs/ai-card-authoring.md`](docs/ai-card-authoring.md) — AI 辅助制卡与定义制作指南
- [`docs/ai-card-mcp.md`](docs/ai-card-mcp.md) — 本地 stdio MCP 服务启动与配置

### 目录结构

```text
.
├── assets/          # 场景、贴图、音频与字体等静态资源
├── data/            # 外部运行时卡牌、地图、规则集与对局模式数据
├── docs/            # 设计文档、规则存档、服务端指南、测试说明与 ADR
├── json_maker/      # 内置可视化 JSON 编辑器
├── scripts/         # 游戏核心逻辑
│   ├── match/       # 对局会话、回放与命令分发
│   ├── net/         # 联机层（authority / server / session / transport）
│   ├── system/      # 规则引擎、效果、Operation 与全局管理器
│   ├── game_scene/  # 对局界面交互
│   ├── main_menu/   # 主菜单与大厅
│   ├── ai_card/     # AI 制卡草稿与校验流程
│   ├── audio/       # BGM 与音效管理
│   └── ui/          # 通用 UI 组件
├── server/          # 专用服务端入口、配置、WinForms 管理窗口源码与原生扩展
├── tools/           # 发布打包链、文件大小检查钩子与 MCP 服务脚本
├── addons/          # 第三方插件与原生扩展
├── GLOSSARY.md      # 项目统一术语表
└── AGENTS.md        # 协作开发规范与工程约束
```

### 文档索引

- [`GLOSSARY.md`](GLOSSARY.md) — 领域术语定义（对局、出牌、效果、联机、存档、回滚等）
- [`docs/rules/详细规则.md`](docs/rules/详细规则.md) / [`docs/rules/FAQ.md`](docs/rules/FAQ.md) — 桌游规则主参考存档
- [`docs/human-test-quickstart.md`](docs/human-test-quickstart.md) — 真人测试包启动、同机双开与已知限制
- [`docs/Windows服务端使用指南.md`](docs/Windows服务端使用指南.md) — Windows 服务端配置与运维指南
- [`docs/ai-card-authoring.md`](docs/ai-card-authoring.md) / [`docs/ai-card-mcp.md`](docs/ai-card-mcp.md) — AI 辅助制卡与 MCP 接入文档
- [`docs/adr/`](docs/adr/) — 架构决策记录（ADR）
- [`tools/release/README.md`](tools/release/README.md) — 显式发行角色契约与打包说明

### 贡献规范

提交代码前请阅读 [`AGENTS.md`](AGENTS.md) 与 [`GLOSSARY.md`](GLOSSARY.md)。仓库启用了文件大小预提交钩子（`tools/hooks/check_file_size.py`），可执行以下命令检查超限文件：

```bash
python tools/hooks/check_file_size.py --list-all
```

### 规则参考与许可声明

- 本项目为 *Fate/Domination* 的非营利同人电子化实现。桌游规则参考来源：
  - [圣杯战争桌游详细规则（Bilibili）](https://bili2233.cn/C2nNjCu)
  - [圣杯战争桌游 FAQ（Bilibili）](https://bili2233.cn/Nc9U009)
  - [Fate/Domination Wiki](https://fatedomination.fandom.com/wiki/Fate/Domination_Wiki)
- 第三方插件与原生依赖的许可协议见对应目录（如 `godot-ai-LICENSE.txt`、`addons/godot-git-plugin/LICENSE`）。

---

<a id="english"></a>

## English

### Overview

**FateDominationGame** is a Godot 4.7 digital adaptation of the fan-made board game *Fate/Domination*. It implements the core 11-turn ruleset (Preparation, Outpost, Action, and Combat phases, Workshops, Battlefields, Recon, territorial advantage, Victory Points, Command Spells, True Name Release, Situations, and Events). Beyond faithfully adapting the board game, the codebase centers on a data-driven rules engine, automatic multiplayer content synchronization, and recoverable authoritative sessions across solo, LAN, room-code P2P, and dedicated server deployments.

### Key Features

- **Data-Driven Cards and Rules**
  Servants, Masters, Attacks, Skills, Command Spells, Events, Situations, maps, rulesets, game modes, selection modes, and tag/attribute definitions are stored as external JSON and image files under `data/`. Adding or modifying content requires no recompiling or re-exporting.

- **Time Points + Operation Effect Engine**
  The rules engine pairs a layered `TimePoints` system (global, phase, `self_` / `others_`, continuous windows, transient triggers, and pre-resolution interception) with over 220 single-purpose `Operation` primitives covering arithmetic, branching, filtering, card movement, state mutation, and log queries. Authors can compose complex card mechanics and rule exceptions directly in JSON without altering engine code.

- **Automatic Multiplayer Content Sync**
  Hosts and guests do not need to distribute identical card packs before joining a room. During lobby setup or save recovery, the authoritative side compares all participants against a room content manifest, and missing or mismatched JSON definitions and images are downloaded automatically. Incoming content undergoes validation and a random simulation check before adoption, surfacing warnings for manual confirmation when needed.

- **Built-in Editor and AI-Assisted Authoring**
  Open `res://json_maker/json_maker.tscn` to edit cards, maps, rulesets, and game modes visually. The project also supports AI-assisted drafting via web prompt templates or a local stdio MCP server. AI outputs remain drafts and diagnostics only; writes to the content library require explicit human diff review and approval.

- **Flexible Multiplayer and Process Isolation**
  Supports solo play vs. AI, LAN direct connect, WebRTC room-code P2P (assisted by a signaling relay with 8-character invite codes by default), and dedicated servers. Dedicated servers separate responsibilities across a gateway, a room supervisor, and isolated per-room worker subprocesses so a fault in one room cannot affect others. Windows builds include both the `FateServer.exe` management GUI and `FateServer.console.exe`. Authoritative per-seat views conceal hidden hands, face-down cards, and unrevealed Servants, while player identities rely on local cryptographic keys rather than nicknames.

- **Incremental Saves, Recovery, Replays, and Step Guard**
  Matches are recorded continuously to `.fatesave` files using an initial snapshot plus a delta log, supporting backup copies ("save and continue") and host-assigned seat recovery. Resuming a match saved mid-choice continues from the pending prompt without charging costs twice, and persisted RNG streams guarantee identical draw sequences after loading. The engine also supports transactional error rollback, a step-guard pause for runaway effect loops (allowing the host to continue or abort and revert), and read-only end-of-match replays (`.fatereplay`).

### Requirements

- **Engine / Runtime**: [Godot 4.7](https://godotengine.org/) (Mobile renderer, `1920×1080` base viewport)
- **Optional Development & Tooling**:
  - Python 3.12 (for release scripts, the pre-commit file-size hook, and the AI card MCP server)
  - Git LFS (used to track binary assets; do not override `core.hooksPath`)

### Getting Started

Download the release archive for your platform from [GitHub Releases](https://github.com/CactusBear/FateDominationGame/releases), extract the full archive, and run it directly:

- **Client**: Launch `client/FateDomination.exe` (keep the EXE, PCK, `data/`, and native libraries together).
- **Dedicated Server (optional)**: Launch `server/FateServer.exe` (GUI manager) or `server/FateServer.console.exe` (console mode).

### Runtime Data Package (`data/`)

`data/` is an external content and rules directory kept outside the PCK archive alongside the client and server executables. On dedicated servers, its location can be overridden with `data_root` in [`server/config/server.cfg`](server/config/server.cfg).

Its contents fall into two groups:

- **Cards and artwork**: `servants/`, `masters/`, `attacks/`, `command_spells/`, `events/`, `situations/`, and `card_backs/`.
- **Boards and rule definitions**: `maps/`, `rulesets/`, `game_modes/`, `selection_modes.json`, and `tag_list.json`.

Keeping these assets outside the PCK allows direct local editing, serves as the source for multiplayer manifest verification and synchronization, and acts as the publishing target for both `json_maker` and the AI-assisted authoring workflow.

### Dedicated Server

The default configuration lives at [`server/config/server.cfg`](server/config/server.cfg). Port `24680` serves dedicated game traffic over **UDP** and the short-code WebRTC signaling relay over **TCP**, with `roles = ["game", "relay"]`.

```bat
:: Windows GUI manager
server\FateServer.exe

:: Console mode
server\FateServer.console.exe
:: Launch with an explicit config path
server\FateServer.exe --headless -- --server-gateway --config server.cfg
```

Refer to [`docs/Windows服务端使用指南.md`](docs/Windows服务端使用指南.md) for firewall rules, invite code settings, operations, and troubleshooting (Chinese).

### Custom Content and Authoring Tools

Run `res://json_maker/json_maker.tscn` in Godot to edit Servants, Masters, Attacks, Skills, Command Spells, Events, Situations, maps, rulesets, and game modes.

AI-assisted authoring guides (Chinese):

- [`docs/ai-card-authoring.md`](docs/ai-card-authoring.md) — Prompt-based drafting and publishing guide
- [`docs/ai-card-mcp.md`](docs/ai-card-mcp.md) — Local stdio MCP server setup

### Repository Structure

```text
.
├── assets/          # Scenes, textures, audio, fonts, and static resources
├── data/            # External runtime cards, maps, rulesets, and game modes
├── docs/            # Design docs, rule archives, server & playtest guides, ADRs
├── json_maker/      # Built-in visual JSON editor
├── scripts/         # Core game logic
│   ├── match/       # Match session, replay, and command dispatch
│   ├── net/         # Networking (authority / server / session / transport)
│   ├── system/      # Rules engine, effects, operations, and global managers
│   ├── game_scene/  # In-match UI interactions
│   ├── main_menu/   # Main menu and lobby
│   ├── ai_card/     # AI card drafting and validation
│   ├── audio/       # BGM and SFX management
│   └── ui/          # Shared UI components
├── server/          # Dedicated server entrypoints, config, WinForms manager, native extension
├── tools/           # Release pipeline, file-size hook, and MCP server scripts
├── addons/          # Third-party and native plugins
├── GLOSSARY.md      # Unified domain glossary (Chinese)
└── AGENTS.md        # Engineering guidelines and conventions (Chinese)
```

### Documentation

- [`GLOSSARY.md`](GLOSSARY.md) — Domain terminology
- [`docs/rules/详细规则.md`](docs/rules/详细规则.md) / [`docs/rules/FAQ.md`](docs/rules/FAQ.md) — Board game rule references
- [`docs/human-test-quickstart.md`](docs/human-test-quickstart.md) — Playtest quickstart, local dual-client setup, and known limitations
- [`docs/Windows服务端使用指南.md`](docs/Windows服务端使用指南.md) — Windows server guide
- [`docs/ai-card-authoring.md`](docs/ai-card-authoring.md) / [`docs/ai-card-mcp.md`](docs/ai-card-mcp.md) — AI authoring and MCP guides
- [`docs/adr/`](docs/adr/) — Architecture Decision Records
- [`tools/release/README.md`](tools/release/README.md) — Release role contract and packaging notes

### Contributing

Read [`AGENTS.md`](AGENTS.md) and [`GLOSSARY.md`](GLOSSARY.md) before submitting changes. The repository enforces a pre-commit file-size hook (`tools/hooks/check_file_size.py`). Inspect oversized files with:

```bash
python tools/hooks/check_file_size.py --list-all
```

### Rules Reference & Notice

- Non-commercial fan-made digital adaptation of *Fate/Domination*. Rule references:
  - [Detailed Rules (Bilibili, Chinese)](https://bili2233.cn/C2nNjCu)
  - [FAQ (Bilibili, Chinese)](https://bili2233.cn/Nc9U009)
  - [Fate/Domination Wiki](https://fatedomination.fandom.com/wiki/Fate/Domination_Wiki)
- Third-party plugin licenses are retained in their respective directories (e.g., `godot-ai-LICENSE.txt`, `addons/godot-git-plugin/LICENSE`).
