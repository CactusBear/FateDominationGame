#!/usr/bin/env python
"""C02: inventory direct presenter -> board private accesses (stdlib only).

Semantic categories are reviewed declarations, NOT naming heuristics.
Read-only: never writes production or plan files; prints one report to stdout.
"""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import sys

PRESENTER = "scripts/net/ui/v2_view_presenter.gd"
BOARD = "scripts/game_scene/battle_board_v2.gd"
# §2.4 原口径：presenter 拆分前的字节，保留为对比基线，不当作当前数字。
PLAN_BASELINE = {"members": 75, "references": 177,
                 "source": "docs/refactoring-plan.md §2.4"}
from _presenter_access_review import BOUNDARIES, CATEGORIES, RETIRED, REVIEW

def mask_noncode(text: str) -> str:
    """Mask strings/comments while preserving offsets/newlines (including triple quotes)."""
    out = list(text)
    i = 0
    while i < len(text):
        if text[i] == '#':
            end = text.find('\n', i)
            if end < 0:
                end = len(text)
        elif text[i] in ('"', "'"):
            quote = text[i]
            delimiter = quote * 3 if text.startswith(quote * 3, i) else quote
            end = i + len(delimiter)
            while end < len(text):
                if text[end] == '\\':
                    end += 2
                elif text.startswith(delimiter, end):
                    end += len(delimiter)
                    break
                else:
                    end += 1
            else:
                raise ValueError("字符串未闭合，拒绝产生不可靠统计")
        else:
            i += 1
            continue
        for j in range(i, min(end, len(text))):
            if text[j] not in '\r\n':
                out[j] = ' '
        i = end
    return ''.join(out)


ACCESS = re.compile(r'\bboard\s*\.\s*(_[A-Za-z0-9_]*)\b')
DECL = re.compile(r'^(?:@onready\s+)?(?:(?:static\s+)?func|var)\s+([A-Za-z0-9_]+)\b')
FUNC = re.compile(r'^(?:static\s+)?func\s+(\w+)\b')


def scan(text: str) -> list[dict]:
    masked = mask_noncode(text)
    source_lines = text.splitlines()
    functions = {}
    context = "<top-level>"
    for n, line in enumerate(masked.splitlines(), 1):
        match = FUNC.match(line)
        if match:
            context = match[1]
        functions[n] = context
    result = []
    for match in ACCESS.finditer(masked):
        line = masked.count('\n', 0, match.start()) + 1
        column = match.start() - masked.rfind('\n', 0, match.start())
        suffix = masked[match.end():]
        stripped = suffix.lstrip()
        if stripped.startswith('('):
            kind = 'call'
        elif re.match(r'(?:=(?!=)|\+=|-=|\*=|/=|:=)', stripped):
            kind = 'write'
        elif stripped.startswith('.bind('):
            kind = 'callable_reference'
        else:
            kind = 'read'
        result.append({"member": match[1], "path": PRESENTER, "line": line,
                       "column": column, "function": functions[line], "kind": kind,
                       "source": source_lines[line - 1].strip(),
                       "chained_operation": re.match(r'\s*\.\s*(\w+)\s*\(', suffix)[1]
                       if re.match(r'\s*\.\s*(\w+)\s*\(', suffix) else None})
    return result


def definitions(text: str) -> dict:
    masked = mask_noncode(text).splitlines()
    original = text.splitlines()
    starts = [(i, DECL.match(line)) for i, line in enumerate(masked) if DECL.match(line)]
    result = {}
    for index, (start, match) in enumerate(starts):
        end = starts[index + 1][0] if index + 1 < len(starts) else len(masked)
        # Stop at another top-level construct/comment; include indented setters/bodies.
        for i in range(start + 1, end):
            if original[i] and not original[i][0].isspace():
                end = i
                break
        while end > start + 1 and not original[end - 1].strip():
            end -= 1
        result[match[1]] = {"path": BOARD, "line": start + 1, "end_line": end,
                           "kind": "method" if 'func ' in masked[start] else "field",
                           "source": '\n'.join(original[start:end])}
    return result


