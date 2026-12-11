import unittest
import plistlib
import tempfile
import json
import queue
import threading
from unittest.mock import patch, Mock
import install_queue_watch as watcher
from pathlib import Path
from install_queue_watch import device_change, capacity_signature


class DeviceChangeTest(unittest.TestCase):
    def test_capacity_directory_event_wakes_without_polling(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            wake = queue.Queue()
            stopping = threading.Event()
            with patch.object(watcher, 'CAPACITY_DIRECTORY', directory):
                thread = threading.Thread(target=watcher.capacity_events, args=(stopping, wake))
                thread.start()
                try:
                    (directory / 'state.json').write_text(json.dumps({'capacityWaits': {
                        'job': {'consumer': 'deletefix', 'state': 'ready', 'readyAt': 1}}}))
                    self.assertEqual(wake.get(timeout=5), 'capacity')
                finally:
                    stopping.set()
                    (directory / 'stop').touch()
                    thread.join(timeout=5)
                    self.assertFalse(thread.is_alive())

    def test_unverified_mac_app_is_not_launched(self):
        with patch.object(watcher.subprocess, 'run', return_value=Mock(returncode=1)) as run:
            with self.assertRaises(RuntimeError):
                watcher.open_capacity_consumer()
            self.assertEqual(run.call_count, 1)

    def test_only_ready_deletefix_waits_wake_the_app(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'state.json'
            path.write_text(json.dumps({'capacityWaits': {
                'a': {'consumer': 'deletefix', 'state': 'waiting'},
                'b': {'consumer': 'other', 'state': 'ready', 'readyAt': 1},
                'c': {'consumer': 'deletefix', 'state': 'ready', 'readyAt': 2},
            }}))
            self.assertEqual(capacity_signature(path), ('c:2',))
            path.write_text('broken')
            self.assertEqual(capacity_signature(path), ())

    def test_pairing_service_add_and_remove_wake_queue(self):
        self.assertEqual(device_change('9:05:22.204  Add  2  11 local. _remotepairing._tcp. iPhone'), 'Add')
        self.assertEqual(device_change('9:05:23.780  Rmv  0  11 local. _remotepairing._tcp. iPhone'), 'Rmv')

    def test_other_services_and_browse_headers_are_ignored(self):
        self.assertIsNone(device_change('9:05:22.204  ...STARTING...'))
        self.assertIsNone(device_change('9:05:22.204  Add  2  11 local. _apple-mobdev2._tcp. iPhone'))
        self.assertIsNone(device_change('Timestamp A/R Flags if Domain Service Type Instance Name'))

    def test_launch_agent_is_event_driven(self):
        plist = Path(__file__).with_name('dev.rogan.deletefix.install-queue.plist')
        config = plistlib.loads(plist.read_bytes())
        self.assertNotIn('StartInterval', config)
        self.assertTrue(config['KeepAlive'])
        self.assertIn('install_queue_watch.py', config['ProgramArguments'][1])


if __name__ == '__main__':
    unittest.main()
