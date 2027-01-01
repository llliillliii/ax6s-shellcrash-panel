-- HTTP API for the Xiaomi ShellCrash management page.
-- Authenticated by Xiaomi LuCI session; POST additionally requires a per-install CSRF token.
local B = dofile('/data/ShellCrash/panel/lua/backend.lua')
local H = require('luci.http')
local D = require('luci.dispatcher')
local A = {}
local PANEL = B.PANEL
local CSRF = PANEL .. '/panel.csrf'

local function reply(v, code)
 H.status(code or 200)
 H.header('Cache-Control', 'no-store')
 H.prepare_content('application/json')
 H.write(B.json_raw(v))
end
local function text(s)
 H.header('Cache-Control', 'no-store')
 H.prepare_content('text/plain; charset=utf-8')
 H.write(s or '')
end
local function body()
 local n = tonumber(H.getenv('CONTENT_LENGTH')) or 0
 if n > 131072 then return nil end
 -- 1.2.7 LuCI formvalue() only parses form-encoded POST bodies; accept JSON as a fallback.
 local raw = H.formvalue('payload')
 if not raw or raw == '' then
  local ok, content = pcall(H.content)
  if ok and type(content) == 'string' and content ~= '' then raw = content end
 end
 if (not raw or raw == '') and n > 0 then
  local f = io.open('/dev/stdin', 'rb')
  if f then raw = f:read(n); f:close() end
 end
 local ok, d = pcall(B.json.decode, raw or '')
 if ok and type(d) == 'table' then return d end
end
local function csrf_ok()
 local expected = B.read(CSRF):gsub('%s+$', '')
 return #expected > 16 and H.getenv('HTTP_X_SC_CSRF') == expected
end
local function urlencode(s)
 return (tostring(s):gsub('[^%w%.%-_~]', function(c)
  return string.format('%%%02X', string.byte(c))
 end))
end
local function start_job(action, lines, extra)
 if B.read(PANEL .. '/busy') ~= '' then
  if not B.action_lock('expire') then reply({error = 'busy'}, 409); return end
 end
 if not B.action_lock(true) then reply({error = 'busy'}, 409); return end
 local f = assert(io.open(PANEL .. '/pending.env', 'wb'))
 f:write(table.concat(lines or {}, '\n') .. '\n'); f:close()
 if extra then
  local e = assert(io.open(extra.path, 'wb')); e:write(extra.data); e:close()
 end
 local bridge = PANEL .. '/backend/bridge.sh'
 B.run('(sh ' .. B.quote(bridge) .. ' ' .. B.quote(action) .. ' >/dev/null 2>&1) </dev/null >/dev/null 2>&1 &')
 reply({ok = true, action = action})
end

A.panel = function()
 local base = D.build_url('web', 'scpanel')
 local html = B.read(PANEL .. '/ui/index.html'):gsub('@@BASE@@', base)
 H.header('Cache-Control', 'no-store')
 H.prepare_content('text/html; charset=utf-8')
 H.write(html)
end
A.asset = function()
 local name = H.formvalue('name') or ''
 if name ~= 'panel.js' then reply({error = 'not_found'}, 404); return end
 H.header('Cache-Control', 'no-store')
 H.prepare_content('application/javascript; charset=utf-8')
 H.write(B.read(PANEL .. '/ui/panel.js'))
end
A.read = function()
 local kind = H.formvalue('kind') or 'state'
 if kind == 'auth' then
  if B.read(CSRF) == '' then
   B.run('umask 077; head -c 24 /dev/urandom | base64 > ' .. B.quote(CSRF .. '.new')
     .. ' && mv -f ' .. B.quote(CSRF .. '.new') .. ' ' .. B.quote(CSRF))
  end
  reply({token = B.read(CSRF):gsub('%s+$', '')}); return
 end
 if kind == 'state' then reply(B.state()); return
 elseif kind == 'proxies' then reply(B.proxies()); return
 elseif kind == 'subscription' then reply(B.subscription()); return
 elseif kind == 'dns' then reply(B.dns()); return
 elseif kind == 'detect' then
  local d = B.detect(); d.SECRET = nil; reply(d); return
 elseif kind == 'logs' then text(B.logs('core', 65536)); return
 elseif kind == 'actions' then text(B.logs('service', 32768)); return
 end
 reply({error = 'not_found'}, 404)