def self_test() -> None:
    fixture = '''# board._comment()
var quoted = "board._string() # escaped \\\""
var multiline = """board._triple()
board._also_string()"""
func example():
\tboard._set_text(x, "board._ignored", "值") # board._other()
\tboard._local_player_id = 4
\tsignal_name.connect(board._on_strip_gui_input.bind(x))
\tboard._phase_tween.kill()
\tboard._opponent_drawer.visible
'''
    found = scan(fixture)
    assert [v['member'] for v in found] == ['_set_text', '_local_player_id', '_on_strip_gui_input', '_phase_tween', '_opponent_drawer']
    assert [v['kind'] for v in found] == ['call', 'write', 'callable_reference', 'read', 'read']
    assert found[3]['chained_operation'] == 'kill'
    assert found[0]['line'] == 6 and found[0]['column'] == 2 and found[0]['function'] == 'example'
    d = definitions('var _id: int = -1:\n\tset(v):\n\t\t_id = v\nstatic func _query():\n\treturn 1\n')
    assert d['_id']['end_line'] == 3 and d['_query']['kind'] == 'method'
    # 四类口径：每条决策落在已知类别、成员唯一、与退休集不重叠。
    decisions = {member: category for category, values in REVIEW.items() for member in values}
    assert len(decisions) == sum(len(values) for values in REVIEW.values())
    assert set(decisions.values()) <= set(CATEGORIES)
    assert not set(decisions) & RETIRED
    for member, expected in [('_set_text', 'render_primitive'), ('_bind_strips', 'render_entry'),
                             ('_opponent_drawer', 'presentation_state'), ('_say', 'modal_lifecycle')]:
        assert decisions[member] == expected, member
    print('SELF-TEST PASS: comments/strings/triple quotes, coordinates, access kinds, chained effects, '
          'setters/static definitions, unique four-way classification')


def build(root: Path) -> dict:
    pbytes = (root / PRESENTER).read_bytes()
    bbytes = (root / BOARD).read_bytes()
    accesses = scan(pbytes.decode('utf-8-sig'))
    defs = definitions(bbytes.decode('utf-8-sig'))
    decisions = {member: (category, reason) for category, values in REVIEW.items() for member, reason in values.items()}
    member_names = sorted(set(a['member'] for a in accesses))
    issues = []
    members = []
    for name in member_names:
        refs = [a for a in accesses if a['member'] == name]
        category, reason = decisions.get(name, (None, '未经过人工语义审查，不猜分类。'))
        definition = defs.get(name)
        if category is None or definition is None:
            issues.append('未分类或定义未解析：' + name)
        # Resolve all method-valued reads as Callable references using real declarations.
        if definition and definition['kind'] == 'method':
            for ref in refs:
                if ref['kind'] == 'read' and ref['chained_operation'] is None:
                    ref['kind'] = 'callable_reference'
        members.append({"name": name, "category": category, "category_label": CATEGORIES.get(category),
                        "reason": reason, "boundary_note": BOUNDARIES.get(name),
                        "definition": definition, "reference_count": len(refs),
                        "access_kinds": dict(sorted(Counter(a['kind'] for a in refs).items())), "references": refs})
    missing = sorted(set(decisions) - set(member_names))
    if missing:
        issues.append('已审查成员不再被访问，请人工删除决策：' + ', '.join(missing))
    stale_retired = sorted(RETIRED & set(member_names))
    if stale_retired:
        issues.append('已退休成员又被访问，请重新审查分类：' + ', '.join(stale_retired))
    counts = {category: {"members": sum(m['category'] == category for m in members),
                         "references": sum(m['reference_count'] for m in members if m['category'] == category)}
              for category in CATEGORIES}
    assert sum(m['reference_count'] for m in members) == len(accesses)
    retired = [{"name": name, "still_defined_in_board": name in defs} for name in sorted(RETIRED)]
    return {"schema_version": 2, "task": "C02", "sources": {
                PRESENTER: {"sha256": hashlib.sha256(pbytes).hexdigest()},
                BOARD: {"sha256": hashlib.sha256(bbytes).hexdigest()}},
            "scope": "直接 board._成员；不递归计算 board.get_node、公开 API、节点别名、字符串动态调用及 board 内部间接访问。",
            "methodology": "词法屏蔽注释/字符串后扫描直接引用；四类按真实函数体人工审查，非名字启发式。每成员唯一主类，跨界另标。",
            "caveats": [
                "纯渲染指展示职责，不代表函数式纯函数或无信号/节点/动画副作用。",
                "field read 只表示读取句柄；chained_operation 的 hide/kill 等仍会改变被引用对象。",
                "callable_reference 包含 connect/is_connected/disconnect/bind，不能视为实际执行次数。",
                "访问次数按源码引用出现次数，而非运行时次数；同一行多引用分别保留列号。",
                "不追踪对象别名、动态字符串 API、完整 GDScript AST 与跨文件继承；当前成员均可在 board 直接解析定义。",
                "分类是本次源码的人工审查结果；源码 hash 变化必须重新审查语义，不能只重跑工具就认可旧决策。",
                "四类没有独立命令入口类别；混合输入/命令成员暂归四类并显式说明，不决定后续组件设计。",
                "未执行 Godot 场景/窗口验收；本任务只验证静态分析工具与报告一致性。"],
            "plan_baseline": PLAN_BASELINE,
            "baseline_comparison": {"matches_plan": len(members) == PLAN_BASELINE['members']
                                    and len(accesses) == PLAN_BASELINE['references']},
            "summary": {"distinct_members": len(members), "references": len(accesses),
                        "access_kinds": dict(sorted(Counter(a['kind'] for a in accesses).items())),
                        "categories": counts, "boundary_members": sum(bool(m['boundary_note']) for m in members),
                        "retired_members": len(retired),
                        "retired_still_defined_in_board": sum(r['still_defined_in_board'] for r in retired)},
            "retired": retired, "issues": issues, "members": members}


