"""ge-proxy-restart: restarts gemmi_proxy once the tile server resolves.
Host-only: the proxy, ping and slay are stand-ins.

Set MMI_TEST_SHELL to a Korn/POSIX shell to exercise a specific
interpreter (defaults to /bin/sh)."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SOURCE = Path(__file__).resolve().parents[1] / 'modules' / 'ge-proxy-restart' / 'scripts' / 'ge_proxy_restart.sh'
PROXY = '/mnt/nav/gemmi/gemmi_proxy'
PROXY_LOG = '/mnt/img-cache/gemmi/proxy.log'
UNIT_DBROOT = '/mnt/nav/gemmi/dbRoot_custom.bin'
RESOLVED = 'echo "PING keyhole.l.google.com (192.179.22.93): 56 data bytes"'
UNRESOLVED = 'echo "ping: Cannot resolve \\"kh.google.com\\" (Host name lookup failure)"; exit 1'


class GeProxyRestartTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        root = Path(self.tmp.name)
        self.sd = root / 'sd'
        self.sd.mkdir()
        self.unit = root / 'unit'
        self.bin = root / 'bin'
        self.bin.mkdir()
        self.proxy = self.unit / PROXY.lstrip('/')
        self.proxy.parent.mkdir(parents=True)
        self.write_exe(self.proxy, 'echo "[OK] kh.google.com -> 192.179.22.93"')
        (self.unit / PROXY_LOG.lstrip('/')).parent.mkdir(parents=True)
        self.unit_dbroot = self.unit / UNIT_DBROOT.lstrip('/')
        self.unit_dbroot.write_bytes(b'dbroot v1033')
        self.write_exe(self.bin / 'mount', 'exit 0')
        self.write_exe(self.bin / 'slay', f'echo "$@" >> {root}/slayed')
        self.write_exe(self.bin / 'ping', RESOLVED)
        self.slayed = root / 'slayed'
        text = SOURCE.read_text()
        for original in (PROXY, PROXY_LOG, UNIT_DBROOT):
            self.assertIn(original, text)
            text = text.replace(original, f'{self.unit}{original}')
        self.script = root / 'ge_proxy_restart.sh'
        self.script.write_text(text)

    def write_exe(self, path, body):
        path.write_text(f'#!/bin/sh\n{body}\n')
        path.chmod(0o755)

    def run_it(self):
        env = {'PATH': f'{self.bin}:/usr/bin:/bin', 'DNS_WAIT_LIMIT': '2', 'DNS_RETRY_SECONDS': '1',
               'PROXY_SETTLE_SECONDS': '1'}
        out = subprocess.run([os.environ.get('MMI_TEST_SHELL', '/bin/sh'), str(self.script), str(self.sd)],
                             capture_output=True, text=True, timeout=60, env=env)
        return out, (self.sd / 'var' / 'ge-proxy-restart.log').read_text()

    def test_restarts_the_proxy_once_the_tile_server_resolves(self):
        out, report = self.run_it()
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertEqual(self.slayed.read_text(), '-f gemmi_proxy\n')
        self.assertIn('[OK] kh.google.com -> 192.179.22.93\n', report)
        self.assertTrue(report.endswith('RESULT: OK\n'), report)

    def card_dbroot(self, content):
        card_gemmi = self.sd / 'gemmi'
        card_gemmi.mkdir()
        (card_gemmi / 'dbRoot_custom.bin').write_bytes(content)

    def test_without_a_card_dbroot_the_unit_copy_is_untouched(self):
        out, report = self.run_it()
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertEqual(self.unit_dbroot.read_bytes(), b'dbroot v1033')
        self.assertFalse(Path(f'{self.unit_dbroot}.bak').exists())
        self.assertNotIn('dbRoot', report)

    def test_installs_the_card_dbroot_and_keeps_the_old_one(self):
        self.card_dbroot(b'dbroot v1043')
        out, report = self.run_it()
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertEqual(self.unit_dbroot.read_bytes(), b'dbroot v1043')
        self.assertEqual(Path(f'{self.unit_dbroot}.bak').read_bytes(), b'dbroot v1033')
        self.assertIn('dbRoot now: ', report)
        self.assertEqual(self.slayed.read_text(), '-f gemmi_proxy\n')

    def test_a_second_run_keeps_the_first_backup(self):
        self.card_dbroot(b'dbroot v1043')
        self.run_it()
        out, report = self.run_it()
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertIn('dbRoot already current', report)
        self.assertEqual(Path(f'{self.unit_dbroot}.bak').read_bytes(), b'dbroot v1033')

    def test_a_dbroot_copy_that_fails_leaves_the_proxy_alone(self):
        self.card_dbroot(b'dbroot v1043')
        self.write_exe(self.bin / 'cp', 'for last; do :; done; case "$last" in *.bak) exec /bin/cp "$@";; esac; exit 1')
        out, report = self.run_it()
        self.assertEqual(out.returncode, 1, out.stdout + out.stderr)
        self.assertFalse(self.slayed.exists())
        self.assertIn('RESULT: FAILED (dbRoot not installed; proxy left as it was)\n', report)

    def test_without_dns_the_proxy_is_left_alone(self):
        self.write_exe(self.bin / 'ping', UNRESOLVED)
        out, report = self.run_it()
        self.assertEqual(out.returncode, 1, out.stdout + out.stderr)
        self.assertFalse(self.slayed.exists())
        self.assertIn('RESULT: FAILED (no DNS; proxy left as it was)\n', report)

    def test_a_proxy_that_still_cannot_resolve_fails(self):
        self.write_exe(self.proxy, 'echo "[WARN] DNS failed, using fallback IP"')
        out, report = self.run_it()
        self.assertEqual(out.returncode, 1, out.stdout + out.stderr)
        self.assertIn('RESULT: FAILED (the proxy did not resolve kh.google.com)\n', report)

    def test_without_the_google_earth_install_nothing_runs(self):
        self.proxy.unlink()
        out, report = self.run_it()
        self.assertEqual(out.returncode, 1, out.stdout + out.stderr)
        self.assertFalse(self.slayed.exists())
        self.assertIn('is not installed', report)


if __name__ == '__main__':
    unittest.main()
