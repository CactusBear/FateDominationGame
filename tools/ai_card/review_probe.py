"""Read-only MCP stdio demonstration. No card access or authorization tokens."""
import argparse
import json
import queue
import sys
import threading
import time
import uuid

DIFF = ('仅演示，不写入。修改虚构攻击牌「试鸣」\n'
        '目标 demo/attack/试鸣.json，基准 v1 → 草稿 v2，检查环境 demo-1\n'
        '费用 2 → 3，图片 old.png → new.png\n'
        '警告：图片仅为示例。未验证：实际加载与对局。')
TOOL = {'name': 'review_demo', 'description': '审阅固定差异，仅回显回应，不写入。',
        'inputSchema': {'type': 'object', 'properties': {}, 'additionalProperties': False}}
VERSIONS = ('2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05')


def send(**message):
    print(json.dumps({'jsonrpc': '2.0', **message}), flush=True)


def finish(call, outcome):
    print('review_demo:', outcome, file=sys.stderr, flush=True)
    text = f'{DIFF}\n回应：{outcome}。未授权，未写入。'
    if outcome not in ('accept', 'decline', 'cancel'):
        text += ' 如需继续，请在制卡器重新审阅上述差异。'
    send(id=call, result={'content': [{'type': 'text', 'text': text}],
                          'isError': outcome == 'invalid_arguments'})


def read_input(inbox):
    for line in sys.stdin.buffer:
        try:
            msg = json.loads(line)
        except ValueError:
            inbox.put(None)
        else:
            inbox.put(msg)
    inbox.put(EOFError)


def run(timeout):
    inbox = queue.Queue()
    threading.Thread(target=read_input, args=(inbox,), daemon=True).start()
    supported = False
    pending = None
    while True:
        if pending:
            call, request, deadline = pending
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                pending = None
                finish(call, 'timeout')
                continue
        try:
            msg = inbox.get(timeout=remaining if pending else None)
        except queue.Empty:
            continue
        if msg is EOFError:
            return
        if not isinstance(msg, dict) or msg.get('jsonrpc') != '2.0':
            send(id=None, error={'code': -32600, 'message': 'Invalid request'})
            continue
        mid, method, params = msg.get('id'), msg.get('method'), msg.get('params', {})
        if not isinstance(params, dict):
            send(id=mid, error={'code': -32602, 'message': 'Invalid params'})
            continue
        if 'method' not in msg:
            if pending and mid == request:
                pending = None
                result = msg.get('result')
                action = result.get('action') if isinstance(result, dict) else None
                if time.monotonic() >= deadline:
                    action = 'timeout'
                elif 'error' in msg or action not in ('accept', 'decline', 'cancel'):
                    action = 'unavailable'
                elif action == 'accept' and (
                    result.get('content') != {'reviewed': True}
                    or result['content']['reviewed'] is not True
                ):
                    action = 'unconfirmed'
                finish(call, action)
        elif mid is None:
            if method == 'notifications/cancelled' and pending and params.get('requestId') == call:
                pending = None
                send(method='notifications/cancelled', params={'requestId': request})
        elif method == 'initialize':
            version = params.get('protocolVersion')
            if version not in VERSIONS:
                version = VERSIONS[0]
            caps = params.get('capabilities', {})
            form = caps.get('elicitation') if isinstance(caps, dict) else None
            supported = (version in VERSIONS[:2] and isinstance(form, dict)
                         and (not form or isinstance(form.get('form'), dict)))
            print(version, 'form:', supported, file=sys.stderr, flush=True)
            send(id=mid, result={'protocolVersion': version, 'capabilities': {'tools': {}},
                                 'serverInfo': {'name': 'card-review-demo', 'version': '1.0'}})
        elif method == 'ping':
            send(id=mid, result={})
        elif method == 'tools/list':
            send(id=mid, result={'tools': [TOOL]})
        elif method == 'tools/call' and params.get('name') == TOOL['name']:
            if params.get('arguments', {}) != {} or params.keys() - {'name', 'arguments', '_meta'}:
                finish(mid, 'invalid_arguments')
            elif not supported or pending:
                finish(mid, 'busy' if pending else 'unsupported')
            else:
                request = uuid.uuid4().hex
                pending = (mid, request, time.monotonic() + timeout)
                send(id=request, method='elicitation/create', params={
                    'message': DIFF + '\n是否同意这份演示差异？',
                    'requestedSchema': {'type': 'object', 'required': ['reviewed'],
                                        'properties': {'reviewed': {'type': 'boolean',
                                                                    'title': '我已审阅并同意'}}}})
        else:
            send(id=mid, error={'code': -32601, 'message': 'Unknown method or tool'})


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--timeout', type=int, default=45, choices=range(1, 301), metavar='SECONDS')
    run(parser.parse_args().timeout)
