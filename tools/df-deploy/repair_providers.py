"""Read-only recovery routes backed by the Mac's existing cloud accounts."""
from __future__ import annotations

import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import time
import urllib.request

_ONLY_CHAT = 'http://127.0.0.1:8899'
_HTTP = urllib.request.build_opener(urllib.request.ProxyHandler({}))
_RESPONSE_SCHEMA = (
    'Return only one JSON object with string fields "summary" and "patch". '
    'Use a standard unified git diff for existing source files with a/ and b/ paths. '
    'Return an empty patch if there is no safe fix. Read only. Do not apply edits, '
    'build, install, change Git state, or launch other agents.'
)
APPLE_LOGIN_MARKER = '[DELETEFIX_USER_ACTION:APPLE_DEVELOPER_LOGIN]'
_MODEL = re.compile(r'^gpt-[0-9][a-z0-9.-]*$', re.IGNORECASE)


def unavailable(error: str) -> bool:
    return bool(re.search(
        r'quota|resource.exhausted|rate.limit|\b429\b|\b503\b|'
        r'not found|unavailable|connection refused|failed to launch|timeout|'
        r'not logged in|no active session|cannot find|찾지 못했습니다',
        error, re.IGNORECASE,
    ))


def _outcome(model: str, *, error: str = '', response: str = '') -> dict:
    return {'ok': not error, 'model': model, 'error': error, 'response': response}


def _request(path: str, payload: dict | None = None) -> urllib.request.Request:
    headers = {'Accept': 'text/event-stream' if payload is not None else 'application/json'}
    data = None
    if payload is not None:
        headers['Content-Type'] = 'application/json'
        data = json.dumps(payload).encode()
    return urllib.request.Request(_ONLY_CHAT + path, data=data, headers=headers)


def router_proposal(*, project_root: str, prompt: str, timeout_seconds: int,
                    model: str | None = None, effort: str = 'low') -> dict:
    name = 'Only Chat Account Router'
    try:
        with _HTTP.open(_request('/api/status'), timeout=4) as reply:
            status = json.load(reply)
        if not isinstance(status, dict):
            return _outcome(name, error='Only Chat Account Router unavailable: invalid status')
        readiness = status.get('accountRouterReadiness') or {}
        models = status.get('routerModels') or []
        selected = model or next((m for m in models if isinstance(m, str) and _MODEL.fullmatch(m)), None)
        if (not selected or not isinstance(readiness, dict)
                or readiness.get('connected') is not True or readiness.get('available') is False):
            return _outcome(name, error='Only Chat Account Router unavailable: no eligible configured GPT route')
        name = f'Only Chat Account Router · {selected}'
        payload = {
            'prompt': f'{prompt}\n\n{_RESPONSE_SCHEMA}',
            'sessionId': f'session_{time.time_ns() // 1000}',
            'modelSelection': f'account-router:{selected}',
            'reasoningEffort': effort,
            'workspaceDir': project_root,
            'workspaceReadApproval': True,
            'fullAccess': False,
            'toolProfile': 'file-read',
            'approvalPolicy': 'read-only',
            'allowedTools': ['read_file'],
        }
        response_parts = []
        completed = terminated = False
        deadline = time.monotonic() + timeout_seconds
        with _HTTP.open(_request('/api/turn', payload), timeout=min(timeout_seconds, 30)) as reply:
            for raw in reply:
                if time.monotonic() > deadline:
                    return _outcome(name, error='Only Chat Account Router timeout')
                if not raw.startswith(b'data:'):
                    continue
                data = raw[5:].strip()
                if data == b'[DONE]':
                    terminated = True
                    break
                event = json.loads(data)
                if not isinstance(event, dict):
                    continue
                kind = event.get('type')
                if kind == 'error':
                    return _outcome(name, error=f'Only Chat Account Router unavailable: {event.get("category", "provider_failure")}')
                if kind == 'tool_approval_required':
                    return _outcome(name, error='Only Chat Account Router unavailable: unexpected tool approval')
                if kind == 'message_delta' and isinstance(event.get('delta'), str):
                    response_parts.append(event['delta'])
                if kind == 'turn_complete':
                    completed = True
        if completed and terminated:
            return _outcome(name, response=''.join(response_parts))
        return _outcome(name, error='Only Chat Account Router unavailable: incomplete response')
    except (OSError, ValueError) as exc:
        return _outcome(name, error=f'Only Chat Account Router unavailable: {exc}')