end

A.control = function()
 if H.getenv('REQUEST_METHOD') ~= 'POST' or not csrf_ok() then reply({error = 'forbidden'}, 403); return end
 local d = body()
 if not d or type(d.action) ~= 'string' then reply({error = 'invalid_action'}, 400); return end
 if d.action == 'select_proxy' then
  local group, name = d.group, d.name
  if type(group) ~= 'string' or type(name) ~= 'string' or #group > 128 or #name > 256 then
   reply({error = 'invalid_node'}, 400); return
  end
  local info = B.proxies()
  local valid = false
  for _, g in ipairs(info.groups) do
   if g.name == group then
    for _, opt in ipairs(g.options) do if opt == name then valid = true end end
   end
  end
  if not valid then reply({error = 'unknown_node'}, 400); return end
  local payload = B.json_raw({name = name})
  local raw, status = B.core_req('/proxies/' .. urlencode(group), 'PUT', payload)
  if status < 200 or status >= 300 then reply({error = 'core_request_failed'}, 503); return end
  local f = io.open(PANEL .. '/actions.log', 'a')
  if f then f:write(os.date('%F %T') .. ' OK [select_proxy]: ' .. group .. ' -> ' .. name .. '\n'); f:close() end
  reply({ok = true, group = group, name = name}); return
 elseif d.action == 'service' then
  if ({start = true, stop = true, restart = true})[d.op or ''] ~= true then reply({error = 'invalid_action'}, 400); return end
  start_job('service', {'op=' .. d.op}); return
 elseif d.action == 'set_dns' then
  local allowed = {dns_mod = true, dns_nameserver = true, dns_fallback = true,
   dns_resolver = true, dns_protect = true, hosts_opt = true, ecs_subnet = true,
   ipv6_dns = true, dns_redir_port = true}
  local values = d.values
  if type(values) ~= 'table' then reply({error = 'invalid_values'}, 400); return end
  local lines = {}
  for k, v in pairs(values) do
   if not allowed[k] or type(v) ~= 'string' or #v > 128 or v:find('[\r\n]') then
    reply({error = 'invalid_values'}, 400); return
   end
   lines[#lines + 1] = k .. '=' .. v
  end
  if #lines == 0 then reply({error = 'invalid_values'}, 400); return end
  table.sort(lines)
  start_job('set_dns', lines); return
 elseif d.action == 'set_sub' then
  local rows = d.rows
  if type(rows) ~= 'table' or #rows > 32 then reply({error = 'invalid_rows'}, 400); return end
  local lines = {}
  for _, r in ipairs(rows) do
   if type(r) ~= 'table' or type(r.name) ~= 'string' or type(r.url) ~= 'string' then
    reply({error = 'invalid_rows'}, 400); return
   end
   local name, url = r.name:gsub('^%s+', ''):gsub('%s+$', ''), r.url:gsub('^%s+', ''):gsub('%s+$', '')
   if #name == 0 or #name > 64 or not name:match('^[A-Za-z0-9_%.%-]+$') then reply({error = 'invalid_rows'}, 400); return end
   if not url:match('^https?://[%w%.%-%:%/%?%&%=%+%_%#%$~,;@!%*%(%)\[\]%%]+$') then reply({error = 'invalid_rows'}, 400); return end
   lines[#lines + 1] = name .. ' ' .. url
  end
  start_job('set_sub', {}, {path = PANEL .. '/pending-providers', data = table.concat(lines, '\n') .. '\n'}); return
 elseif d.action == 'update_sub' then start_job('update_sub', {}); return
 elseif d.action == 'switch_core' then
  if ({singbox = true, meta = true, clash = true, clashpre = true, singboxr = true})[d.core or ''] ~= true then
   reply({error = 'invalid_core'}, 400); return
  end
  start_job('switch_core', {'core=' .. d.core}); return
 elseif d.action == 'clear_logs' then start_job('clear_logs', {}); return
 end
 reply({error = 'unsupported_action'}, 400)
end

return A
