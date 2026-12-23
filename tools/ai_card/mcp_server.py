"""Local MCP stdio adapter for the Godot card authoring scene."""
import argparse
import json
import math
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
SCENE = 'res://assets/scenes/main_menu/ai_card_mcp.tscn'
MAX_LINE = 1024 * 1024
MAX_DEPTH = 40

VERSIONS = ('2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05')
STRING = {'type': 'string'}
PAGE = {'offset': {'type': 'integer', 'minimum': 0, 'maximum': 2147483647},
        'limit': {'type': 'integer', 'minimum': 1, 'maximum': 50}}
DRAFT = {'draft_id': STRING}


def tool(name, description, properties, *required):
    return {'name': name, 'description': description,
            'inputSchema': {'type': 'object', 'properties': properties,
                            'required': list(required), 'additionalProperties': False}}


TOOLS = [
    tool('capabilities', '先查询当前版本、草稿格式、卡种和确认能力。', {}),
    tool('query_rules', '查询卡种和宿主规则。operation 精确匹配并附历史示例，操作分页。',
         {'kind': STRING, 'host': STRING, 'position': STRING, 'nested': {'type': 'boolean'},
          'operation': STRING, **PAGE}, 'kind'),
    tool('list_cards', '按独立卡种和名称片段搜索卡牌。按 next_offset 继续。',
         {'kind': STRING, 'query': STRING, **PAGE}),
    tool('read_card', '从 list_cards 取得 id，读取原卡和基准版本。', {'id': STRING}, 'id'),
    tool('submit_draft', '保存并检查完整草稿。更新须提供当前 revision，校验失败时检查返回的 draft。',
         {'input': {'type': 'object'}, 'expected_revision': {'type': 'integer', 'minimum': 0}}, 'input'),
    tool('validate_draft', '重新检查已保存的草稿，返回可修复内容和诊断。', DRAFT, 'draft_id'),
    tool('preview_draft', '重新检查草稿，预览编译后的原生卡和差异，不发布。', DRAFT, 'draft_id'),
]


def send(mid, **message):
    print(json.dumps({'jsonrpc': '2.0', 'id': mid, **message}), flush=True)


def valid_arguments(schema, args):
    fields = schema['properties']
    if not isinstance(args, dict) or args.keys() - fields.keys() or set(schema['required']) - args.keys():
        return False
    for key, value in args.items():
        field = fields[key]
        if type(value) is not {'integer': int, 'object': dict, 'string': str, 'boolean': bool}[field['type']]:
            return False
        if type(value) is int and not field['minimum'] <= value <= field.get('maximum', 2**53 - 1):
            return False
    return True


def within_limits(value, depth=0):
    if depth > MAX_DEPTH:
        return False
    if isinstance(value, dict):
        return all(within_limits(item, depth + 1) for item in value.values())
    if isinstance(value, list):
        return all(within_limits(item, depth + 1) for item in value)
    return not isinstance(value, float) or math.isfinite(value)


def requests(stream):
    while line := stream.readline(MAX_LINE + 1):
        if len(line) > MAX_LINE:
            while line and not line.endswith(b'\n'):
                line = stream.readline(MAX_LINE + 1)
            send(None, error={'code': -32600, 'message': 'Request exceeds 1 MiB'})
            continue
        try:
            msg = json.loads(line.decode('utf-8'))
        except (ValueError, RecursionError):
            send(None, error={'code': -32700, 'message': 'Parse error'})
            continue
        if (not isinstance(msg, dict) or msg.get('jsonrpc') != '2.0'
                or not isinstance(msg.get('method'), str) or type(msg.get('id')) not in (str, int, type(None))):
            send(None, error={'code': -32600, 'message': 'Invalid request'})
        elif msg.get('id') is None:
            continue
        elif not isinstance(msg.get('params', {}), dict) or not within_limits(msg):
            send(msg['id'], error={'code': -32602, 'message': 'Invalid params, number or depth'})
        else:
            yield msg


def invoke(options, name, arguments):
    command = [options.godot, '--headless', '--path', str(ROOT), '--scene', SCENE,
               '--quit-after', '2', '--', '--ai-card-baseline']
    if options.draft_root:
        command.append(str(options.draft_root.resolve()))
    try:
        payload = json.dumps({'name': name, 'arguments': arguments}, ensure_ascii=False, separators=(',', ':')).encode()
        packet = f'{len(payload):08d}'.encode() + payload
        proc = subprocess.run(command, input=packet, stdout=subprocess.PIPE, timeout=options.timeout)
        for line in proc.stdout.splitlines():
            if not proc.returncode and line.startswith(b'CARD_MCP '):
                return json.loads(line[9:])
    except subprocess.TimeoutExpired:
        return failure('timeout', '运行超时。请用 validate_draft 核对已保存版本后再试。')
    except (OSError, ValueError) as exc:
        print(exc, file=sys.stderr)
    return failure('engine_error', '检查 Godot 可执行文件、项目导入和 stderr 日志。')


def failure(code, message):
    return {'ok': False, 'code': code, 'message': message}


def run(options):
    form = False
    for msg in requests(sys.stdin.buffer):
        mid, method = msg['id'], msg.get('method')
        params = msg.get('params', {})
        if method == 'initialize':
            version = params.get('protocolVersion')
            caps = params.get('capabilities', {})
            elicitation = caps.get('elicitation') if isinstance(caps, dict) else None
            form = version in VERSIONS[:2] and isinstance(elicitation, dict) and (
                not elicitation or isinstance(elicitation.get('form'), dict))
            send(mid, result={'protocolVersion': version if version in VERSIONS else VERSIONS[0],
                              'capabilities': {'tools': {}},
                              'serverInfo': {'name': 'ai-card-authoring', 'version': '1.0'},
                              'instructions': '先调用 capabilities。只能保存草稿，正式写入须由制卡器审阅。'})
        elif method == 'ping':
            send(mid, result={})
        elif method == 'tools/list':
            send(mid, result={'tools': TOOLS})
        elif method == 'tools/call':
            name, args = params.get('name'), params.get('arguments', {})
            spec = next((t for t in TOOLS if t['name'] == name), None)
            if not spec:
                send(mid, error={'code': -32602, 'message': 'Unknown tool'})
                continue
            if params.keys() - {'name', 'arguments', '_meta'} or not valid_arguments(spec['inputSchema'], args):
                data = failure('invalid_arguments', '请按 tools/list 中的参数类型、范围和必填项调用。')
            else:
                data = invoke(options, name, args)
            if name == 'capabilities' and data.get('ok'):
                data.update(tools=[t['name'] for t in TOOLS], client_form=form, publish=False,
                            max_request_bytes=MAX_LINE, max_depth=MAX_DEPTH, timeout=options.timeout)
            send(mid, result={'content': [{'type': 'text', 'text': json.dumps(data, ensure_ascii=False)}],
                              'isError': not data.get('ok')})
        else:
            send(mid, error={'code': -32601, 'message': 'Unknown method'})


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--godot', default='godot')
    parser.add_argument('--draft-root', type=Path)
    parser.add_argument('--timeout', type=float, default=45)
    options = parser.parse_args()
    if not 0 < options.timeout <= 300:
        parser.error('timeout must be positive and at most 300 seconds')
    run(options)
