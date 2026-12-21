# Domain Docs

How the engineering skills should consume this repo's domain documentation when exploring the codebase.

**布局：single-context（已确认）**——一个仓库共用一份根目录的 `GLOSSARY.md`，架构决定放 `docs/adr/`。本次初始化**不创建** `GLOSSARY-MAP.md`，也**不创建**各子项目的 `GLOSSARY.md`；等第一次真正写下词条时再建。

## Rule references（规则主参考）

涉及桌游规则语义、结算顺序、卡牌词条或边界判例时，以以下两篇本地抄录存档的中文规则文档为主参考（英文原版对照可辅以 [Fate/Domination Wiki](https://fatedomination.fandom.com/wiki/Fate/Domination_Wiki)）：

- `docs/rules/详细规则.md`（原文：[圣杯战争桌游详细规则（B站）](https://bili2233.cn/C2nNjCu)）
- `docs/rules/FAQ.md`（原文：[圣杯战争桌游FAQ（B站）](https://bili2233.cn/Nc9U009)）

如代码实现或电子化特例与规则书存在刻意差异，以 `GLOSSARY.md` 和用户确认的裁定为准，并在术语表或 ADR 中写明边界。

## Before exploring, read these

- **`GLOSSARY.md`** at the repo root, or
- **`GLOSSARY-MAP.md`** at the repo root if it exists: it points at one `GLOSSARY.md` per context. Read each one relevant to the topic.
- **`docs/adr/`**: read ADRs that touch the area you're about to work in. In multi-context repos, also check `src/<context>/docs/adr/` for context-scoped decisions.

If any of these files don't exist, **proceed silently**. Don't flag their absence; don't suggest creating them upfront. The `/domain-modeling` skill (reached via `/grill-with-docs` and `/improve-codebase-architecture`) creates them lazily when terms or decisions actually get resolved.

## File structure

Single-context repo (this repo):

```
/
├── GLOSSARY.md
├── docs/adr/
│   ├── 0001-event-sourced-orders.md
│   └── 0002-postgres-for-write-model.md
└── src/
```

Multi-context repo (presence of `GLOSSARY-MAP.md` at the root):

```
/
├── GLOSSARY-MAP.md
├── docs/adr/                           # system-wide decisions
└── src/
    ├── ordering/
    │   ├── GLOSSARY.md
    │   └── docs/adr/                   # context-specific decisions
    └── billing/
        ├── GLOSSARY.md
        └── docs/adr/
```

## Use the glossary's vocabulary

When your output names a domain concept (in an issue title, a refactor proposal, a hypothesis, a test name), use the term as defined in `GLOSSARY.md`. Don't drift to synonyms the glossary explicitly avoids.

If the concept you need isn't in the glossary yet, that's a signal: either you're inventing language the project doesn't use (reconsider) or there's a real gap (note it for `/domain-modeling`).

## Flag ADR conflicts

If your output contradicts an existing ADR, surface it explicitly rather than silently overriding:

> _Contradicts ADR-0007 (event-sourced orders), but worth reopening because…_
