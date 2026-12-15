import json, os, shutil, subprocess, tempfile, time, unittest
from pathlib import Path
from unittest import mock
import auto_update as au


def sh(root, *a):
    subprocess.run(['git', '-C', str(root), *a], check=True, capture_output=True)


class AutoUpdateTests(unittest.TestCase):
    def setUp(self):
        self._connected = mock.patch.object(au, 'device_connected', return_value=True)
        self._installed = mock.patch.object(au, 'installed_apps', return_value={
            'b.nonexistent': {'version': '1.0', 'bundleVersion': '1'}
        })
        self._running = mock.patch.object(au, 'build_running', return_value=False)
        self.mock_connected = self._connected.start()
        self.mock_installed = self._installed.start()
        self.mock_running = self._running.start()
        self.addCleanup(self._connected.stop)
        self.addCleanup(self._installed.stop)
        self.addCleanup(self._running.stop)

    def repo(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d, True)
        sh(d, 'init'); sh(d, 'config', 'user.email', 'a@b'); sh(d, 'config', 'user.name', 'a')
        Path(d, 'f.txt').write_text('1'); sh(d, 'add', '.'); sh(d, 'commit', '-m', 'x')
        return d

    def proj(self, d):
        return {'rootPath': d, 'platform': 'ios', 'deviceId': 'U', 'bundleId': 'b.nonexistent'}

    def test_stale_when_head_newer_than_reference(self):
        self.assertTrue(au.is_stale({}, 'h', 200, 100))
        self.assertFalse(au.is_stale({}, 'h', 100, 200))
        self.assertFalse(au.is_stale({'built_head': 'h'}, 'h', 999, 0))
        self.assertTrue(au.is_stale({'built_head': 'old'}, 'h', 0, 999))

    def test_clean_new_commit_builds(self):
        d = self.repo()
        a, r = au.decide('t-none', self.proj(d), {})
        self.assertEqual(a, 'build')

    def test_dirty_tree_waits_and_never_builds(self):
        d = self.repo(); Path(d, 'f.txt').write_text('2')
        a, _ = au.decide('t-none', self.proj(d), {})
        self.assertEqual(a, 'waiting')

    def test_recent_untracked_edit_waits(self):
        d = self.repo(); Path(d, 'new.txt').write_text('x')
        a, _ = au.decide('t-none', self.proj(d), {})
        self.assertEqual(a, 'waiting')

    def test_failed_head_not_retried(self):
        d = self.repo(); head, _ = au.head_info(d)
        a, _ = au.decide('t-none', self.proj(d), {'failed_head': head})
        self.assertEqual(a, 'failed-known')

    def test_built_head_skips(self):
        d = self.repo(); head, _ = au.head_info(d)
        a, _ = au.decide('t-none', self.proj(d), {'built_head': head})
        self.assertEqual(a, 'skip')

    def test_installed_version_matching_flutter_source_skips_doc_only_commit(self):
        d = self.repo()
        Path(d, 'pubspec.yaml').write_text('name: sample\nversion: 1.0.0+2\n')
        sh(d, 'add', 'pubspec.yaml'); sh(d, 'commit', '-m', 'app version')
        self.mock_installed.return_value = {'b.nonexistent': {'version': '1.0.0', 'bundleVersion': '2'}}
        action, reason = au.decide('t-same-version', self.proj(d), {})
        self.assertEqual(action, 'skip')
        self.assertIn('matches source', reason)

    def test_installed_older_version_still_builds(self):
        d = self.repo()
        Path(d, 'pubspec.yaml').write_text('name: sample\nversion: 1.0.0+2\n')
        sh(d, 'add', 'pubspec.yaml'); sh(d, 'commit', '-m', 'app version')
        self.mock_installed.return_value = {'b.nonexistent': {'version': '1.0.0', 'bundleVersion': '1'}}
        action, reason = au.decide('t-older-version', self.proj(d), {})
        self.assertEqual(action, 'build')
        self.assertEqual(reason, au.head_info(d)[0])

    def test_transient_vs_real(self):
        self.assertTrue(au.is_transient(66, ''))
        self.assertTrue(au.is_transient(1, 'no output'))
        self.assertFalse(au.is_transient(65, 'main.swift:3: error: boom'))

    def test_disconnected_phone_waits(self):
        self.mock_connected.return_value = False
        d = self.repo()
        self.assertEqual(au.decide('t-none', self.proj(d), {})[0], 'waiting')

    def test_native_ios_and_no_device(self):
        d = self.repo(); p = self.proj(d); p['platform'] = 'native_ios'
        self.assertEqual(au.decide('t-none', p, {})[0], 'build')
        p['deviceId'] = ''
        self.assertEqual(au.decide('t-none', p, {})[0], 'skip')

    def _mock_devicectl(self, result_or_exc):
        real_run = subprocess.run
        calls = []

        def fake_run(cmd, *args, **kwargs):
            if cmd and cmd[0] == '/usr/bin/git':
                return real_run(cmd, *args, **kwargs)
            if cmd and cmd[0] == '/usr/bin/xcrun':
                calls.append((cmd, kwargs))
                if isinstance(result_or_exc, BaseException):
                    raise result_or_exc
                return result_or_exc
            raise AssertionError(f'Unexpected subprocess call: {cmd}')

        return mock.patch.object(au.subprocess, 'run', side_effect=fake_run), calls

    def test_installed_bundle_present_builds(self):
        d = self.repo()
        p = self.proj(d)
        payload = json.dumps({
            'info': {'outcome': 'success'},
            'result': {'apps': [{'bundleIdentifier': 'b.nonexistent', 'version': '1.0', 'bundleVersion': '1'}]},
        })
        self._installed.stop()
        patcher, calls = self._mock_devicectl(subprocess.CompletedProcess([], 0, stdout=payload, stderr=''))
        with patcher:
            action, reason = au.decide('t-present', p, {})
        self.assertEqual(action, 'build')
        self.assertEqual(reason, au.head_info(d)[0])
        self.assertEqual(len(calls), 1)
        self.assertEqual(
            calls[0][0],
            ['/usr/bin/xcrun', 'devicectl', 'device', 'info', 'apps', '--device', 'U', '--json-output', '-'],
        )
        self.assertEqual(calls[0][1], {'capture_output': True, 'text': True, 'timeout': 30})

    def test_absent_bundle_skips_and_never_builds(self):
        d = self.repo()
        p = self.proj(d)
        payload = json.dumps({
            'info': {'outcome': 'success'},
            'result': {'apps': [{'bundleIdentifier': 'com.other.app'}]},
        })
        self._installed.stop()
        patcher, calls = self._mock_devicectl(subprocess.CompletedProcess([], 0, stdout=payload, stderr=''))
        with patcher:
            action, reason = au.decide('t-absent', p, {})
        self.assertEqual(action, 'skip')
        self.assertIn('not installed', reason)
        self.assertIn('b.nonexistent', reason)
        self.assertEqual(len(calls), 1)

    def test_inventory_error_fails_closed(self):
        d = self.repo()
        p = self.proj(d)
        self._installed.stop()
        cases = [
            subprocess.CompletedProcess([], 1, stdout='', stderr='err'),
            subprocess.TimeoutExpired('devicectl', 30),
            subprocess.CompletedProcess([], 0, stdout='not-json', stderr=''),
            subprocess.CompletedProcess([], 0, stdout=json.dumps({'info': {'outcome': 'failure'}, 'result': {'apps': []}}), stderr=''),
            subprocess.CompletedProcess([], 0, stdout=json.dumps({'result': {}}), stderr=''),
        ]
        for case in cases:
            patcher, calls = self._mock_devicectl(case)
            with patcher:
                action, reason = au.decide('t-err', p, {})
            self.assertEqual(action, 'waiting')
            self.assertIn('installed apps', reason)
            self.assertEqual(len(calls), 1)

    def test_missing_bundle_id_skips(self):
        d = self.repo()
        p = self.proj(d)
        p['bundleId'] = ''
        action, reason = au.decide('t-nobundle', p, {})
        self.assertEqual(action, 'skip')
        self.assertIn('bundleId', reason)

    def test_run_once_records_skip_and_does_not_build_absent_or_error(self):
        d_absent = self.repo()
        d_err = self.repo()
        tmp_df = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp_df, True)
        manifest = tmp_df / 'projects.json'
        state_path = tmp_df / 'auto-update.json'
        manifest.write_text(json.dumps({
            'projects': {
                'absent_app': {'rootPath': d_absent, 'platform': 'ios', 'deviceId': 'U1', 'bundleId': 'com.absent.app'},
                'err_app': {'rootPath': d_err, 'platform': 'ios', 'deviceId': 'U2', 'bundleId': 'com.err.app'},
            }
        }))
        self.mock_installed.side_effect = lambda udid: {'com.other.app': {}} if udid == 'U1' else None
        real_run = subprocess.run
        non_git_calls = []

        def guard_run(cmd, *args, **kwargs):
            if cmd and cmd[0] == '/usr/bin/git':
                return real_run(cmd, *args, **kwargs)
            non_git_calls.append(cmd)
            raise AssertionError(f'Unexpected build/external call: {cmd}')

        with mock.patch.object(au, 'DF', tmp_df), \
             mock.patch.object(au, 'MANIFEST', manifest), \
             mock.patch.object(au, 'STATE', state_path), \
             mock.patch.object(au, 'LOGS', tmp_df / 'logs'), \
             mock.patch.object(au.subprocess, 'run', side_effect=guard_run):
            results = au.run_once(log=lambda _msg: None)
        self.assertEqual(results['absent_app'][0], 'skip')
        self.assertEqual(results['err_app'][0], 'waiting')
        self.assertEqual(non_git_calls, [])
        saved = json.loads(state_path.read_text())
        self.assertEqual(saved['absent_app']['status'], 'skip')
        self.assertIn('com.absent.app', saved['absent_app']['reason'])
        self.assertEqual(saved['err_app']['status'], 'waiting')
        self.assertIn('installed apps', saved['err_app']['reason'])

    def test_failed_or_interrupted_log_does_not_mark_up_to_date(self):
        d = self.repo()
        _, head_time = au.head_info(d)
        p = self.proj(d)
        tmp_df = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp_df, True)
        logs = tmp_df / 'logs'
        logs.mkdir()
        log_file = logs / 't-log-20261122T000000.log'
        log_file.write_text('Running Xcode build...\nValueError: Changed binary needs a newer version/build\n')
        os.utime(log_file, (head_time + 100, head_time + 100))

        with mock.patch.object(au, 'LOGS', logs), \
             mock.patch.object(au, 'QUEUE', tmp_df / 'install-queue.json'):
            self.assertEqual(au.reference_time('t-log', 'b.nonexistent'), 0)
            self.assertEqual(au.decide('t-log', p, {})[0], 'build')

            log_file.write_text('App installed:\n✓ 설치 readback 확인: b.nonexistent 1.0+1\n')
            os.utime(log_file, (head_time + 200, head_time + 200))
            self.assertGreater(au.reference_time('t-log', 'b.nonexistent'), head_time)
            self.assertEqual(au.decide('t-log', p, {}), ('skip', 'up to date'))

    def test_uncommitted_edit_older_than_quiet_triggers_build_for_built_head(self):
        d = self.repo()
        head, head_time = au.head_info(d)
        f = Path(d, 'f.txt')
        f.write_text('edited')
        old_enough = time.time() - (au.QUIET_SECONDS + 30)
        os.utime(f, (old_enough, old_enough))
        entry = {'built_head': head, 'built_at': int(old_enough - 60)}
        a, r = au.decide('t-dirty-built', self.proj(d), entry)
        self.assertEqual((a, r), ('build', head))

    def test_uncommitted_fix_after_failed_head_retries_build(self):
        d = self.repo()
        head, _ = au.head_info(d)
        f = Path(d, 'f.txt')
        f.write_text('fixed')
        old_enough = time.time() - (au.QUIET_SECONDS + 30)
        os.utime(f, (old_enough, old_enough))
        entry = {'failed_head': head, 'failed_at': int(old_enough - 60)}
        a, r = au.decide('t-dirty-retry', self.proj(d), entry)
        self.assertEqual((a, r), ('build', head))

    def test_nested_build_byproducts_do_not_trigger_rebuild(self):
        d = self.repo()
        head, _ = au.head_info(d)
        target_bin = Path(d, 'crates/core/target/debug/core')
        target_bin.parent.mkdir(parents=True, exist_ok=True)
        target_bin.write_text('bin')
        pycache = Path(d, 'tools/bridge/__pycache__/mod.cpython-314.pyc')
        pycache.parent.mkdir(parents=True, exist_ok=True)
        pycache.write_text('pyc')
        entry = {'built_head': head, 'built_at': int(time.time() - 120)}
        self.assertEqual(au.latest_dirty_mtime(d), 0.0)
        self.assertEqual(au.decide('t-byproduct', self.proj(d), entry), ('skip', 'up to date'))

    def test_post_build_coredevice_3002_is_transient_and_no_code_repair(self):
        sample = (
            '✓ Built build/ios/iphoneos/Runner.app\n'
            'Signed artifact: /tmp/Runner.app\n'
            'iPhone 설치 시작 · detox\n'
            'ERROR: Failed to install the app on the device. (com.apple.dt.CoreDeviceError error 3002)\n'
            'IXRemoteErrorDomain error 6 Connection with the remote side was unexpectedly closed\n'
        )
        self.assertTrue(au.is_device_disconnect_after_build(sample))
        self.assertTrue(au.is_transient(3, sample))

    def test_skip_clears_stale_failed_head_and_retires_old_repair_request(self):
        d = self.repo()
        with tempfile.TemporaryDirectory() as td:
            tmp_dir = Path(td)
            old_req = tmp_dir / 't-skip-olddead01.json'
            old_req.write_text('{"project": "t-skip"}', encoding='utf-8')
            proj = self.proj(d)
            proj['deviceId'] = ''  # forces skip
            entry = {'failed_head': 'olddead01', 'failed_at': 123, 'transient': 2}
            with mock.patch.object(au, 'REPAIR_DIR', tmp_dir), \
                 mock.patch.object(au, 'load_state', return_value={'t-skip': entry}), \
                 mock.patch.object(au, 'save_state'), \
                 mock.patch.object(au, 'MANIFEST', tmp_dir / 'manifest.json'):
                au.MANIFEST.write_text(json.dumps({'projects': {'t-skip': proj}}), encoding='utf-8')
                au.run_once(log=lambda *a: None)
            self.assertNotIn('failed_head', entry)
            self.assertFalse(old_req.exists())
            self.assertTrue((tmp_dir / 't-skip-olddead01.handled.json').exists())


if __name__ == '__main__':
    unittest.main()
