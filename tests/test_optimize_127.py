"""Tests for the reversible MiWiFi 1.2.7 optimization & low-memory protection script."""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / 'tools' / 'optimize_127.sh'
ORIGINAL_CRON = (b'*/5 * * * * command -v sp_check.sh >/dev/null && sp_check.sh\n'
                 b'*/2 * * * * command -v logrotate >/dev/null && logrotate /etc/logrotate.conf\n'
                 b'*/15 * * * * /usr/sbin/ntpsetclock 60 log >/dev/null 2>&1\n'
                 b'* * * * * /usr/sbin/startscene_crontab.lua `/bin/date "+%u %H:%M"`\n'
                 b'48 3,4,5 * * * /usr/sbin/otapredownload >/dev/null 2>&1\n'
                 b'0 3 * * * /usr/sbin/rmportscanresult.sh >/dev/null 2>&1\n'
                 b'*/3 * * * * /usr/sbin/mobile_accel.sh check >/dev/null 2>&1\n').decode()
ORIGINAL_SYSCTL = ('vm.swappiness=80\n'
                   'vm.panic_on_oom=2\n'
                   'net.netfilter.nf_conntrack_max=16384\n'
                   'net.ipv4.tcp_max_tw_buckets=40960\n')
SERVICE_STUB = ('#!/bin/sh\n'
                'n=$(basename "$0")\n'
                'case "$1" in\n'
                ' enabled) [ -f "$SC_SIM_STATE/$n" ] ;;\n'
                ' enable) touch "$SC_SIM_STATE/$n" ;;\n'
                ' disable) rm -f "$SC_SIM_STATE/$n" ;;\n'
                'esac\n')


def run(action, root, state):
    return subprocess.run(['sh', str(SCRIPT), action],
                          env=dict(os.environ, OPT_ROOT=str(root), SC_SIM_STATE=str(state)),
                          capture_output=True, text=True)


