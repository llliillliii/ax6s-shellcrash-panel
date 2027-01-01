"""Tests for the read-only LuCI bind-mount overlay (MiWiFi 1.2.7 squashfs)."""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OVERLAY = ROOT / 'panel' / 'luci-overlay.sh'

MOCK_MOUNT = ('#!/bin/sh\n'
              'echo "mount $*" >> "$SC_MOCK_LOG"\n'
              'prev=""; last=""\n'
              'for a in "$@"; do prev="$last"; last="$a"; done\n'
              'echo "none $last fuse 0 0" >> "$SC_PROC_MOUNTS"\n')
MOCK_UMOUNT = ('#!/bin/sh\n'
               'echo "umount $*" >> "$SC_MOCK_LOG"\n'
               'grep -v " $1 " "$SC_PROC_MOUNTS" > "$SC_PROC_MOUNTS.tmp" 2>/dev/null || true\n'
               'mv "$SC_PROC_MOUNTS.tmp" "$SC_PROC_MOUNTS" 2>/dev/null || true\n')


class LuciOverlayTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        self.luci = root / 'luci'
        (self.luci / 'controller' / 'web').mkdir(parents=True)
        (self.luci / 'view' / 'web' / 'inc').mkdir(parents=True)
        (self.luci / 'controller' / 'web' / 'index.lua').write_text('-- stock controller\n')
        (self.luci / 'view' / 'web' / 'inc' / 'header.htm').write_text('<ul></ul>\n')
        (self.luci / 'view' / 'web' / 'home.htm').write_text('home\n')
        self.crash = root / 'ShellCrash'
        self.crash.mkdir()
        self.mounts = root / 'mounts'
        self.mounts.write_text('')
        self.log = root / 'mock.log'
        self.log.write_text('')
        stub = root / 'bin'
        stub.mkdir()
        for name, content in (('mount', MOCK_MOUNT), ('umount', MOCK_UMOUNT)):
            p = stub / name
            p.write_text(content)
            p.chmod(0o755)
        self.env = dict(os.environ, SC_LUCI_ROOT=str(self.luci), SC_CRASHDIR=str(self.crash),
                        SC_PROC_MOUNTS=str(self.mounts), SC_MOCK_LOG=str(self.log),
                        PATH=str(stub) + ':' + os.environ['PATH'])
        self.ov = self.crash / 'panel' / 'luci'

    def tearDown(self):
        self.tmp.cleanup()

    def run_overlay(self, action):
        return subprocess.run(['sh', str(OVERLAY), action], env=self.env,
                              capture_output=True, text=True)

    def test_setup_copies_and_binds(self):
        r = self.run_overlay('setup')
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue((self.ov / 'controller' / 'web' / 'index.lua').is_file())
        self.assertTrue((self.ov / 'view' / 'web' / 'inc' / 'header.htm').is_file())
        log = self.log.read_text()
        self.assertIn('-o bind %s/controller %s/controller' % (self.ov, self.luci), log)
        self.assertIn('-o bind %s/view %s/view' % (self.ov, self.luci), log)
        self.assertIn(' %s/controller ' % self.luci, self.mounts.read_text())
        self.assertIn(' %s/view ' % self.luci, self.mounts.read_text())
        self.assertIn('覆盖挂载: OK', self.run_overlay('status').stdout)

    def test_ensure_remounts_after_boot_and_is_noop_when_mounted(self):
        self.assertEqual(self.run_overlay('setup').returncode, 0)
        self.mounts.write_text('')
        r = self.run_overlay('ensure')
        self.assertEqual(r.returncode, 0, r.stderr)
        txt = self.mounts.read_text()
        self.assertIn(' %s/controller ' % self.luci, txt)
        self.assertIn(' %s/view ' % self.luci, txt)
        log1 = self.log.read_text()
        self.assertEqual(self.run_overlay('ensure').returncode, 0)
        self.assertEqual(self.log.read_text(), log1)

    def test_remove_unmounts_and_cleans_overlay(self):
        self.assertEqual(self.run_overlay('setup').returncode, 0)
        r = self.run_overlay('remove')
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(self.ov.exists())
        self.assertIn('umount %s/controller' % self.luci, self.log.read_text())
        self.assertIn('umount %s/view' % self.luci, self.log.read_text())
        self.assertNotIn(' %s/controller ' % self.luci, self.mounts.read_text())

    def test_install_uninstall_wire_overlay_and_boot_hook(self):
        install = (ROOT / 'panel' / 'install.sh').read_text()
        uninstall = (ROOT / 'panel' / 'uninstall.sh').read_text()
        check = (ROOT / 'panel' / 'check.sh').read_text()
        self.assertIn('writable_luci', install)
        self.assertIn('SC_LUCI_RO', install)
        self.assertIn('scpanel-w', install)
        self.assertIn('luci-overlay.sh" setup', install)
        self.assertIn('#SC_AX6S_PANEL', install)
        self.assertIn('auto_start.sh', install)
        self.assertIn('luci-overlay.sh" remove', uninstall)
        self.assertIn('#SC_AX6S_PANEL', uninstall)
        self.assertIn('luci-overlay.sh', check)
        self.assertIn('luci-overlay.sh', (ROOT / 'setup.sh').read_text())
        self.assertTrue((ROOT / 'panel' / 'luci-overlay.sh').is_file())


if __name__ == '__main__':
    unittest.main()