def markdown(report: dict) -> str:
    s = report['summary']
    b = report['plan_baseline']
    lines = ['# C02：presenter 对 board 私有成员访问', '',
             f"- 实测：**{s['distinct_members']} 个成员 / {s['references']} 次源码引用**；计划 §2.4 原口径（75 成员/177 引用）一致：{'是' if report['baseline_comparison']['matches_plan'] else '否，差异见后文对比节'}。",
             '- 本报告可供主代理合并附录 A；工具只读，不修改计划或生产源码。', '',
             '## 统计口径', '',
             '- §2.4 四类：①纯渲染原语＝只按显式参数写给定节点的视觉；②渲染入口＝board 级“刷新某模块”，自己读 view/actions；③展示状态读写＝字段、句柄与内部缓存查询；④模态与生命周期＝开关面板、输入/提交接线、toast、暂停与终局。',
             '- ' + report['scope'], '- ' + report['methodology'], '', '### 口径限制', '']
    lines += ['- ' + note for note in report['caveats']]
    lines += ['', '### 扫描问题', ''] + (['- ' + v for v in report['issues']] or ['- 无未知成员、缺失定义或过期分类项。'])
    lines += ['', '### 源码指纹', ''] + [f"- `{path}`：`{meta['sha256']}`" for path, meta in report['sources'].items()]
    lines += ['', '## 四类统计', '', '| 类别 | 成员数 | 引用数 |', '|---|---:|---:|']
    for category, label in CATEGORIES.items():
        c = s['categories'][category]
        lines.append(f"| {label} | {c['members']} | {c['references']} |")
    lines.append(f"| 合计 | {s['distinct_members']} | {s['references']} |")
    lines += ['', '访问类型：`' + json.dumps(s['access_kinds'], ensure_ascii=False) + '`。', '']
    for category, label in CATEGORIES.items():
        lines += ['## ' + label, '', '| 成员 | 引用数 | board 定义 | presenter 引用行 | 实际职责与边界 |', '|---|---:|---|---|---|']
        for m in report['members']:
            if m['category'] != category:
                continue
            d = m['definition']
            definition = f"`{d['path']}:{d['line']}–{d['end_line']}`" if d else '未解析'
            refs = ', '.join(str(v['line']) + ':' + str(v['column']) for v in m['references'])
            reason = m['reason'] + (' **跨界：**' + m['boundary_note'] if m['boundary_note'] else '')
            lines.append(f"| `{m['name']}` | {m['reference_count']} | {definition} | `{PRESENTER}`：{refs} | {reason.replace('|', '/')} |")
        lines.append('')
    lines += ['## 与计划“75 个成员”的对比', '',
              f"- 计划 §2.4 记录 **{b['members']} 成员 / {b['references']} 引用**，绑定 presenter 拆分前的字节（`{b['source']}`）。",
              f"- 当前字节实测 **{s['distinct_members']} 成员 / {s['references']} 引用**；差额来自 presenter 已拆分，不是口径放宽。",
              f"- 旧审查集的 {b['members']} 个成员里，{s['retired_members']} 个当前不再从 presenter 访问，其中 {s['retired_still_defined_in_board']} 个仍定义在 board（改为只由 board 内部入口调用）；同时有 {s['distinct_members'] - b['members'] + s['retired_members']} 个成员是拆分后新出现在 presenter 访问集中的共同入口（如 `_bind_strips`、`_bind_self`、`_show_tactical_confirm`）。",
              '- 因此 75/177 只能作历史基线引用；当前分组以本节表格与同次 JSON 为准。', '',
              '| 已退出 presenter 的成员 | 当前 board 内定义 |', '|---|---|']
    for r in report['retired']:
        lines.append(f"| `{r['name']}` | {'是' if r['still_defined_in_board'] else '否'} |")
    lines += ['', '## 验证', '',
              '- `python tools/list_presenter_private_access.py --self-test`：词法/坐标、访问类型、setter/static 定义、四类唯一性与分类样例。',
              '- `python tools/list_presenter_private_access.py`：按当前字节重算并打印本 Markdown（只读）。',
              '- `python tools/list_presenter_private_access.py --json`：同一内容的 JSON（含逐处行列与定义源码）。', '']
    return '\n'.join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument('--json', action='store_true', help='输出 JSON 而非 Markdown')
    parser.add_argument('--self-test', action='store_true', help='执行内置合成词法夹具，不读仓库源码')
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return 0
    report = build(args.root.resolve())
    print(json.dumps(report, ensure_ascii=False, indent=2) if args.json else markdown(report))
    for issue in report['issues']:
        print(issue, file=sys.stderr)
    return 1 if report['issues'] else 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError) as exc:
        print('ERROR: ' + str(exc), file=sys.stderr)
        raise SystemExit(1)