def codex_proposal(*, project_root: str, prompt: str, timeout_seconds: int, env: dict,
                   model: str = 'gpt-6-luna', effort: str = 'medium') -> dict:
    name = 'ChatGPT · signed-in Codex'
    binary = shutil.which('codex', path=env.get('PATH'))
    if not binary:
        embedded = Path('/Applications/ChatGPT.app/Contents/Resources/codex')
        if embedded.is_file():
            binary = str(embedded)
    if not binary:
        return _outcome(name, error='Signed-in ChatGPT fallback unavailable: Codex CLI not found')
    child_env = {key: value for key, value in env.items() if key not in {
        'OPENAI_API_KEY', 'CODEX_API_KEY', 'OPENAI_BASE_URL', 'OPENAI_ORGANIZATION',
        'OPENAI_PROJECT', 'CODEX_THREAD_ID', 'CODEX_SESSION_ID',
    }}
    try:
        login = subprocess.run([binary, 'login', 'status'], env=child_env, cwd=project_root,
                               capture_output=True, text=True, timeout=8)
        if login.returncode != 0 or 'logged in using chatgpt' not in (login.stdout + login.stderr).lower():
            return _outcome(name, error='Signed-in ChatGPT fallback unavailable: no ChatGPT session')
        run = subprocess.run(
            [binary, '-a', 'never', '-c', 'model_provider="openai"', 'exec',
             '--ignore-user-config', '--ephemeral',
             '--model', model, '--reasoning-effort', effort,
             '--sandbox', 'read-only', '--json', '-'],
            cwd=project_root, env=child_env, input=f'{prompt}\n\n{_RESPONSE_SCHEMA}',
            capture_output=True, text=True, timeout=timeout_seconds,
        )
        final = ''
        completed = False
        for line in run.stdout.splitlines():
            try:
                event = json.loads(line)
            except ValueError:
                continue
            if not isinstance(event, dict):
                continue
            if event.get('type') == 'turn.completed':
                completed = True
            if event.get('type') == 'item.completed' and event.get('item', {}).get('type') == 'agent_message':
                final = event['item'].get('text', '')
        if run.returncode or not completed:
            return _outcome(name, error=f'Signed-in ChatGPT CLI failed (exit {run.returncode})')
        return _outcome(name, response=final)
    except (OSError, subprocess.TimeoutExpired) as exc:
        return _outcome(name, error=f'Signed-in ChatGPT fallback unavailable: {exc}')


def apply_proposal(project_root: str, response: str) -> str:
    raw = response.strip()
    if raw.startswith('```json\n') and raw.endswith('\n```'):
        raw = raw[8:-4].strip()
    proposed = json.loads(raw)
    if not isinstance(proposed, dict) or not isinstance(proposed.get('patch'), str):
        raise ValueError('Invalid repair proposal')
    summary, patch = str(proposed.get('summary') or '').strip(), proposed['patch']
    if not patch.strip() or APPLE_LOGIN_MARKER in summary:
        return summary
    if len(patch) > 160000 or re.search(
        r'^(?:new file mode|deleted file mode|old mode|new mode|rename |copy |Binary files|GIT binary patch)',
        patch, re.MULTILINE,
    ):
        raise ValueError('Repair proposal must edit existing text files only')
    root = Path(project_root).resolve()
    stats = subprocess.run(['git', 'apply', '--numstat', '-z', '-'], cwd=root,
                           input=patch, text=True, capture_output=True, check=True, timeout=15)
    paths = []
    for row in stats.stdout.split('\0'):
        if not row:
            continue
        _, _, name = row.split('\t', 2)
        relative = PurePosixPath(name)
        file = root / relative
        if (not name or relative.is_absolute() or any(part.startswith('.') for part in relative.parts)
                or not file.is_file() or file.resolve() != file):
            raise ValueError('Repair proposal has an unsupported path')
        paths.append(name)
    if not paths:
        raise ValueError('Repair proposal contains no text edits')
    subprocess.run(['git', 'ls-files', '--error-unmatch', '--', *paths],
                   cwd=root, capture_output=True, check=True, timeout=15)
    coordinator = Path.home() / '.codex/bin/agent-coord'
    lease_id = None
    if coordinator.is_file():
        owner = f'deletefix-repair-{os.getpid()}'
        lease = subprocess.run(
            [str(coordinator), 'claim', '--repo', str(root), '--mode', 'edit',
             '--task', 'deletefix-provider-fallback', '--owner', owner,
             '--pid', str(os.getpid()), '--paths', *paths],
            capture_output=True, text=True, check=True, timeout=15,
        )
        lease_id = json.loads(lease.stdout)['lease_id']
    try:
        for flags in (['--check'], []):
            subprocess.run(['git', 'apply', *flags, '-'], cwd=root, input=patch, text=True,
                           capture_output=True, check=True, timeout=15)
    finally:
        if lease_id:
            subprocess.run([str(coordinator), 'release', lease_id],
                           capture_output=True, timeout=15)
    return summary
