#!/usr/bin/env python3
#!/usr/bin/env python3
"""MCP stdio server for changing Delete Fix automatic-debug model settings."""
import json
import os
from pathlib import Path
import sys

SETTINGS = Path.home() / 'Library/Application Support/Delete Fix/auto_debug_models.json'
PRIMARY = {'gpt-6-luna', 'gpt-6-sol', 'gpt-6-astra'}
FALLBACK = {'gemini-4-hydrogen-medium', 'gemini-4-hydrogen-high', 'gemini-pro-orchestrator-neon'}
DEFAULT = {'primaryModel': 'gpt-6-luna', 'primaryEffort': 'medium',
           'fallbackModel': 'gemini-4-hydrogen-medium'}


def read_settings():
    try:
        data = json.loads(SETTINGS.read_text(encoding='utf-8'))
    except (OSError, ValueError):
        data = {}
    if not isinstance(data, dict):
        data = {}
    return {
        'primaryModel': data.get('primaryModel') if data.get('primaryModel') in PRIMARY else DEFAULT['primaryModel'],
        'primaryEffort': data.get('primaryEffort') if data.get('primaryEffort') in {'low', 'medium', 'high'} else 'medium',
        'fallbackModel': data.get('fallbackModel') if data.get('fallbackModel') in FALLBACK else DEFAULT['fallbackModel'],
    }


def write_settings(args):
    current = read_settings()
    primary = args.get('primaryModel', current['primaryModel'])
    effort = args.get('primaryEffort', current['primaryEffort'])
    fallback = args.get('fallbackModel', current['fallbackModel'])
    if primary not in PRIMARY or effort not in {'low', 'medium', 'high'} or fallback not in FALLBACK:
        raise ValueError('Choose models and effort from the advertised supported options.')
    SETTINGS.parent.mkdir(parents=True, exist_ok=True)
    tmp = SETTINGS.with_suffix('.json.tmp')
    tmp.write_text(json.dumps({'primaryModel': primary, 'primaryEffort': effort,
                               'fallbackModel': fallback}, indent=2) + '\n', encoding='utf-8')
    os.chmod(tmp, 0o600)
    tmp.replace(SETTINGS)
    return read_settings()


TOOLS = [
    {'name': 'get_deletefix_auto_debug_models',
     'description': 'Read Delete Fix automatic-debug primary model, reasoning effort, and fallback model.',
     'inputSchema': {'type': 'object', 'properties': {}, 'additionalProperties': False}},
    {'name': 'set_deletefix_auto_debug_models',
     'description': 'Change Delete Fix automatic-debug models. Changes are shared with the app on this Mac.',
     'inputSchema': {'type': 'object', 'properties': {
         'primaryModel': {'type': 'string', 'enum': sorted(PRIMARY)},
         'primaryEffort': {'type': 'string', 'enum': ['low', 'medium', 'high']},
         'fallbackModel': {'type': 'string', 'enum': sorted(FALLBACK)},
     }, 'additionalProperties': False}},
]


def dispatch(message):
    method = message.get('method')
    params = message.get('params') or {}
    if method == 'initialize':
        return {'protocolVersion': params.get('protocolVersion', '2024-11-05'),
                'capabilities': {'tools': {}}, 'serverInfo': {'name': 'deletefix-model-settings', 'version': '1.0.0'}}
    if method == 'notifications/initialized':
        return None
    if method == 'ping':
        return {}
    if method == 'tools/list':
        return {'tools': TOOLS}
    if method == 'tools/call':
        name = params.get('name')
        args = params.get('arguments') or {}
        if name == 'get_deletefix_auto_debug_models':
            result = read_settings()
        elif name == 'set_deletefix_auto_debug_models':
            result = write_settings(args)
        else:
            raise ValueError('Unknown Delete Fix model settings tool')
        return {'content': [{'type': 'text', 'text': json.dumps(result, ensure_ascii=False)}]}
    raise ValueError(f'Unsupported MCP method: {method}')


def main():
    for line in sys.stdin:
        request = {}
        try:
            request = json.loads(line)
            result = dispatch(request)
            if 'id' in request and result is not None:
                response = {'jsonrpc': '2.0', 'id': request['id'], 'result': result}
        except Exception as exc:
            response = {'jsonrpc': '2.0', 'id': request.get('id'),
                        'error': {'code': -32602, 'message': str(exc)}}
        else:
            if 'id' not in request or result is None:
                continue
        sys.stdout.write(json.dumps(response, ensure_ascii=False) + '\n')
        sys.stdout.flush()


if __name__ == '__main__':
    main()
