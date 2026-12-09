"""ge-proxy-autostart: the watcher restarts gemmi_proxy once the tile server
resolves, and the installer starts it from run_gemmi.sh. Host-only: the
proxy, ping, slay and ksh are stand-ins.

Set MMI_TEST_SHELL to a Korn/POSIX shell to exercise a specific
interpreter (defaults to /bin/sh)."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

MODULE = Path(__file__).resolve().parents[1] / 'modules' / 'ge-proxy-autostart'
WATCHER_SOURCE = MODULE / 'payload' / 'gemmi_proxy_watch.sh'
INSTALLER_SOURCE = MODULE / 'scripts' / 'ge_proxy_autostart.sh'
GEMMI = '/mnt/nav/gemmi'
IMG_CACHE = '/mnt/img-cache/gemmi'
RESOLVED = 'echo "PING keyhole.l.google.com (192.179.22.93): 56 data bytes"'
UNRESOLVED = 'echo "ping: Cannot resolve \\"kh.google.com\\" (Host name lookup failure)"; exit 1'
PROXY_FOUND = '[OK] kh.google.com -> 192.179.22.93\n'
PROXY_FALLBACK = '[WARN] DNS failed, using fallback IP\n'
ORIGINAL_RUN_GEMMI = '#!/bin/sh\necho "[GEMMI] starting"\n'
QUICK_WAITS = {'PROXY_START_SECONDS': '0', 'DNS_WAIT_LIMIT': '2', 'DNS_RETRY_SECONDS': '1'}


class UnitStandIn(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.unit = self.root / 'unit'
        self.gemmi = self.unit / GEMMI.lstrip('/')
        self.gemmi.mkdir(parents=True)
        (self.unit / IMG_CACHE.lstrip('/')).mkdir(parents=True)
        self.proxy_log = self.unit / IMG_CACHE.lstrip('/') / 'proxy.log'
        self.bin = self.root / 'bin'
        self.bin.mkdir()
        self.slayed = self.root / 'slayed'
        self.write_exe(self.gemmi / 'gemmi_proxy', f'echo "{PROXY_FOUND.strip()}"')
        self.write_exe(self.bin / 'slay', f'echo "$@" >> {self.slayed}')
        self.write_exe(self.bin / 'mount', 'exit 0')
        self.write_exe(self.bin / 'ping', RESOLVED)

    def write_exe(self, path, body):
        path.write_text(f'#!/bin/sh\n{body}\n')
        path.chmod(0o755)

    def on_unit(self, source):
        text = source.read_text()
        for original in (GEMMI, IMG_CACHE):
            self.assertIn(original, text)
            text = text.replace(original, f'{self.unit}{original}')
        return text

    def wait_for_text(self, path, expected):
        for _ in range(50):
            if path.exists() and path.read_text() == expected:
                return
            subprocess.run(['sleep', '0.1'])
        self.fail(f'{path.name} is {path.read_text() if path.exists() else None!r}')

    def run_script(self, script, *args, **extra_env):
        env = {'PATH': f'{self.bin}:/usr/bin:/bin', **QUICK_WAITS, **extra_env}
        return subprocess.run([os.environ.get('MMI_TEST_SHELL', '/bin/sh'), str(script), *args],
                              capture_output=True, text=True, timeout=60, env=env)


class WatcherTests(UnitStandIn):
    def run_watcher(self):
        script = self.root / 'gemmi_proxy_watch.sh'
        script.write_text(self.on_unit(WATCHER_SOURCE))
        return self.run_script(script)

    def test_a_proxy_that_found_the_tile_server_is_left_alone(self):
        self.proxy_log.write_text(PROXY_FOUND)
        out = self.run_watcher()
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertFalse(self.slayed.exists())

    def test_restarts_a_fallback_proxy_once_the_tile_server_resolves(self):
        self.proxy_log.write_text(PROXY_FALLBACK)
        out = self.run_watcher()
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertEqual(self.slayed.read_text(), '-f gemmi_proxy\n')
        self.wait_for_text(self.proxy_log, PROXY_FOUND)

    def test_without_dns_the_proxy_is_left_as_it_was(self):
        self.proxy_log.write_text(PROXY_FALLBACK)
        self.write_exe(self.bin / 'ping', UNRESOLVED)
        out = self.run_watcher()
        self.assertEqual(out.returncode, 1, out.stdout + out.stderr)
        self.assertIn('did not resolve within 2s', out.stdout)
        self.assertFalse(self.slayed.exists())
        self.assertEqual(self.proxy_log.read_text(), PROXY_FALLBACK)


class InstallerTests(UnitStandIn):
    def setUp(self):
        super().setUp()
        self.sd = self.root / 'sd'
        self.card_dir = self.sd / 'ge-proxy-autostart'
        self.card_dir.mkdir(parents=True)
        (self.card_dir / 'gemmi_proxy_watch.sh').write_text(WATCHER_SOURCE.read_text())
        self.run_gemmi = self.gemmi / 'run_gemmi.sh'
        self.run_gemmi.write_text(ORIGINAL_RUN_GEMMI)
        self.backup = self.gemmi / 'run_gemmi.sh.pre-autostart'
        self.watcher = self.gemmi / 'gemmi_proxy_watch.sh'
        self.started = self.root / 'started'
        self.write_exe(self.bin / 'watch_shell', f'echo "$@" >> {self.started}')

    def run_installer(self):
        script = self.root / 'ge_proxy_autostart.sh'
        script.write_text(self.on_unit(INSTALLER_SOURCE))
        out = self.run_script(script, str(self.sd), WATCH_SHELL=str(self.bin / 'watch_shell'))
        return out, (self.sd / 'var' / 'ge-proxy-autostart.log').read_text()

    def hook(self):
        return [line for line in self.run_gemmi.read_text().splitlines() if 'ge-proxy-autostart' in line]

    def test_installs_the_watcher_and_starts_it_from_run_gemmi(self):
        out, report = self.run_installer()
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertEqual(self.watcher.read_text(), WATCHER_SOURCE.read_text())
        self.assertTrue(self.run_gemmi.read_text().endswith(ORIGINAL_RUN_GEMMI))
        self.assertEqual(len(self.hook()), 2)
        self.assertIn(f"{self.bin / 'watch_shell'} {self.watcher} > ", self.hook()[1])
        self.assertTrue(all('gemmi_proxy' in line for line in self.hook()), 'ge_restore strips these')
        self.assertEqual(self.backup.read_text(), ORIGINAL_RUN_GEMMI)
        self.wait_for_text(self.started, f'{self.watcher}\n')
        self.assertTrue(report.endswith('RESULT: OK\n'), report)

    def test_a_second_run_adds_no_second_hook_and_keeps_the_first_backup(self):
        self.run_installer()
        out, report = self.run_installer()
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertEqual(len(self.hook()), 2)
        self.assertEqual(self.backup.read_text(), ORIGINAL_RUN_GEMMI)
        self.assertIn('already starts the watcher', report)

    def test_remove_takes_out_the_hook_and_the_watcher(self):
        self.run_installer()
        (self.card_dir / 'REMOVE').write_text('')
        out, report = self.run_installer()
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertEqual(self.run_gemmi.read_text(), ORIGINAL_RUN_GEMMI)
        self.assertFalse(self.watcher.exists())
        self.assertTrue(report.endswith('RESULT: OK\n'), report)

    def test_without_google_earth_nothing_changes(self):
        (self.gemmi / 'gemmi_proxy').unlink()
        out, report = self.run_installer()
        self.assertEqual(out.returncode, 1)
        self.assertIn('run google-earth first', report)
        self.assertEqual(self.run_gemmi.read_text(), ORIGINAL_RUN_GEMMI)
        self.assertFalse(self.watcher.exists())


if __name__ == '__main__':
    unittest.main()
