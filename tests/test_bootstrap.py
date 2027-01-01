"""Tests for the one-line SSH bootstrap entrypoint."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class BootstrapTests(unittest.TestCase):
    def test_setup_script_contract(self):
        s = (ROOT / 'setup.sh').read_text()
        self.assertIn('cdn.jsdelivr.net/gh/llliillliii/ax6s-shellcrash-panel@', s)
        self.assertIn('PANEL_BASE', s)
        self.assertIn('PANEL_REF', s)
        self.assertRegex(s, r'REF=\$\{PANEL_REF:-[0-9a-f]{40}\}')
        self.assertNotIn('https://raw.githubusercontent.com', s)
        self.assertNotIn('https://codeload.github.com', s)
        for mode in ('--check', '--uninstall', 'optimize_127.sh" --apply', 'panel/install.sh'):
            self.assertIn(mode, s)
        self.assertNotIn('install.sh --install', s)
        self.assertNotIn('bootstrap.sh', s)
        # Every runtime file listed in setup.sh must exist in the repository.
        for line in s.splitlines():
            if line.startswith(('panel/', 'tools/')):
                for token in line.split():
                    token = token.strip("'\"")
                    if token.startswith(('panel/', 'tools/')):
                        self.assertTrue((ROOT / token).is_file(), token)

    def test_panel_install_keeps_local_optimizer(self):
        s = (ROOT / 'panel' / 'install.sh').read_text()
        self.assertIn('optimize_127.sh', s)
        self.assertIn('"$P/optimize_127.sh"', s)

    def test_readme_documents_one_line_command(self):
        s = (ROOT / 'README.md').read_text()
        self.assertIn('curl -fsSL https://gcore.jsdelivr.net/gh/llliillliii/ax6s-shellcrash-panel@main/setup.sh | sh', s)
        self.assertIn('--uninstall', s)
        self.assertNotIn('完整部署', s)


if __name__ == '__main__':
    unittest.main()
