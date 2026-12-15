#!/usr/bin/env python3
"""Build + queue only projects whose *committed* source is newer than the last build.

Safety rules (never force a fix while an AI/human is still editing):
  * Source freshness = git HEAD commit time vs last successful build time/HEAD.
  * Uncommitted tracked changes, a recent file edit, git index.lock or a running
    build for the project => status 'waiting' (skipped, retried later, never repaired).
  * A failed build while the project looks busy is 'waiting', not a failure.
  * A real failure writes a repair request for the Delete Fix OnlyChat fixer and
    is not retried for the same HEAD (no duplicate/competing repairs).
"""
import json
import os
import re
import subprocess
import time
from pathlib import Path

HOME = Path.home()
DF = HOME / '.deletefix'
MANIFEST = DF / 'projects.json'
STATE = DF / 'auto-update.json'
QUEUE = DF / 'install-queue.json'
LOGS = DF / 'logs'
REPAIR_DIR = DF / 'repair-requests'
QUIET_SECONDS = 60
BUILD_TIMEOUT = 45 * 60
DF_DEPLOY = HOME / '.local/bin/df-deploy'


def _git(root, *args):
    return subprocess.run(['/usr/bin/git', '-C', str(root), *args], capture_output=True, text=True, timeout=60)


def head_info(root):
    out = _git(root, 'log', '-1', '--format=%H %ct').stdout.split()
    return (out[0], int(out[1])) if len(out) == 2 else (None, 0)


def tracked_dirty(root):
    return [l for l in _git(root, 'status', '--porcelain').stdout.splitlines() if l and not l.startswith('??')]


IGNORED_DIRTY_PREFIXES = ('.deletefix/', 'build/', '.dart_tool/', '.build/')
IGNORED_DIRTY_DIRS = {'target', '__pycache__', '.dart_tool', '.build', '.deletefix', 'build', 'build_local_release'}


def _is_ignored_dirty(rel):
    """True for build/cache/agent-runtime byproducts that should not block or retrigger auto-update."""
    if any(rel.startswith(prefix) for prefix in IGNORED_DIRTY_PREFIXES):
        return True
    if rel.endswith('.pyc'):
        return True
    return any(part in IGNORED_DIRTY_DIRS for part in Path(rel).parts)


def latest_dirty_mtime(root):
    """Return max mtime of non-ignored modified/untracked files, or 0 if clean."""
    best = 0.0
    for line in _git(root, 'status', '--porcelain', '-uall').stdout.splitlines():
        rel = line[3:].split(' -> ')[-1].strip('"')
        if _is_ignored_dirty(rel):
            continue
        path = Path(root) / rel
        try:
            best = max(best, path.stat().st_mtime)
        except OSError:
            continue
    return best


def recently_edited(root, now=None, quiet=QUIET_SECONDS):
    """True when a non-ignored changed file was touched within `quiet` seconds."""
    now = now or time.time()
    if (Path(root) / '.git/index.lock').exists():
        return True
    dirty_mtime = latest_dirty_mtime(root)
    return dirty_mtime > 0 and (now - dirty_mtime) < quiet


def build_running(name):
    out = subprocess.run(['/usr/bin/pgrep', '-fl', f'{name}.sh|df-deploy {name}|df-deploy run {name}'],
                         capture_output=True, text=True).stdout
    return any('pgrep' not in l for l in out.splitlines())


SUCCESS_LOG_MARKERS = ('✓ 설치 readback 확인:', 'App installed:')


def _log_succeeded(path):
    """True when the tail of a deploy log contains an install-success marker."""
    try:
        with open(path, 'rb') as fp:
            fp.seek(0, os.SEEK_END)
            fp.seek(max(0, fp.tell() - 8192))
            tail = fp.read().decode('utf-8', errors='replace')
    except OSError:
        return False
    return any(marker in tail for marker in SUCCESS_LOG_MARKERS)


def reference_time(name, bundle):
    """Last known successful build time when no state exists yet."""
    best = 0
    try:
        for f in LOGS.glob(f'{name}-*.log'):
            try:
                if _log_succeeded(f):
                    best = max(best, f.stat().st_mtime)
            except OSError:
                continue
    except OSError:
        pass
    try:
        rows = json.loads(QUEUE.read_text()).values()
    except (OSError, ValueError):
        rows = ()
    for row in rows:
        try:
            if row.get('bundle') == bundle and row.get('state') == 'installed':
                best = max(best, Path(row['app']).stat().st_mtime)
        except (OSError, KeyError, TypeError):
            continue
    return best


