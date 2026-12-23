"""Local MCP stdio adapter for the Godot card authoring scene."""
import argparse
from dataclasses import dataclass
import json
import math
from pathlib import Path
import queue
import secrets
import subprocess
import sys
import threading
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
SCENE = 'res://assets/scenes/main_menu/ai_card_mcp.tscn'
MAX_LINE = 1024 * 1024
MAX_DEPTH = 40

VERSIONS = ('2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05')
STRING = {'type': 'string'}
PAGE = {'offset': {'type': 'integer', 'minimum': 0, 'maximum': 2147483647},
        'limit': {'type': 'integer', 'minimum': 1, 'maximum': 50}}
DRAFT = {'draft_id': STRING}
OUTPUT_LOCK = threading.Lock()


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
    tool('request_review', '请求用户审阅本次变更，仅验证一次性授权，不发布。', DRAFT, 'draft_id'),
    tool('request_publish', '请求本人审阅并发布已保存草稿。', DRAFT, 'draft_id'),
    tool('publish_result', '按本会话的发布请求号查询结果，不重复提交。', {'request_id': STRING}, 'request_id'),
]


def send(mid, **message):
    if mid is not None or 'method' not in message:
        message['id'] = mid
    with OUTPUT_LOCK:
        print(json.dumps({'jsonrpc': '2.0', **message}), flush=True)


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


def unique_fields(pairs):
    fields = dict(pairs)
    if len(fields) != len(pairs):
        raise ValueError('Duplicate JSON key')
    return fields


def requests(stream):
    while line := stream.readline(MAX_LINE + 1):
        if len(line) > MAX_LINE:
            while line and not line.endswith(b'\n'):
                line = stream.readline(MAX_LINE + 1)
            send(None, error={'code': -32600, 'message': 'Request exceeds 1 MiB'})
            continue
        try:
            msg = json.loads(line.decode('utf-8'), object_pairs_hook=unique_fields)
        except (ValueError, RecursionError):
            send(None, error={'code': -32700, 'message': 'Parse error'})
            continue
        if (isinstance(msg, dict) and msg.get('jsonrpc') == '2.0' and 'method' not in msg
                and isinstance(msg.get('id'), str) and within_limits(msg)):
            yield msg
        elif (not isinstance(msg, dict) or msg.get('jsonrpc') != '2.0'
                or not isinstance(msg.get('method'), str) or type(msg.get('id')) not in (str, int, type(None))):
            send(None, error={'code': -32600, 'message': 'Invalid request'})
        elif msg.get('id') is None:
            if msg['method'] == 'notifications/cancelled' and isinstance(msg.get('params'), dict):
                yield msg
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
    if getattr(options, 'isolated', False):
        command.append('--ai-card-isolated')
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


def handoff(options):
    message = '请在制卡器中打开同一草稿，核对版本后重新审阅。未授权，未写入。'
    if options.draft_root:
        message = '服务指定了自定义草稿目录，制卡器默认目录可能不同。请先确认双方共用同一目录。' + message
    return failure('review_in_editor', message)


def read_input(inbox):
    try:
        for msg in requests(sys.stdin.buffer):
            inbox.put(msg)
    finally:
        inbox.put(None)


@dataclass
class Review:
    call: str | int
    args: dict
    publish: bool = False
    receipt: str | None = None
    permit: Path | None = None
    request: str | None = None
    fingerprint: str | None = None
    deadline: float | None = None

    def cancel(self):
        if self.permit:
            self.permit.unlink(missing_ok=True)
        if self.request:
            send(None, method='notifications/cancelled', params={'requestId': self.request})

    def check(self, options, inbox):
        # Keep processing cancellation while Godot prepares or rechecks the preview.
        if self.publish and self.receipt:
            try:
                review = invoke(options, 'publish_commit', dict(self.args, request_id=self.receipt, fingerprint=self.fingerprint, permit=str(self.permit)))
            finally:
                self.permit.unlink(missing_ok=True)
        else:
            review = invoke(options, 'publish_preview' if self.publish else 'review_draft', self.args)
        inbox.put((self, review))

    def checked(self, review, timeout):
        if self.receipt:
            return dict(review, request_id=self.receipt)
        fingerprint = review.pop('fingerprint', None)
        if review.get('ok') is not True:
            return review
        if self.fingerprint:
            if fingerprint != self.fingerprint:
                return failure('review_changed', '内容已变，请重新审阅。未授权，未写入。')
            return {'ok': True, 'code': 'review_consumed', 'message': '已复核并消费本次授权。未写入。'}
        if (not isinstance(fingerprint, str) or not fingerprint.strip()
                or not isinstance(review.get('message'), str) or not review['message'].strip()):
            return failure('invalid_review', '缺少审阅内容或版本，未授权。')
        self.fingerprint = fingerprint
        self.request = secrets.token_hex(16)
        self.deadline = time.monotonic() + timeout
        send(self.request, method='elicitation/create', params={
            'message': review['message'] + ('\n请求号 ' + self.request + '。是否同意写入以上变更？' if self.publish else '\n仅验证本次授权，不写入。是否同意以上变更？'),
            'requestedSchema': {'type': 'object', 'required': ['reviewed'],
                                'properties': {'reviewed': {'type': 'boolean', 'title': '我已审阅并同意'}}}})

    def respond(self, msg, options):
        request = self.request
        self.request = None  # Consume before starting the second engine call.
        self.deadline = None  # Both engine calls have their own timeout.
        result = msg.get('result')
        if msg.keys() != {'jsonrpc', 'id', 'result'} or not isinstance(result, dict):
            return handoff(options)
        action = result.get('action')
        if action == 'decline':
            return failure('declined', '已拒绝。未授权，未写入。')
        if action == 'cancel':
            return failure('cancelled', '已取消。未授权，未写入。')
        if (action != 'accept' or result.keys() - {'action', 'content', '_meta'}
                or result.get('content') != {'reviewed': True} or result['content']['reviewed'] is not True):
            return failure('unconfirmed', '未确认。未授权，未写入。')
        if self.publish:
            try:
                with tempfile.NamedTemporaryFile(prefix='fate-approval-', delete=False) as permit:
                    self.permit = Path(permit.name)
                    permit.write(request.encode('ascii'))
            except OSError:
                return failure('unavailable', '无法创建本地一次性确认，未写入。')
            self.receipt = request


