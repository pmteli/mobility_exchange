"""Offline checks of the exact function embedded in the stack."""
import subprocess
import unittest
from pathlib import Path
from unittest.mock import MagicMock

class MonitorTest(unittest.TestCase):
    def setUp(self):
        code = subprocess.check_output([
            'ruby', '-ryaml', '-e',
            'puts YAML.load_file(ARGV[0]).dig("Resources","Probe","Properties","Code","ZipFile")',
            str(Path(__file__).with_name('monitor.yaml'))])
        self.scope = {}
        exec(code, self.scope)
        self.conn = MagicMock()
        self.scope['HTTPSConnection'] = self.conn
        self.response = self.conn.return_value.getresponse.return_value
        self.response.status = 200
        self.response.read.return_value = b' '.join(self.scope['pages'].values())

    def probe(self):
        return self.scope['check']({}, None)

    def test_success(self):
        self.assertEqual(self.probe(), 'Four checks passed')
        self.assertEqual(self.conn.return_value.close.call_count, 4)
        self.assertTrue(self.conn.call_args.kwargs['context'].check_hostname)

    def test_redirect_or_error(self):
        for status in [301, 401, 500, 503]:
            self.response.status = status
            with self.assertRaisesRegex(RuntimeError, f'/up HTTP {status}'):
                self.probe()

    def test_wrong_body(self):
        self.response.read.return_value = b'private response'
        with self.assertRaisesRegex(RuntimeError, 'missing page marker') as caught:
            self.probe()
        self.assertNotIn('private response', str(caught.exception))

    def test_timeout(self):
        self.conn.return_value.request.side_effect = TimeoutError()
        with self.assertRaisesRegex(RuntimeError, '/sign-in TimeoutError'):
            self.probe()
        self.assertEqual(self.conn.return_value.close.call_count, 4)