class Optimize127Tests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.state = self.root / 'state'
        self.state.mkdir()
        for p in ('etc/crontabs', 'data/etc/crontabs', 'etc/init.d', 'usr/share/xiaoqiang'):
            (self.root / p).mkdir(parents=True, exist_ok=True)
        for f in (self.root / 'etc/crontabs/root', self.root / 'data/etc/crontabs/root'):
            f.write_text(ORIGINAL_CRON)
        (self.root / 'etc/sysctl.conf').write_text(ORIGINAL_SYSCTL)
        (self.root / 'usr/share/xiaoqiang/xiaoqiang_version').write_text(
            "config core 'version'\n\toption HARDWARE 'RB03'\n\toption CHANNEL 'debug'\n")
        for name in ('topomon', 'xq_info_sync_mqtt', 'trafficd'):
            p = self.root / 'etc/init.d' / name
            p.write_text(SERVICE_STUB)
            p.chmod(0o755)
            (self.state / name).touch()

    def tearDown(self):
        self.tmp.cleanup()

    def active_cron(self):
        return '\n'.join(l for l in (self.root / 'etc/crontabs/root').read_text().splitlines()
                         if l.strip() and not l.lstrip().startswith('#'))

    def enabled_services(self):
        return sorted(p.name for p in self.state.iterdir())

    def test_check_is_read_only(self):
        r = run('--check', self.root, self.state)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.count('[建议关闭]'), 10)
        self.assertEqual(r.stdout.count('[建议优化]'), 3)
        self.assertEqual(r.stdout.count('[建议停用]'), 0)
        self.assertEqual((self.root / 'etc/crontabs/root').read_text(), ORIGINAL_CRON)
        self.assertEqual((self.root / 'etc/sysctl.conf').read_text(), ORIGINAL_SYSCTL)
        self.assertEqual(self.enabled_services(), ['topomon', 'trafficd', 'xq_info_sync_mqtt'])
        self.assertFalse((self.root / 'data/ax6s-opt').exists())

    def test_apply_memory_protection_idempotent_and_rollback(self):
        r = run('--apply', self.root, self.state)
        self.assertEqual(r.returncode, 0, r.stderr)
        active = self.active_cron()
        for key in ('otapredownload', 'logrotate', 'sec_cfg_bak', 'sp_check.sh',
                    'startscene_crontab.lua', 'mobile_accel.sh'):
            self.assertNotIn(key, active)
        self.assertIn('ntpsetclock', active)
        self.assertIn('rmportscanresult.sh', active)
        self.assertEqual((self.root / 'etc/crontabs/root').read_text(),
                         (self.root / 'data/etc/crontabs/root').read_text())
        sysctl = (self.root / 'etc/sysctl.conf').read_text()
        self.assertIn('vm.panic_on_oom=0', sysctl)
        self.assertIn('net.netfilter.nf_conntrack_max=8192', sysctl)
        self.assertIn('net.ipv4.tcp_max_tw_buckets=8192', sysctl)
        self.assertIn('vm.swappiness=80', sysctl)
        self.assertEqual(self.enabled_services(), ['topomon', 'trafficd', 'xq_info_sync_mqtt'])
        boot_sysctl = (self.root / 'data/ax6s-opt/sysctl.conf').read_text()
        self.assertIn('vm.panic_on_oom=0', boot_sysctl)
        self.assertIn('net.netfilter.nf_conntrack_max=8192', boot_sysctl)
        self.assertTrue((self.root / 'data/ax6s-opt/boot.sh').is_file())
        self.assertIn('#SC_AX6S_OPT', (self.root / 'data/auto_start.sh').read_text())
        after = (self.root / 'etc/crontabs/root').read_text()
        check = run('--check', self.root, self.state)
        self.assertEqual(check.stdout.count('[建议优化]'), 0)
        self.assertEqual(check.stdout.count('[建议停用]'), 0)
        again = run('--apply', self.root, self.state)
        self.assertEqual(again.returncode, 0, again.stderr)
        self.assertIn('已是优化状态', again.stdout)
        self.assertEqual((self.root / 'etc/crontabs/root').read_text(), after)
        r = run('--rollback', self.root, self.state)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual((self.root / 'etc/crontabs/root').read_text(), ORIGINAL_CRON)
        self.assertEqual((self.root / 'data/etc/crontabs/root').read_text(), ORIGINAL_CRON)
        self.assertEqual((self.root / 'etc/sysctl.conf').read_text(), ORIGINAL_SYSCTL)
        self.assertEqual(self.enabled_services(), ['topomon', 'trafficd', 'xq_info_sync_mqtt'])
        self.assertFalse((self.root / 'data/ax6s-opt/sysctl.conf').exists())
        self.assertFalse((self.root / 'data/ax6s-opt/boot.sh').exists())
        self.assertNotIn('#SC_AX6S_OPT', (self.root / 'data/auto_start.sh').read_text())


    def test_restores_services_disabled_by_older_release(self):
        # Old release disabled topomon/trafficd/xq_info_sync_mqtt; new release must restore them
        # without overwriting the original backup.
        for svc in ('topomon', 'xq_info_sync_mqtt', 'trafficd'):
            (self.state / svc).unlink()
        mark = self.root / 'data/ax6s-opt'
        (mark / 'backup/old').mkdir(parents=True)
        (mark / 'backup/old/_etc_crontabs_root').write_text(ORIGINAL_CRON)
        (mark / 'backup/old/_etc_sysctl.conf').write_text(ORIGINAL_SYSCTL)
        (mark / 'last-apply').write_text('old\n')
        (mark / 'sysctl.conf').write_text(ORIGINAL_SYSCTL)
        (mark / 'boot.sh').write_text('for s in topomon xq_info_sync_mqtt trafficd; do :; done\n')
        (self.root / 'data/auto_start.sh').write_text(
            '[ -x %s/boot.sh ] && sh %s/boot.sh #SC_AX6S_OPT\n' % (mark, mark))
        r = run('--apply', self.root, self.state)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.enabled_services(), ['topomon', 'trafficd', 'xq_info_sync_mqtt'])
        self.assertNotIn('topomon', (mark / 'boot.sh').read_text())
        self.assertEqual((mark / 'last-apply').read_text().strip(), 'old')
        self.assertEqual((self.root / 'etc/crontabs/root').read_text(), ORIGINAL_CRON)

    def test_script_only_touches_reversible_paths(self):
        text = SCRIPT.read_text()
        self.assertIn('/etc/sysctl.conf', text)
        self.assertNotIn('mksquashfs', text)
        self.assertNotIn('\n reboot', text)
        self.assertNotIn('/sbin/reboot', text)
        self.assertNotIn('rm -rf /', text)


if __name__ == '__main__':
    unittest.main()
