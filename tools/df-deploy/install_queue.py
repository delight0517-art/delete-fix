#!/usr/bin/env python3
"""Durable latest-candidate installs; no source leases or artifact copies."""
import argparse
import contextlib
import fcntl
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import time
import uuid

HOME = Path(os.environ.get('DF_HOME', str(Path.home() / '.deletefix')))
CONNECTION_RETRY_SECONDS = 20

@contextlib.contextmanager
def locked(name):
    HOME.mkdir(parents=True, exist_ok=True)
    with (HOME / name).open('a+') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def read():
    path = HOME / 'install-queue.json'
    return json.loads(path.read_text()) if path.exists() else {}


def save(rows):
    fd, name = tempfile.mkstemp(dir=HOME, prefix='.install-queue-')
    try:
        with os.fdopen(fd, 'w') as stream:
            json.dump(rows, stream, indent=2)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(name, HOME / 'install-queue.json')
        directory = os.open(HOME, os.O_RDONLY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
    finally:
        if os.path.exists(name):
            os.unlink(name)


def version(value):
    if not re.fullmatch(r'\d+(\.\d+)*', value):
        raise ValueError('Uncomparable version/build: ' + value)
    return tuple(int(n) for n in value.split('.'))


def compare(a, b):
    for field in ('version', 'build'):
        av, bv = version(a[field]), version(b[field])
        size = max(len(av), len(bv))
        av, bv = av + (0,) * (size-len(av)), bv + (0,) * (size-len(bv))
        if av != bv:
            return 1 if av > bv else -1
    return 0


def candidate(app, bundle):
    app = Path(app).resolve()
    with (app / 'Info.plist').open('rb') as stream:
        info = plistlib.load(stream)
    if info.get('CFBundleIdentifier') != bundle:
        raise ValueError('Candidate bundle mismatch')
    subprocess.run(['/usr/bin/codesign', '--verify', '--deep', '--strict', str(app)], check=True, timeout=60)
    executable = (app / info['CFBundleExecutable']).resolve()
    if not executable.is_relative_to(app):
        raise ValueError('Executable outside candidate')
    row = dict(app=str(app), bundle=bundle,
               version=str(info['CFBundleShortVersionString']),
               build=str(info['CFBundleVersion']),
               executableSha256=hashlib.sha256(executable.read_bytes()).hexdigest())
    compare(row, row)
    return row


def enqueue(app, bundle, device):
    row = candidate(app, bundle)
    row.update(device=device, revision=uuid.uuid4().hex, state='pending')
    key = device + ':' + bundle
    with locked('install-queue.lock'):
        rows = read()
        old = rows.get(key)
        if old:
            order = compare(row, old)
            if order < 0:
                raise ValueError('Older candidate rejected; newest registration preserved')
            if order == 0 and row['executableSha256'] != old['executableSha256']:
                raise ValueError('Changed binary needs a newer version/build')
        rows[key] = row
        save(rows)
    print(json.dumps(row))
    return row


def connected_groups():
    with tempfile.NamedTemporaryFile(suffix='.json') as output:
        # devicectl can stall when CoreDevice is refreshing a paired phone.
        # Give it a bounded device-side timeout too, so callers do not sit for
        # 30 seconds before the queue watcher can process another event.
        result = subprocess.run(['xcrun', 'devicectl', 'list', 'devices', '--timeout', '8', '--json-output', output.name], capture_output=True, timeout=12)
        if result.returncode:
            raise RuntimeError('Cannot read device connection state')
        data = json.loads(Path(output.name).read_text())
    groups = []
    for device in data.get('result', {}).get('devices', []):
        if device.get('connectionProperties', {}).get('tunnelState') == 'connected':
            ids = set(filter(None, [device.get('identifier'), device.get('hardwareProperties', {}).get('udid')]))
            if not ids:
                continue
            overlaps = [group for group in groups if group & ids]
            if overlaps:
                merged = ids.union(*overlaps)
                groups = [group for group in groups if group not in overlaps]
                groups.append(merged)
            else:
                groups.append(ids)
    return groups


def connected():
    return set().union(*connected_groups())


def installed_versions(device):
    result = subprocess.run(
        ['xcrun', 'devicectl', 'device', 'info', 'apps', '--device', device, '--json-output', '-'],
        capture_output=True, timeout=30,
    )
    if result.returncode:
        raise RuntimeError('Cannot read installed app versions')
    data = json.loads(result.stdout)
    return {
        app['bundleIdentifier']: {'version': str(app['version']), 'build': str(app['bundleVersion'])}
        for app in data.get('result', {}).get('apps', [])
        if app.get('bundleIdentifier') and app.get('version') is not None and app.get('bundleVersion') is not None
    }


def _reconcile_installed(rows, device_groups):
    """Queue newer signed artifacts for apps already registered to online devices."""
    for aliases in device_groups:
        registered = {}
        for row in rows.values():
            if row.get('device') in aliases and row.get('state') == 'installed':
                registered.setdefault(row['bundle'], []).append(row)

        for bundle, app_rows in registered.items():
            if any(row.get('bundle') == bundle and row.get('device') in aliases
                   and row.get('state') in ('pending', 'blocked') for row in rows.values()):
                continue

            baseline = app_rows[0]
            for row in app_rows[1:]:
                if compare(row, baseline) > 0:
                    baseline = row

            try:
                actual = installed_versions(baseline['device']).get(bundle)
                if actual is not None:
                    compare(actual, actual)  # Reject uncomparable device version strings.
            except (ValueError, OSError, RuntimeError, subprocess.SubprocessError):
                continue
            # A deleted app is not silently reinstalled. Only update apps that
            # are still present on the connected device.
            if actual is None:
                continue

            newer = None
            for row in app_rows:
                try:
                    current = candidate(row['app'], bundle)
                except (ValueError, OSError, subprocess.SubprocessError):
                    continue
                if compare(current, actual) > 0 and (newer is None or compare(current, newer) > 0):
                    newer = current

            with locked('install-queue.lock'):
                latest = read()
                # A concurrent producer or another device row may have advanced
                # this bundle since the snapshot. Never replace pending work.
                if any(row.get('bundle') == bundle and row.get('device') in aliases
                       and row.get('state') in ('pending', 'blocked') for row in latest.values()):
                    continue
                latest_rows = [row for row in latest.values()
                               if row.get('bundle') == bundle and row.get('device') in aliases
                               and row.get('state') == 'installed']
                if not latest_rows:
                    continue
                target = latest_rows[0]
                for row in latest_rows[1:]:
                    if compare(row, target) > 0:
                        target = row
                target_device = target['device']
                readback_changed = False
                for row in latest_rows:
                    if compare(row, actual) != 0:
                        row['version'] = actual['version']
                        row['build'] = actual['build']
                        row['executableSha256'] = ''
                        readback_changed = True
                if newer is not None:
                    key = target_device + ':' + bundle
                    existing = latest.get(key)
                    if existing and compare(newer, existing) <= 0:
                        if readback_changed:
                            save(latest)
                        continue
                    queued = dict(newer)
                    queued.update(device=target_device, revision=uuid.uuid4().hex, state='pending')
                    latest[key] = queued
                    save(latest)
                elif readback_changed:
                    save(latest)
                    continue
                else:
                    continue
            print(json.dumps(queued))


def drain():
    if _drain_once():
        # Bonjour can report the reconnect before the installer reports the failure.
        time.sleep(CONNECTION_RETRY_SECONDS)
        _drain_once()


def _drain_once():
    retry_after_connection_error = False
    # Serialize installers only; publishing newer candidates remains possible.
    with locked('install-queue-runner.lock'):
        with locked('install-queue.lock'):
            rows = read()
        if not any(row.get('state') in ('pending', 'blocked', 'installed') for row in rows.values()):
            return
        try:
            device_groups = connected_groups()
        except (RuntimeError, subprocess.TimeoutExpired) as error:
            # A transient CoreDevice failure must not crash the launch agent or
            # turn a valid candidate into a failed install. Leave it queued for
            # the next device event and make the reason visible to CLI callers.
            reason = 'device connection check timed out' if isinstance(error, subprocess.TimeoutExpired) else str(error)
            label = 'Install queue remains pending' if any(
                row.get('state') in ('pending', 'blocked') for row in rows.values()
            ) else 'Registered install candidates remain unchanged'
            print(f'{label}: {reason}')
            return
        online = set().union(*device_groups)
        _reconcile_installed(rows, device_groups)
        with locked('install-queue.lock'):
            rows = read()
            for row in rows.values():
                if row['device'] not in online and row['state'] == 'blocked':
                    row['state'] = 'pending'
            save(rows)
        for key, row in rows.items():
            if row['device'] not in online or row['state'] != 'pending':
                continue
            if row.get('connectionRetryAfter', 0) > time.time():
                continue
            retry_after = None
            try:
                current = candidate(row['app'], row['bundle'])
                if compare(current, row) > 0:
                    # A build replaced the same output path while the phone was away.
                    enqueue(row['app'], row['bundle'], row['device'])
                    continue
                if compare(current, row) != 0 or current['executableSha256'] != row['executableSha256']:
                    raise ValueError('Candidate changed without a newer build; install refused')
                with locked('install-queue.lock'):
                    latest = read().get(key)
                    if not latest or latest['revision'] != row['revision']:
                        continue
                env = dict(os.environ, DELETEFIX_QUEUE_EXECUTION='1')
                with tempfile.TemporaryFile(mode='w+t', encoding='utf-8', errors='replace') as output:
                    try:
                        result = subprocess.run(
                            [str(Path(__file__).with_name('df-deploy')), 'install-app', '--app', row['app'],
                             '--bundle', row['bundle'], '--device', row['device']],
                            env=env, timeout=600, stdout=output, stderr=subprocess.STDOUT,
                        )
                    finally:
                        output.seek(0)
                        transcript = output.read()
                        if transcript:
                            print(transcript, end='', flush=True)
                state = 'installed' if result.returncode == 0 else 'blocked'
                detail = 'guarded installer exit ' + str(result.returncode)
                if result.returncode == 3 and ('kAMDRemoteConnectError' in transcript or '0xE8000112' in transcript):
                    state, detail = 'pending', 'CoreDevice connection failed; waiting to retry'
                    retry_after = time.time() + CONNECTION_RETRY_SECONDS
            except (ValueError, OSError, subprocess.SubprocessError) as error:
                state, detail = 'blocked', str(error)
            with locked('install-queue.lock'):
                latest = read()
                if latest.get(key, {}).get('revision') == row['revision']:
                    current = latest[key]
                    current.update(state=state, detail=detail)
                    if retry_after is not None:
                        if 'connectionRetryAfter' not in current:
                            retry_after_connection_error = True
                        current['connectionRetryAfter'] = retry_after
                    else:
                        current.pop('connectionRetryAfter', None)
                    save(latest)
    return retry_after_connection_error


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['enqueue', 'drain', 'list'])
    parser.add_argument('--app')
    parser.add_argument('--bundle')
    parser.add_argument('--device')
    args = parser.parse_args()
    if args.action == 'enqueue':
        if not all((args.app, args.bundle, args.device)):
            parser.error('enqueue requires --app, --bundle, --device')
        enqueue(args.app, args.bundle, args.device)
    elif args.action == 'drain':
        drain()
    else:
        with locked('install-queue.lock'):
            print(json.dumps(read(), indent=2))

if __name__ == '__main__':
    main()