def device_connected(udid):
    try:
        out = subprocess.run(['/usr/bin/xcrun', 'devicectl', 'list', 'devices'], capture_output=True,
                             text=True, timeout=30).stdout
    except (OSError, subprocess.SubprocessError):
        return False
    return any(udid in l and ' connected ' in l + ' ' for l in out.splitlines())


def installed_apps(udid):
    """Return installed bundle metadata on `udid`, or None if unreadable."""
    try:
        proc = subprocess.run(
            ['/usr/bin/xcrun', 'devicectl', 'device', 'info', 'apps', '--device', udid, '--json-output', '-'],
            capture_output=True, text=True, timeout=30,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if proc.returncode != 0:
        return None
    try:
        data = json.loads(proc.stdout)
    except (ValueError, TypeError):
        return None
    if not isinstance(data, dict):
        return None
    info = data.get('info')
    if isinstance(info, dict) and info.get('outcome') not in (None, 'success'):
        return None
    result = data.get('result')
    if not isinstance(result, dict):
        return None
    apps = result.get('apps')
    if not isinstance(apps, list):
        return None
    installed = {}
    for app in apps:
        if not isinstance(app, dict):
            return None
        bid = app.get('bundleIdentifier') or app.get('bundleID') or app.get('identifier')
        if isinstance(bid, str) and bid.strip():
            installed[bid.strip()] = {
                'version': app.get('version'),
                'bundleVersion': app.get('bundleVersion'),
            }
    return installed


def source_release_version(root):
    """Read a Flutter source version used by the iOS install version guard."""
    try:
        text = (Path(root) / 'pubspec.yaml').read_text()
    except OSError:
        return None
    match = re.search(r'(?m)^version:\s*([0-9]+(?:\.[0-9]+){1,2}\+[0-9]+)\s*(?:#.*)?$', text)
    return match.group(1) if match else None


TRANSIENT_RC = (66, 75, 124)
MAX_TRANSIENT_RETRIES = 3
REAL_ERROR_MARKERS = ('error:', '✗', 'BUILD FAILED', 'FAILED', 'Exception')
DEVICE_DISCONNECT_MARKERS = (
    'CoreDeviceError error 3002',
    'IXRemoteErrorDomain error 6',
    'Connection with the remote side was unexpectedly closed',
    'Connection interrupted',
    'kAMDRemoteConnectError',
    '0xE8000112',
)


def is_device_disconnect_after_build(log_text):
    text = str(log_text or '')
    built = ('Signed artifact:' in text or '✓ Built ' in text or 'BUILD SUCCEEDED' in text)
    if not built:
        return False
    install_phase = ('devicectl' in text or 'Failed to install the app on the device' in text
                     or 'iPhone 설치 시작' in text or 'install-app' in text)
    if not install_phase:
        return False
    return any(marker in text for marker in DEVICE_DISCONNECT_MARKERS)


def is_transient(rc, log_text):
    """Phone/storage/timeouts or an empty log are not evidence of a code failure."""
    if is_storage_preflight_failure(log_text) or is_device_disconnect_after_build(log_text):
        return True
    if rc in TRANSIENT_RC and not any(m in log_text for m in ('error:', 'BUILD FAILED')):
        return True
    return not any(m in log_text for m in REAL_ERROR_MARKERS)


def is_storage_preflight_failure(log_text):
    text = str(log_text or '')
    return '용량 부족:' in text or bool(re.search(
        r'(?:storage[- ]guard|disk|storage).{0,100}(?:preflight|insufficient|not enough|free space|reserve|capacity)|'
        r'(?:insufficient|not enough|free space).{0,100}(?:disk|storage|GiB|GB)|'
        r'(?:required|requires|need).{0,60}\d+(?:\.\d+)?\s*(?:GiB|GB).{0,60}(?:free|available|reserve)',
        text,
        re.IGNORECASE | re.DOTALL,
    ))


def recover_inactive_build_outputs(project_name):
    """Remove age-qualified, idle build outputs for this project, then all stale outputs if still 0."""
    total_freed = 0
    for cmd in (
        [str(DF_DEPLOY), 'clean-byproducts', '--days', '0.5', '--project', project_name, '--json'],
        [str(DF_DEPLOY), 'clean-byproducts', '--days', '1', '--json'],
    ):
        try:
            result = subprocess.run(cmd, capture_output=True, text=True, timeout=180)
            payload = json.loads(result.stdout) if result.returncode == 0 else {}
            freed_bytes = payload.get('freed_bytes', 0) if isinstance(payload, dict) else 0
            if isinstance(freed_bytes, (int, float)) and freed_bytes > 0:
                total_freed += int(freed_bytes)
                if total_freed >= 1024 ** 3:
                    break
        except (OSError, ValueError, subprocess.SubprocessError, TypeError):
            continue
    return total_freed


def load_state():
    try:
        return json.loads(STATE.read_text())
    except (OSError, ValueError):
        return {}


def save_state(state):
    DF.mkdir(parents=True, exist_ok=True)
    tmp = STATE.with_suffix('.tmp')
    tmp.write_text(json.dumps(state, indent=2, ensure_ascii=False))
    os.replace(tmp, STATE)


def is_stale(entry, head, head_time, ref_time, dirty_mtime=0):
    if entry.get('built_head'):
        if entry['built_head'] != head:
            return True
        last_built = max(entry.get('built_at', 0), ref_time)
        return dirty_mtime > last_built
    return max(head_time, dirty_mtime) > ref_time


def decide(name, project, entry, now=None, installed_cache=None):
    """Return (action, reason). action in skip|waiting|build|failed-known."""
    root = project['rootPath']
    if project.get('platform') not in ('ios', 'native_ios') or not project.get('deviceId'):
        return 'skip', 'not an iOS project with a device'
    bundle_id = (project.get('bundleId') or '').strip()
    if not bundle_id:
        return 'skip', 'missing bundleId'
    if not os.path.isdir(root):
        return 'skip', 'source path missing'
    head, head_time = head_info(root)
    if not head:
        return 'skip', 'no git history'
    dirty_mtime = latest_dirty_mtime(root)
    ref_time = reference_time(name, bundle_id)
    if not is_stale(entry, head, head_time, ref_time, dirty_mtime=dirty_mtime):
        return 'skip', 'up to date'
    failed_at = entry.get('failed_at', entry.get('checkedAt', 0))
    if entry.get('failed_head') == head and dirty_mtime <= failed_at:
        return 'failed-known', 'already failed for this commit; waiting for a new commit'
    device_id = project['deviceId']
    if not device_connected(device_id):
        return 'waiting', 'iPhone not connected (devicectl)'
    if installed_cache is not None and device_id in installed_cache:
        apps = installed_cache[device_id]
    else:
        apps = installed_apps(device_id)
        if installed_cache is not None:
            installed_cache[device_id] = apps
    if apps is None:
        return 'waiting', 'cannot read installed apps on iPhone (devicectl)'
    if bundle_id not in apps:
        return 'skip', f'not installed on iPhone ({bundle_id})'
    if build_running(name) or recently_edited(root, now):
        return 'waiting', 'project is being edited/built right now'
    source_version = source_release_version(root)
    installed = apps[bundle_id]
    installed_version = installed.get('version')
    installed_build = installed.get('bundleVersion')
    if source_version and installed_version and installed_build \
            and source_version == f'{installed_version}+{installed_build}':
        return 'skip', f'installed version {source_version} matches source; no newer app build'
    return 'build', head


def retire_pending_repair_requests(name, keep_head=None):
    if not REPAIR_DIR.is_dir():
        return
    short_keep = (keep_head or '')[:8]
    for candidate in REPAIR_DIR.glob(f'{name}-*.json'):
        if candidate.name.endswith('.handled.json'):
            continue
        if short_keep and candidate.name == f'{name}-{short_keep}.json':
            continue
        try:
            candidate.rename(candidate.with_name(candidate.stem + '.handled.json'))
        except OSError:
            pass


def write_repair_request(name, project, head, log):
    REPAIR_DIR.mkdir(parents=True, exist_ok=True)
    tail = ''
    try:
        tail = '\n'.join(Path(log).read_text(errors='replace').splitlines()[-60:])
    except OSError:
        pass
    path = REPAIR_DIR / f'{name}-{head[:8]}.json'
    path.write_text(json.dumps({
        'project': name, 'projectRoot': project['rootPath'], 'head': head, 'log': str(log),
        'engine': 'onlychat', 'createdAt': int(time.time()),
        'bundleId': project.get('bundleId'), 'deviceId': project.get('deviceId'),
        'nativeIos': project.get('platform') == 'native_ios',
        'initialPrompt': f'Delete Fix 자동 업데이트 빌드가 실패했습니다. 프로젝트: {name}. 로그 끝부분:\n{tail}',
    }, ensure_ascii=False, indent=2))
    return path


def notify(title, message):
    subprocess.run(['/usr/bin/osascript', '-e',
                    f'display notification {json.dumps(message)} with title {json.dumps(title)}'],
                   capture_output=True, timeout=10)


def run_once(log=print):
    try:
        projects = json.loads(MANIFEST.read_text()).get('projects', {})
    except (OSError, ValueError):
        return {}
    state = load_state()
    results = {}
    installed_cache = {}
    for name, project in projects.items():
        entry = state.setdefault(name, {})
        action, reason = decide(name, project, entry, installed_cache=installed_cache)
        entry['status'], entry['reason'], entry['checkedAt'] = action, reason, int(time.time())
        results[name] = (action, reason)
        if action != 'build':
            if action == 'skip':
                entry.pop('failed_head', None)
                entry.pop('failed_at', None)
                entry.pop('transient', None)
                retire_pending_repair_requests(name)
            log(f'auto-update {name}: {action} ({reason})')
            continue
        head = reason
        log(f'auto-update {name}: building committed HEAD {head[:8]}')
        before = set(LOGS.glob(f'{name}-*.log'))
        try:
            rc = subprocess.run([str(DF_DEPLOY), 'run', name], capture_output=True, timeout=BUILD_TIMEOUT).returncode
        except subprocess.TimeoutExpired:
            rc = 124
        new_logs = sorted(set(LOGS.glob(f'{name}-*.log')) - before, key=lambda p: p.stat().st_mtime)
        build_log = new_logs[-1] if new_logs else ''
        log_text = Path(build_log).read_text(errors='replace') if build_log else ''
        if rc not in (0, 75) and is_storage_preflight_failure(log_text) \
                and head_info(project['rootPath'])[0] == head \
                and not recently_edited(project['rootPath']) and not build_running(name):
            freed_bytes = recover_inactive_build_outputs(name)
            if freed_bytes:
                log(f'auto-update {name}: reclaimed {freed_bytes} bytes of inactive build output; retrying once')
                before_retry = set(LOGS.glob(f'{name}-*.log'))
                try:
                    rc = subprocess.run([str(DF_DEPLOY), 'run', name], capture_output=True,
                                        timeout=BUILD_TIMEOUT).returncode
                except subprocess.TimeoutExpired:
                    rc = 124
                new_logs = sorted(set(LOGS.glob(f'{name}-*.log')) - before_retry, key=lambda p: p.stat().st_mtime)
                if new_logs:
                    build_log = new_logs[-1]
                    log_text = Path(build_log).read_text(errors='replace')
            else:
                log(f'auto-update {name}: no inactive project build output was safe to reclaim')
        # exit 75 = queued as pending (phone not reachable): not a build failure.
        if rc in (0, 75):
            entry['built_head'] = head
            entry['built_at'] = int(time.time())
            entry.pop('failed_head', None)
            entry.pop('failed_at', None)
            entry.pop('transient', None)
            retire_pending_repair_requests(name)
            entry['status'] = 'built' if rc == 0 else 'built-pending-install'
            log(f'auto-update {name}: {entry["status"]}')
        elif recently_edited(project['rootPath']) or head_info(project['rootPath'])[0] != head:
            entry['status'] = 'waiting'
            entry['reason'] = 'build failed while project was changing; not repairing'
            log(f'auto-update {name}: {entry["reason"]}')
        elif is_transient(rc, log_text) \
                and entry.get('transient', 0) + 1 < MAX_TRANSIENT_RETRIES:
            entry['transient'] = entry.get('transient', 0) + 1
            entry['status'] = 'waiting'
            entry['reason'] = f'transient failure rc={rc} (attempt {entry["transient"]}); retrying later, no repair'
            log(f'auto-update {name}: {entry["reason"]}')
        elif is_storage_preflight_failure(log_text):
            entry['status'] = 'blocked-capacity'
            entry['reason'] = 'disk capacity preflight blocked build; clean disk and retry later without code repair'
            entry.pop('failed_head', None)
            entry.pop('failed_at', None)
            log(f'auto-update {name}: {entry["reason"]}')
        elif is_device_disconnect_after_build(log_text):
            entry['status'] = 'waiting-device'
            entry['reason'] = 'signed build succeeded but iPhone CoreDevice connection dropped mid-install; retry install without code repair'
            entry.pop('failed_head', None)
            entry.pop('failed_at', None)
            log(f'auto-update {name}: {entry["reason"]}')
        else:
            entry['failed_head'] = head
            entry['failed_at'] = int(time.time())
            entry['status'] = 'failed'
            req = write_repair_request(name, project, head, build_log)
            log(f'auto-update {name}: FAILED rc={rc}; OnlyChat repair request {req}')
            notify('Delete Fix 자동 업데이트 실패', f'{name}: OnlyChat 수리 요청 생성')
        save_state(state)
    save_state(state)
    return results


if __name__ == '__main__':
    import sys
    if '--dry-run' in sys.argv:
        installed_cache = {}
        for n, p in json.loads(MANIFEST.read_text()).get('projects', {}).items():
            print(n, decide(n, p, load_state().get(n, {}), installed_cache=installed_cache))
    else:
        run_once()