def run(options):
    inbox = queue.Queue(maxsize=16)
    threading.Thread(target=read_input, args=(inbox,), daemon=True).start()

    def check(review):
        worker = threading.Thread(target=review.check, args=(options, inbox))
        worker.start()
        return worker

    form = False
    trusted = False
    pending = None
    worker = None
    initialized = False
    receipts = {}
    while True:
        deadline = pending.deadline if pending else None
        remaining = max(0, deadline - time.monotonic()) if deadline else None
        try:
            msg = inbox.get(timeout=remaining)
        except queue.Empty:
            msg = queue.Empty
        if deadline and time.monotonic() >= deadline:
            pending.cancel()
            finish(pending.call, failure('review_timeout', '审阅超时。未授权，未写入。'))
            pending = None
        if msg is queue.Empty:
            continue
        if msg is None:
            if pending:
                pending.cancel()
            if worker:
                worker.join()
            return
        if isinstance(msg, tuple):
            worker = None
            owner, review = msg
            if owner.receipt:
                receipts[owner.receipt] = dict(review, request_id=owner.receipt)
            if pending is owner:
                data = pending.checked(review, options.review_timeout)
                if data is not None:
                    finish(pending.call, data)
                    pending = None
            continue
        mid, method = msg.get('id'), msg.get('method')
        params = msg.get('params', {})
        if mid is None:
            if pending and params.get('requestId') == pending.call:
                pending.cancel()
                pending = None
        elif method is None:
            if not pending or mid != pending.request:
                continue
            data = pending.respond(msg, options)
            if data is None:
                worker = check(pending)
            else:
                finish(pending.call, data)
                pending = None
        elif method == 'initialize':
            if initialized:
                send(mid, error={'code': -32600, 'message': 'Already initialized'})
                continue
            initialized = True
            version = params.get('protocolVersion')
            caps = params.get('capabilities', {})
            elicitation = caps.get('elicitation') if isinstance(caps, dict) else None
            form = version in VERSIONS[:2] and isinstance(elicitation, dict) and (
                not elicitation or isinstance(elicitation.get('form'), dict))
            client = params.get('clientInfo')
            trusted = (options.trust_inspector_web and form and isinstance(client, dict)
                       and client.get('name') == 'mcp-inspector')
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
            elif pending or worker:
                data = failure('review_busy', '当前会话已有审阅，请结束后重试。')
            elif name == 'publish_result':
                data = receipts.get(args['request_id'], failure('unknown_request', '本会话未找到该发布结果。'))
            elif name == 'request_publish' and not options.isolated:
                data = failure('disabled', '正式发布尚未开放。')
            elif name in ('request_review', 'request_publish') and trusted:
                pending = Review(mid, args, publish=name == 'request_publish')
                worker = check(pending)
                continue
            elif name in ('request_review', 'request_publish'):
                data = handoff(options)
            else:
                data = invoke(options, name, args)
            if name == 'capabilities' and data.get('ok'):
                data.update(tools=[t['name'] for t in TOOLS], client_form=form, inspector_review=trusted, publish=trusted and options.isolated,
                            max_request_bytes=MAX_LINE, max_depth=MAX_DEPTH, timeout=options.timeout,
                            review_timeout=options.review_timeout)
            finish(mid, data)
        else:
            send(mid, error={'code': -32601, 'message': 'Unknown method'})


def finish(mid, data):
    send(mid, result={'content': [{'type': 'text', 'text': json.dumps(data, ensure_ascii=False)}],
                      'isError': not data.get('ok')})


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument('--isolated', action='store_true', help='Use the local sandbox card library')
    parser.add_argument('--trust-inspector-web', action='store_true',
                        help='Only for a local Inspector Web session controlled by the reviewer')
    parser.add_argument('--godot', default='godot')
    parser.add_argument('--draft-root', type=Path)
    parser.add_argument('--timeout', type=float, default=45)
    parser.add_argument('--review-timeout', type=int, default=45, choices=range(1, 301), metavar='SECONDS')
    options = parser.parse_args()
    if not 0 < options.timeout <= 300:
        parser.error('timeout must be positive and at most 300 seconds')
    run(options)
