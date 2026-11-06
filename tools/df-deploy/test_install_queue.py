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
        with patch.object(q, 'connected', return_value=set()), patch.object(q.subprocess, 'run') as run:
            q.drain()
            run.assert_not_called()
        self.assertEqual(q.read()['phone:app.example']['state'], 'pending')

    def test_device_probe_timeout_keeps_candidate_queued(self):
        q.enqueue('/build/App.app', 'app.example', 'phone')
        with patch.object(q, 'connected', side_effect=q.subprocess.TimeoutExpired('devicectl', 12)), \
             patch('builtins.print') as output:
            q.drain()
        self.assertEqual(q.read()['phone:app.example']['state'], 'pending')
        output.assert_called_once_with('Install queue remains pending: device connection check timed out')

    def test_installed_queue_skips_device_probe(self):
        q.enqueue('/build/App.app', 'app.example', 'phone')
        with q.locked('install-queue.lock'):
            rows = q.read()
            rows['phone:app.example']['state'] = 'installed'
            q.save(rows)
        with patch.object(q, 'connected') as connected:
            q.drain()
        connected.assert_not_called()

    def test_latest_installed_and_new_publish_during_install_preserved(self):
        q.enqueue('/build/App.app', 'app.example', 'phone')
        def install(*args, **kwargs):
            self.row['build'] = '2'
            q.enqueue('/build/App.app', 'app.example', 'phone')
            return type('Result', (), {'returncode': 0})()
        with patch.object(q, 'connected', return_value={'phone'}), patch.object(q.subprocess, 'run', side_effect=install):
            q.drain()
        self.assertEqual(q.read()['phone:app.example']['build'], '2')
        self.assertEqual(q.read()['phone:app.example']['state'], 'pending')

    def test_newer_build_at_same_path_automatically_replaces_candidate(self):
        q.enqueue('/build/App.app', 'app.example', 'phone')
        self.row.update(build='2', executableSha256='new')
        with patch.object(q, 'connected', return_value={'phone'}), patch.object(q.subprocess, 'run') as run:
            q.drain()
            run.assert_not_called()
            self.assertEqual(q.read()['phone:app.example']['build'], '2')
            run.return_value.returncode = 0
            q.drain()
        self.assertEqual(q.read()['phone:app.example']['state'], 'installed')

    def test_changed_candidate_blocked(self):
        q.enqueue('/build/App.app', 'app.example', 'phone')
        self.row['executableSha256'] = 'changed'
        with patch.object(q, 'connected', return_value={'phone'}), patch.object(q.subprocess, 'run') as run:
            q.drain()
            run.assert_not_called()
        self.assertEqual(q.read()['phone:app.example']['state'], 'blocked')

    def test_guard_failure_not_retried_until_reconnect(self):
        q.enqueue('/build/App.app', 'app.example', 'phone')
        with patch.object(q, 'connected', return_value={'phone'}), patch.object(q.subprocess, 'run') as run:
            run.return_value.returncode = 3
            q.drain()
            q.drain()
            self.assertEqual(run.call_count, 1)
        with patch.object(q, 'connected', return_value=set()):
            q.drain()
        self.assertEqual(q.read()['phone:app.example']['state'], 'pending')

if __name__ == '__main__':
    unittest.main()
