import copy
import tempfile
from pathlib import Path
import unittest
from unittest.mock import patch
import install_queue as q

class QueueTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = patch.object(q, 'HOME', Path(self.temp.name))
        self.home.start()
        self.addCleanup(self.home.stop)
        self.row = dict(app='/build/App.app', bundle='app.example', version='1.0', build='1', executableSha256='a')
        self.validation = patch.object(q, 'candidate', side_effect=lambda *args: copy.deepcopy(self.row))
        self.validation.start()
        self.addCleanup(self.validation.stop)

    def mark_installed(self, device, bundle='app.example'):
        key = device + ':' + bundle
        with q.locked('install-queue.lock'):
            rows = q.read()
            rows[key]['state'] = 'installed'
            q.save(rows)

    def add_installed(self, device, build, bundle='app.example'):
        self.row.update(bundle=bundle, version='1.0', build=str(build), executableSha256='a')
        q.enqueue('/build/App.app', bundle, device)
        self.mark_installed(device, bundle)

    def device_readback(self, build='2', bundle='app.example'):
        return {bundle: {'version': '1.0', 'build': str(build)}}

    def test_supersedes_and_survives_read(self):
        q.enqueue('/build/App.app', 'app.example', 'phone')
        self.row['build'] = '2'
        q.enqueue('/build/App.app', 'app.example', 'phone')
        self.assertEqual(q.read()['phone:app.example']['build'], '2')
        self.row['build'] = '1'
        with self.assertRaises(ValueError):
            q.enqueue('/build/App.app', 'app.example', 'phone')
        self.assertEqual(q.read()['phone:app.example']['build'], '2')

    def test_offline_does_not_install(self):
        q.enqueue('/build/App.app', 'app.example', 'phone')
        with patch.object(q, 'connected_groups', return_value=[]), patch.object(q.subprocess, 'run') as run:
            q.drain()
            run.assert_not_called()
        self.assertEqual(q.read()['phone:app.example']['state'], 'pending')

    def test_device_probe_timeout_keeps_candidate_queued(self):
        q.enqueue('/build/App.app', 'app.example', 'phone')
        with patch.object(q, 'connected_groups', side_effect=q.subprocess.TimeoutExpired('devicectl', 12)), \
             patch('builtins.print') as output:
            q.drain()
        self.assertEqual(q.read()['phone:app.example']['state'], 'pending')
        output.assert_called_once_with('Install queue remains pending: device connection check timed out')

    def test_newer_registered_candidate_installs_once_across_device_aliases(self):
        self.add_installed('phone-udid', 1)
        self.add_installed('phone-coredevice', 2)
        self.row.update(build='3', executableSha256='new')
        groups = [{'phone-udid', 'phone-coredevice'}]
        with patch.object(q, 'connected_groups', return_value=groups), \
             patch.object(q, 'installed_versions', return_value=self.device_readback('2')), \
             patch.object(q.subprocess, 'run') as run:
            run.return_value.returncode = 0
            q.drain()
        run.assert_called_once()
        rows = q.read()
        self.assertEqual(rows['phone-coredevice:app.example']['build'], '3')
        self.assertEqual(rows['phone-coredevice:app.example']['state'], 'installed')
        self.assertEqual(rows['phone-udid:app.example']['build'], '2')

    def test_stale_queue_is_reconciled_to_device_without_reinstall(self):
        self.add_installed('phone-udid', 129, bundle='com.rogan.risesync')
        self.add_installed('phone-coredevice', 132, bundle='com.rogan.risesync')
        self.row.update(bundle='com.rogan.risesync', version='0.2.4', build='135', executableSha256='candidate')
        groups = [{'phone-udid', 'phone-coredevice'}]
        with patch.object(q, 'connected_groups', return_value=groups), \
             patch.object(q, 'installed_versions', return_value=self.device_readback('135', 'com.rogan.risesync')), \
             patch.object(q.subprocess, 'run') as run:
            q.drain()
            run.assert_not_called()
        rows = q.read()
        self.assertEqual(rows['phone-udid:com.rogan.risesync']['build'], '135')
        self.assertEqual(rows['phone-coredevice:com.rogan.risesync']['build'], '135')
        self.assertTrue(all(row['state'] == 'installed' for row in rows.values()))

    def test_removed_app_is_not_reinstalled_automatically(self):
        self.add_installed('phone', 1)
        self.row.update(build='2', executableSha256='new')
        with patch.object(q, 'connected_groups', return_value=[{'phone'}]), \
             patch.object(q, 'installed_versions', return_value={}), \
             patch.object(q.subprocess, 'run') as run:
            q.drain()
            run.assert_not_called()
        self.assertEqual(q.read()['phone:app.example']['state'], 'installed')
        self.assertEqual(q.read()['phone:app.example']['build'], '1')

    def test_registered_candidate_without_newer_build_does_not_install(self):
        self.add_installed('phone', 2)
        for build in ('1', '2'):
            with self.subTest(candidate_build=build), \
                 patch.object(q, 'connected_groups', return_value=[{'phone'}]), \
                 patch.object(q, 'installed_versions', return_value=self.device_readback('2')), \
                 patch.object(q.subprocess, 'run') as run:
                self.row.update(build=build, executableSha256='a')
                q.drain()
                run.assert_not_called()
        self.assertEqual(q.read()['phone:app.example']['state'], 'installed')

    def test_disconnected_registered_device_is_untouched(self):
        self.add_installed('phone', 1)
        self.row.update(build='2', executableSha256='new')
        with patch.object(q, 'connected_groups', return_value=[]), patch.object(q.subprocess, 'run') as run:
            q.drain()
        run.assert_not_called()
        self.assertEqual(q.read()['phone:app.example']['state'], 'installed')
        self.assertEqual(q.read()['phone:app.example']['build'], '1')

    def test_missing_or_invalid_registered_candidate_preserves_installed_state(self):
        self.add_installed('phone', 1)
        for error in (FileNotFoundError('missing candidate'), ValueError('invalid signature')):
            with self.subTest(error=type(error).__name__), \
                 patch.object(q, 'connected_groups', return_value=[{'phone'}]), \
                 patch.object(q, 'installed_versions', return_value=self.device_readback('1')), \
                 patch.object(q, 'candidate', side_effect=error), \
                 patch.object(q.subprocess, 'run') as run:
                q.drain()
                run.assert_not_called()
            self.assertEqual(q.read()['phone:app.example']['state'], 'installed')
            self.assertEqual(q.read()['phone:app.example']['build'], '1')

    def test_empty_queue_does_not_discover_unknown_apps(self):
        with patch.object(q, 'connected_groups') as connected, patch.object(q, 'candidate') as candidate, \
             patch.object(q.subprocess, 'run') as run:
            q.drain()
        connected.assert_not_called()
        candidate.assert_not_called()
        run.assert_not_called()
        self.assertEqual(q.read(), {})

    def test_existing_pending_candidate_is_preserved(self):
        self.add_installed('phone-udid', 1)
        self.row.update(build='2', executableSha256='pending')
        q.enqueue('/build/App.app', 'app.example', 'phone-coredevice')
        before = q.read()['phone-coredevice:app.example']['revision']
        groups = [{'phone-udid', 'phone-coredevice'}]
        with patch.object(q, 'connected_groups', return_value=groups), \
             patch.object(q, 'installed_versions', return_value=self.device_readback('1')), \
             patch.object(q.subprocess, 'run') as run:
            run.return_value.returncode = 0
            q.drain()
        run.assert_called_once()
        row = q.read()['phone-coredevice:app.example']
        self.assertEqual(row['build'], '2')
        self.assertEqual(row['revision'], before)
        self.assertEqual(row['state'], 'installed')

    def test_latest_installed_and_new_publish_during_install_preserved(self):
        q.enqueue('/build/App.app', 'app.example', 'phone')
        def install(*args, **kwargs):
            self.row['build'] = '2'
            q.enqueue('/build/App.app', 'app.example', 'phone')
            return type('Result', (), {'returncode': 0})()
        with patch.object(q, 'connected_groups', return_value=[{'phone'}]), patch.object(q.subprocess, 'run', side_effect=install):
            q.drain()
        self.assertEqual(q.read()['phone:app.example']['build'], '2')
        self.assertEqual(q.read()['phone:app.example']['state'], 'pending')

    def test_newer_build_at_same_path_automatically_replaces_candidate(self):
        q.enqueue('/build/App.app', 'app.example', 'phone')
        self.row.update(build='2', executableSha256='new')
        with patch.object(q, 'connected_groups', return_value=[{'phone'}]), patch.object(q.subprocess, 'run') as run:
            q.drain()
            run.assert_not_called()
            self.assertEqual(q.read()['phone:app.example']['build'], '2')
            run.return_value.returncode = 0
            q.drain()
        self.assertEqual(q.read()['phone:app.example']['state'], 'installed')

    def test_changed_candidate_blocked(self):
        q.enqueue('/build/App.app', 'app.example', 'phone')
        self.row['executableSha256'] = 'changed'
        with patch.object(q, 'connected_groups', return_value=[{'phone'}]), patch.object(q.subprocess, 'run') as run:
            q.drain()
            run.assert_not_called()
        self.assertEqual(q.read()['phone:app.example']['state'], 'blocked')

    def test_guard_failure_not_retried_until_reconnect(self):
        q.enqueue('/build/App.app', 'app.example', 'phone')
        with patch.object(q, 'connected_groups', return_value=[{'phone'}]), patch.object(q.subprocess, 'run') as run:
            run.return_value.returncode = 3
            q.drain()
            q.drain()
            self.assertEqual(run.call_count, 1)
        with patch.object(q, 'connected_groups', return_value=[]):
            q.drain()
        self.assertEqual(q.read()['phone:app.example']['state'], 'pending')

    def test_remote_connect_failure_retries_same_revision_without_bonjour(self):
        queued = q.enqueue('/build/App.app', 'app.example', 'phone')
        key = 'phone:app.example'

        def install(args, *, stdout, **kwargs):
            if q.read()[key].get('connectionRetryAfter') is not None:
                return q.subprocess.CompletedProcess(args, 0)
            stdout.write('com.apple.dt.CoreDeviceError error 3002\nkAMDRemoteConnectError (0xE8000112)\n')
            return q.subprocess.CompletedProcess(args, 3)

        with patch.object(q, 'connected_groups', return_value=[{'phone'}]), \
             patch.object(q.time, 'time', side_effect=[100, 100, 120]), \
             patch.object(q.time, 'sleep') as sleep, \
             patch.object(q.subprocess, 'run', side_effect=install) as run:
            q.drain()
        sleep.assert_called_once_with(q.CONNECTION_RETRY_SECONDS)
        self.assertEqual(run.call_count, 2)
        self.assertEqual(run.call_args_list[0].args, run.call_args_list[1].args)
        row = q.read()[key]
        self.assertEqual(row['state'], 'installed')
        self.assertEqual(row['revision'], queued['revision'])
        self.assertEqual(row['executableSha256'], queued['executableSha256'])
        self.assertNotIn('connectionRetryAfter', row)

    def test_persistent_remote_connect_failure_stays_pending_without_retry_loop(self):
        q.enqueue('/build/App.app', 'app.example', 'phone')

        def install(args, *, stdout, **kwargs):
            stdout.write('Failed to connect to remote device (0xE8000112)\n')
            return q.subprocess.CompletedProcess(args, 3)

        with patch.object(q, 'connected_groups', return_value=[{'phone'}]), \
             patch.object(q.time, 'time', side_effect=[100, 100, 120, 120, 121]), \
             patch.object(q.time, 'sleep') as sleep, \
             patch.object(q.subprocess, 'run', side_effect=install) as run:
            q.drain()
            q.drain()
        sleep.assert_called_once_with(q.CONNECTION_RETRY_SECONDS)
        self.assertEqual(run.call_count, 2)
        row = q.read()['phone:app.example']
        self.assertEqual(row['state'], 'pending')
        self.assertEqual(row['connectionRetryAfter'], 140)

if __name__ == '__main__':
    unittest.main()
