"""Offline safety tests only: no requests, accounts, rows, or file uploads."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

MODULE_PATH = Path(__file__).resolve().parents[1] / 'development/dev-tools.py'
spec = importlib.util.spec_from_file_location('youth_dev_tools', MODULE_PATH)
dev = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dev)


class DevSafetyTests(unittest.TestCase):
    def test_production_target_stops_before_manifest_or_network(self):
        with patch.object(Path, 'read_text', side_effect=AssertionError('must not read')):
            with self.assertRaisesRegex(RuntimeError, 'DEV project ID required'):
                dev.load_environment(dev.PROD_ID)

    def test_unknown_target_rejected(self):
        with self.assertRaises(RuntimeError):
            dev.load_environment('another-dev-project')

    def test_wrong_manifest_host_and_secret_field_are_rejected(self):
        original = json.loads(dev.MANIFEST.read_text(encoding='utf-8'))
        for change in ({'url':'https://'+dev.PROD_ID+'.supabase.co'},
                       {'serverSecret':'SHOULD_NOT_BE_HERE'},
                       {'publishableKey':'sb_secret_not_public'}):
            with tempfile.TemporaryDirectory() as directory:
                path = Path(directory) / 'environment.json'
                path.write_text(json.dumps({**original,**change}), encoding='utf-8')
                with self.assertRaises(RuntimeError):
                    dev.load_environment(dev.DEV_ID, path)

    def test_host_confusion_and_url_credentials_blocked(self):
        for url in ['https://'+dev.PROD_ID+'.supabase.co/rest/v1/dates',
                    dev.DEV_URL+'.evil.example/rest/v1/dates',
                    'http://'+dev.DEV_ID+'.supabase.co/rest/v1/dates',
                    'https://user:pass@'+dev.DEV_ID+'.supabase.co/rest/v1/dates',
                    dev.DEV_URL+':443/rest/v1/dates']:
            with self.assertRaises(RuntimeError):
                dev.validate_api_url(url)

    def test_signed_url_cannot_exfiltrate_credentials(self):
        api = dev.DevApi(dev.load_environment(dev.DEV_ID))
        with patch.object(api.opener, 'open', side_effect=AssertionError('network attempted')):
            with self.assertRaises(RuntimeError):
                api.request('https://'+dev.PROD_ID+'.supabase.co/storage/v1/object/sign/test?token=fake')

    def test_protected_header_override_is_rejected(self):
        api = dev.DevApi(dev.load_environment(dev.DEV_ID))
        with self.assertRaises(RuntimeError):
            api.request('/rest/v1/dates', headers={'Authorization':'Bearer unwanted'})

    def test_redirect_is_never_followed(self):
        with self.assertRaises(RuntimeError):
            dev.NoRedirect().redirect_request(None,None,302,'redirect',{},dev.DEV_URL)

    def test_remote_write_flag_required_before_secret_prompt(self):
        with patch.object(dev.getpass,'getpass',side_effect=AssertionError('prompt attempted')):
            with self.assertRaisesRegex(RuntimeError,'Remote writes are disabled'):
                dev.main(['--project-id',dev.DEV_ID,'integration'])

    def test_migration_hash_gate_is_active(self):
        with tempfile.TemporaryDirectory() as directory:
            config = json.loads(dev.MANIFEST.read_text(encoding='utf-8'))
            config['phase1Sha256'] = '0'*64
            path = Path(directory) / 'environment.json'
            path.write_text(json.dumps(config),encoding='utf-8')
            with self.assertRaisesRegex(RuntimeError,'hash changed'):
                dev.load_environment(dev.DEV_ID,path)


if __name__ == '__main__':
    unittest.main()
