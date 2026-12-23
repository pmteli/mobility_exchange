import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

os.environ['ALERT_TO'] = 'test@example.invalid'
import backup_alert as monitor


class AlertTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        monitor.state = Path(folder.name) / 'incident'
        send = patch.object(monitor, 'mail')
        self.mail = send.start()
        self.addCleanup(send.stop)

    def poll(self, timer='active', status='inactive', result='success', age=120):
        values = ['ActiveState=' + timer,
                  f'ActiveState={status}\nResult={result}\nExecMainExitTimestampMonotonic=1000000\nExecMainStartTimestampMonotonic=1000000']
        with patch.object(monitor.subprocess, 'check_output', side_effect=values), patch.object(monitor.time, 'monotonic', return_value=age+1):
            monitor.check()

    def test_health(self):
        self.poll()
        self.poll(status='failed', result='exit-code')
        self.poll(status='failed')
        self.poll(status='activating')
        self.poll()
        self.poll(timer='inactive')
        self.poll()
        self.poll(age=2200)
        self.poll()
        self.poll(status='activating', age=1200)
        self.poll()
        self.assertEqual([call.args[0] for call in self.mail.call_args_list], ['ALERT', 'recovered']*4)

    def test_retry_and_reminder(self):
        self.mail.side_effect = OSError()
        with self.assertRaises(OSError):
            self.poll(status='failed')
        self.assertFalse(monitor.state.exists())
        self.mail.side_effect = None
        self.poll(status='failed')
        os.utime(monitor.state, (1, 1))
        self.poll(status='failed')
        self.assertEqual(self.mail.call_count, 3)
