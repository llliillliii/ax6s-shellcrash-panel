"""Tests for the standalone Xiaomi management-page integration (no ShellCrash takeover)."""
import json
import os
import shlex
import time
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PANEL = ROOT / 'panel'


def run(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, **kw)


class PanelIntegrationTests(unittest.TestCase):
    def _sim(self, tmp, core='singbox'):
        d = Path(tmp)
        c = d / 'ShellCrash'
        p = c / 'panel'
        t = d / 'tmp'
        for x in (c / 'configs', c / 'jsons', c / 'yamls', c / 'menus',
                  p / 'backend', p / 'lua', p / 'ui', t):
            x.mkdir(parents=True, exist_ok=True)
        (c / 'configs' / 'ShellCrash.cfg').write_text(
            'crashcore=%s\ndb_port=9999\nsecret=simsecret123\n'
            "dns_mod=mix\ndns_nameserver='223.5.5.5, 1.2.4.8'\n"
            'dns_fallback=1.1.1.1\ndns_protect=ON\n' % core)
        (c / 'configs' / 'providers.cfg').write_text('sub1 https://example.com/sub/one\n')
        (c / 'configs' / 'command.env').write_text(
            "TMPDIR='%s'\nBINDIR='%s'\n" % (t, c))
        (c / 'version').write_text('1.9.4release\n')
        start = c / 'start.sh'
        start.write_text('#!/bin/sh\n'
                         'printf "%s\\n" "$*" >> ' + shlex.quote(str(d / 'starts.log')) + '\n'
                         'exit "${SC_FAIL_START:-0}"\n')
        start.chmod(0o755)
        for name in ('detect.sh', 'bridge.sh'):
            src = PANEL / 'backend' / name
            text = src.read_text().replace('/data/ShellCrash/panel', str(p))
            dst = p / 'backend' / name
            dst.write_text(text)
            dst.chmod(0o755)
        for name in ('backend.lua', 'api.lua'):
            src = PANEL / 'lua' / name
            text = src.read_text().replace('/data/ShellCrash/panel', str(p))
            (p / 'lua' / name).write_text(text)
        for name in ('index.html', 'panel.js'):
            shutil.copy2(PANEL / 'ui' / name, p / 'ui' / name)
        for name in ('panel.hz', 'panel.csrf'):
            (p / name).write_text('100\n' if name == 'panel.hz' else '')
        env = dict(os.environ, SC_CRASHDIR=str(c), SC_PANEL=str(p), SC_TMPDIR=str(t))
        return c, p, t, env

    def _bridge(self, env, action, lines=None, providers=None):
        p = Path(env['SC_PANEL'])
        if lines is not None:
            (p / 'pending.env').write_text('\n'.join(lines) + '\n')
        if providers is not None:
            (p / 'pending-providers').write_text(providers)
        return run(['sh', str(p / 'backend' / 'bridge.sh'), action], env=env)

    def test_detect_never_leaks_secret(self):
        with tempfile.TemporaryDirectory() as d:
            c, p, t, env = self._sim(d)
            r = run(['sh', str(p / 'backend' / 'detect.sh')], env=env)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn('LAYOUT=official', r.stdout)
            self.assertIn('DB_PORT=9999', r.stdout)
            self.assertIn('SECRET_SET=1', r.stdout)
            self.assertNotIn('simsecret123', r.stdout)
            self.assertIn('CORE_CONFIG=' + str(c / 'jsons' / 'config.json'), r.stdout)

    def test_backend_cfg_and_dns_read(self):
        with tempfile.TemporaryDirectory() as d:
            c, p, t, env = self._sim(d)
            stub = Path(d) / 'lua'
            stub.mkdir()
            (stub / 'nixio.lua').write_text('return {bin={b64encode=function(s)return s end}}\n')
            env = dict(env, LUA_PATH=str(stub / '?.lua') + ';;')
            code = ('local B=dofile(%s);local d=B.dns();'
                    'assert(d.dns_mod=="mix",d.dns_mod);'
                    'assert(d.dns_nameserver=="223.5.5.5, 1.2.4.8",d.dns_nameserver);'
                    'assert(B.cfg("secret")=="simsecret123")') % repr(str(p / 'lua' / 'backend.lua'))
            r = run(['lua5.1', '-e', code], env=env)
            self.assertEqual(r.returncode, 0, r.stderr)

    def test_set_dns_applies_and_rejects_invalid(self):
        with tempfile.TemporaryDirectory() as d:
            c, p, t, env = self._sim(d)
            r = self._bridge(env, 'set_dns', ['dns_mod=route', 'dns_fallback=8.8.8.8'])
            self.assertEqual(r.returncode, 0, r.stderr)
            cfg = (c / 'configs' / 'ShellCrash.cfg').read_text()
            self.assertIn('dns_mod=route', cfg)
            self.assertIn('dns_fallback=8.8.8.8', cfg)
            self.assertNotIn('dns_mod=mix', cfg)
            self.assertIn('restart', (Path(d) / 'starts.log').read_text())
            original = cfg
            r = self._bridge(env, 'set_dns', ['dns_mod=evil;rm -rf /'])
            self.assertNotEqual(r.returncode, 0)
            self.assertEqual((c / 'configs' / 'ShellCrash.cfg').read_text(), original)

    def test_set_dns_rolls_back_on_restart_failure(self):
        with tempfile.TemporaryDirectory() as d:
            c, p, t, env = self._sim(d)
            cfg_before = (c / 'configs' / 'ShellCrash.cfg').read_text()
            env = dict(env, SC_FAIL_START='1')
            r = self._bridge(env, 'set_dns', ['dns_mod=route'])
            self.assertNotEqual(r.returncode, 0)
            self.assertEqual((c / 'configs' / 'ShellCrash.cfg').read_text(), cfg_before)

    def test_switch_core_and_rollback(self):
        with tempfile.TemporaryDirectory() as d:
            c, p, t, env = self._sim(d)
            r = self._bridge(env, 'switch_core', ['core=meta'])
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn('crashcore=meta', (c / 'configs' / 'ShellCrash.cfg').read_text())
            before = (c / 'configs' / 'ShellCrash.cfg').read_text()
            r = self._bridge(env, 'switch_core', ['core=hack'])
            self.assertNotEqual(r.returncode, 0)
            self.assertEqual((c / 'configs' / 'ShellCrash.cfg').read_text(), before)
            env = dict(env, SC_FAIL_START='1')
            r = self._bridge(env, 'switch_core', ['core=singbox'])
            self.assertNotEqual(r.returncode, 0)
            self.assertIn('crashcore=meta', (c / 'configs' / 'ShellCrash.cfg').read_text())

    def test_set_sub_and_restore_on_failure(self):
        with tempfile.TemporaryDirectory() as d:
            c, p, t, env = self._sim(d)
            # Official provider generators are stubbed; start.sh restart is the health gate.
            r = self._bridge(env, 'set_sub', ['op=update'],
                             'a https://example.com/a\nb https://example.com/b\n')
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual((c / 'configs' / 'providers.cfg').read_text(),
                             'a https://example.com/a\nb https://example.com/b\n')
            before = (c / 'configs' / 'providers.cfg').read_text()
            env = dict(env, SC_FAIL_START='1')
            r = self._bridge(env, 'set_sub', ['op=update'], 'bad https://example.com/bad\n')
            self.assertNotEqual(r.returncode, 0)
            self.assertEqual((c / 'configs' / 'providers.cfg').read_text(), before)

    def test_menu_inject_and_remove_idempotent(self):
        with tempfile.TemporaryDirectory() as d:
            header = Path(d) / 'header.htm'
            original = '<ul><li>路由状态</li></ul>\n<ul><li>路由设置</li></ul>\n<ul><li>其他</li></ul>\n'
            header.write_text(original)
            env = dict(os.environ, SC_HEADER=str(header), SC_CRASHDIR=str(Path(d) / 'ShellCrash'))
            r = run(['lua5.1', str(PANEL / 'menu.lua')], env=env)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(header.read_text().count('build_url("web","scpanel")'), 3)
            self.assertIn('路由状态', header.read_text())
            injected = header.read_text()
            # Second run is a no-op.
            r = run(['lua5.1', str(PANEL / 'menu.lua')], env=env)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(header.read_text(), injected)
            # Uninstall removes only the injected entries.
            r = run(['sh', str(PANEL / 'uninstall.sh')], env=env)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(header.read_text(), original)

    def test_menu_replaces_legacy_link_without_duplicates(self):
        with tempfile.TemporaryDirectory() as d:
            header = Path(d) / 'header.htm'
            original = ('<ul><li><a href="<%=luci.dispatcher.build_url("web","shellcrash")%>">'
                        'ShellCrash</a></li></ul>\n')
            header.write_text(original)
            env = dict(os.environ, SC_HEADER=str(header))
            r = run(['lua5.1', str(PANEL / 'menu.lua')], env=env)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(header.read_text().count('build_url("web","scpanel")'), 1)
            self.assertNotIn('build_url("web","shellcrash")', header.read_text())

    def test_check_script_reports_status(self):
        with tempfile.TemporaryDirectory() as d:
            c, p, t, env = self._sim(d)
            luci = Path(d) / 'luci'
            (luci / 'controller' / 'web').mkdir(parents=True)
            (luci / 'view' / 'web' / 'inc').mkdir(parents=True)
            header = luci / 'view' / 'web' / 'inc' / 'header.htm'
            header.write_text('<ul></ul>\n')
            (luci / 'controller' / 'web' / 'scpanel.lua').write_text('-- controller\n')
            (luci / 'view' / 'web' / 'scpanel.htm').write_text('<html></html>\n')
            (p / 'lua' / 'api.lua').write_text('return {}\n')
            env = dict(env, SC_LUCI_ROOT=str(luci), SC_HEADER=str(header))
            r = run(['sh', str(PANEL / 'check.sh')], env=env)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn('菜单注入: MISSING', r.stdout)
            run(['lua5.1', str(PANEL / 'menu.lua')], env=env, check=True)
            r = run(['sh', str(PANEL / 'check.sh')], env=env)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn('菜单注入: OK', r.stdout)
            self.assertNotIn('MISSING', r.stdout)

    def test_frontend_and_api_action_contract(self):
        api = (PANEL / 'lua' / 'api.lua').read_text()
        js = (PANEL / 'ui' / 'panel.js').read_text()
        for action in ('select_proxy', 'service', 'set_dns', 'set_sub', 'update_sub',
                       'switch_core', 'clear_logs'):
            self.assertIn("d.action == '" + action + "'", api)
            self.assertIn("'" + action + "'", js)
        for kind in ('auth', 'state', 'proxies', 'subscription', 'dns', 'logs'):
            self.assertIn("'" + kind + "'", api)
        # 1.2.7 LuCI formvalue() does not parse raw application/json bodies.
        self.assertIn('application/x-www-form-urlencoded', js)
        self.assertIn("body.set('payload'", js)
        self.assertIn("H.content", api)
        # Lua cjson encodes empty tables as {}; the UI must tolerate non-array fields.
        self.assertIn('function arr(v){return Array.isArray(v)?v:[]}', js)
        self.assertIn('arr(g.options)', js)
        self.assertIn('arr(d.groups)', js)
        self.assertIn('arr(d.rows)', js)
        self.assertIn('#p.options > 0', (PANEL / 'lua' / 'backend.lua').read_text())
        code = ("const fs=require('fs');const s=fs.readFileSync(%r,'utf8');"
                "const m=s.match(/function arr\\(v\\)\\{[^}]*\\}/);eval(m[0]);"
                "if(!Array.isArray(arr({}))||arr({}).length!==0||arr([1]).length!==1)process.exit(1)"
                % str(PANEL / 'ui' / 'panel.js'))
        r = run(['node', '-e', code])
        self.assertEqual(r.returncode, 0, r.stderr)

    def _cgi_post(self, env, csrf, ct, payload):
        """Drive api.lua through a LuCI-like CGI stub that only parses form bodies."""
        p = Path(env['SC_PANEL'])
        stub = Path(env['SC_LUA_STUB'])
        out = Path(env['SC_OUT'])
        code = (
            'package.path=os.getenv("SC_LUA_STUB").."/?.lua;"..package.path\n'
            'local A=dofile(os.getenv("SC_PANEL").."/lua/api.lua")\n'
            'A.control()\n'
        )
        body = ('payload=' + payload) if ct == 'application/x-www-form-urlencoded' else payload
        e = dict(env, REQUEST_METHOD='POST', CONTENT_TYPE=ct,
                 CONTENT_LENGTH=str(len(body.encode())), HTTP_X_SC_CSRF=csrf)
        r = run(['lua5.1', '-e', code], input=body, env=e)
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads(out.read_text() or '{}')

    def test_api_post_accepts_form_payload_and_raw_json(self):
        with tempfile.TemporaryDirectory() as d:
            c, p, t, env = self._sim(d)
            stub = Path(d) / 'stub' / 'luci'
            stub.mkdir(parents=True)
            (stub / 'dispatcher.lua').write_text(
                'return {build_url=function(...) return "/web/scpanel" end}\n')
            (stub / 'http.lua').write_text(
                'local H={}\n'
                'function H.getenv(k) return os.getenv(k) end\n'
                'function H.formvalue(k)\n'
                ' if (os.getenv("CONTENT_TYPE") or ""):find("x-www-form-urlencoded",1,true) then\n'
                '  local s=io.read(tonumber(os.getenv("CONTENT_LENGTH")) or 0) or ""\n'
                '  for pair in s:gmatch("[^&]+") do\n'
                '   local key,val=pair:match("^([^=]+)=(.*)$")\n'
                '   if key==k then return (val or ""):gsub("+"," "):gsub("%%(%x%x)",'
                'function(h) return string.char(tonumber(h,16)) end) end\n'
                '  end\n'
                ' end\n'
                'end\n'
                'function H.content() return io.read(tonumber(os.getenv("CONTENT_LENGTH")) or 0) end\n'
                'function H.status() end\n'
                'function H.header() end\n'
                'function H.prepare_content() end\n'
                'function H.write(s)\n'
                ' local f=assert(io.open(os.getenv("SC_OUT"),"wb"));f:write(s);f:close()\n'
                'end\n'
                'return H\n')
            (Path(d) / 'nixio.lua').write_text(
                'return {bin={b64encode=function(s)return s end}}\n')
            env = dict(env, SC_LUA_STUB=str(Path(d) / 'stub'),
                       SC_OUT=str(Path(d) / 'out.json'),
                       LUA_PATH=str(Path(d) / '?.lua') + ';;')
            csrf = 'c' * 32
            (p / 'panel.csrf').write_text(csrf + '\n')
            data = json.dumps({'action': 'clear_logs'})
            r = self._cgi_post(env, csrf, 'application/x-www-form-urlencoded', data)
            self.assertTrue(r.get('ok'), r)
            self.assertEqual(r.get('action'), 'clear_logs')
            time.sleep(0.3)
            (p / 'busy').unlink(missing_ok=True)
            r = self._cgi_post(env, csrf, 'application/json', data)
            self.assertTrue(r.get('ok'), r)
            # Wrong CSRF token is always rejected.
            r = self._cgi_post(env, 'wrong-token', 'application/x-www-form-urlencoded', data)
            self.assertEqual(r.get('error'), 'forbidden')

    def test_detect_reads_official_command_env_tmpdir(self):
        with tempfile.TemporaryDirectory() as d:
            c, p, t, env = self._sim(d)
            custom = Path(d) / 'custom_tmp'
            (c / 'configs' / 'command.env').write_text(
                "TMPDIR='%s'\nBINDIR='%s'\n" % (custom, c))
            e = dict(env)
            e.pop('SC_TMPDIR', None)
            r = run(['sh', str(p / 'backend' / 'detect.sh')], env=e)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn('TMPDIR=' + str(custom), r.stdout)
            self.assertIn('BINDIR=' + str(c), r.stdout)
            self.assertIn('FIREWALL_MOD=', r.stdout)

    def test_subscription_generator_failure_and_success(self):
        with tempfile.TemporaryDirectory() as d:
            c, p, t, env = self._sim(d)
            menus = c / 'menus'
            for name in ('libs', 'starts'):
                (c / name).mkdir(exist_ok=True)
            (c / 'libs' / 'get_config.sh').write_text(
                '. "$CRASHDIR/configs/ShellCrash.cfg"\n')
            for name in ('set_config.sh', 'check_cmd.sh', 'web_get.sh',
                         'web_get_bin.sh', 'urlencode.sh', 'logger.sh', 'set_cron.sh'):
                (c / 'libs' / name).write_text(':\n')
            (c / 'starts' / 'check_core.sh').write_text('check_core(){ :; }\n')
            (c / 'menus' / '1_start.sh').write_text(': # ${set_cron}\n')
            (c / 'menus' / '6_core_config.sh').write_text(
                'gen_singbox_providers(){ echo "生成配置文件出错，请仔细检查输入！"; return 1; }\n')
            (c / 'jsons' / 'config.json').write_text('{}\n')
            original = (c / 'configs' / 'providers.cfg').read_text()
            r = self._bridge(env, 'set_sub', ['op=update'], 'bad https://example.com/bad\n')
            self.assertNotEqual(r.returncode, 0)
            self.assertEqual((c / 'configs' / 'providers.cfg').read_text(), original)
            log = Path(d) / 'starts.log'
            self.assertNotIn('restart', log.read_text() if log.exists() else '')
            (c / 'menus' / '6_core_config.sh').write_text(
                'gen_singbox_providers(){\n'
                ' echo "{\\"ok\\":true}" > "$CRASHDIR/jsons/config.json"\n'
                ' echo "配置文件生成成功！"; read -p "是否立即启动？" res\n'
                '}\n')
            r = self._bridge(env, 'set_sub', ['op=update'], 'good https://example.com/good\n')
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn('good https://example.com/good',
                          (c / 'configs' / 'providers.cfg').read_text())
            self.assertIn('restart', (Path(d) / 'starts.log').read_text())

    def test_dns_allows_doh_and_busy_lock_expires(self):
        with tempfile.TemporaryDirectory() as d:
            c, p, t, env = self._sim(d)
            r = self._bridge(env, 'set_dns', ['dns_fallback=https://dns.google/dns-query'])
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn('dns_fallback=https://dns.google/dns-query',
                          (c / 'configs' / 'ShellCrash.cfg').read_text())
            (p / 'busy').write_text(str(int(time.time()) - 300) + '\n')
            code = ('local B=dofile(%s);'
                    'assert(B.action_lock("expire")==true);'
                    'assert(B.action_lock("expire")==false)') % repr(str(p / 'lua' / 'backend.lua'))
            r = run(['lua5.1', '-e', code], env=env)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertFalse((p / 'busy').exists())


if __name__ == '__main__':
    unittest.main()
