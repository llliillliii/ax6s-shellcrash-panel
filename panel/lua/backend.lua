-- Pure integration backend for an existing ShellCrash installation.
-- Reads official ShellCrash paths/configuration; never replaces or patches ShellCrash.
local M = {PANEL = os.getenv('SC_PANEL') or '/data/ShellCrash/panel'}
M.json = require('cjson')
M.BUSY_TTL = 180

function M.read(p, max)
 local f = io.open(p, 'rb'); if not f then return '' end
 local s = f:read(max or '*a') or ''; f:close(); return s
end
function M.write(p, s)
 local f = assert(io.open(p, 'wb')); assert(f:write(s)); f:close()
end
function M.trim(s) return (tostring(s or ''):gsub('^%s+', ''):gsub('%s+$', '')) end
function M.quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
function M.exec(cmd)
 local p = io.popen(cmd); local out = p:read('*a'); p:close(); return out or ''
end
function M.run(cmd) return os.execute(cmd) == 0 end
function M.b64(s) return require('nixio').bin.b64encode(s or '') end
function M.json_raw(v)
 local s = M.json.encode(v)
 -- Xiaomi's Lua cjson escapes '/'; unescape for readability and sed compatibility.
 return (s:gsub('\\/', '/'))
end
function M.load(p, default)
 local ok, v = pcall(M.json.decode, M.read(p))
 if ok and type(v) == 'table' then return v end
 return default or {}
end

function M.detect()
 local out = M.exec('sh ' .. M.quote(M.PANEL .. '/backend/detect.sh') .. ' 2>/dev/null')
 local d = {}
 for line in out:gmatch('[^\r\n]+') do
  local k, v = line:match('^([A-Z_]+)=(.*)$')
  if k then d[k] = M.trim(v) end
 end
 M._d = d
 d.SECRET = M.cfg('secret')
 return d
end

function M.d()
 return M._d or M.detect()
end
function M.c() return (M.d().CRASHDIR or '/data/ShellCrash') end
function M.t() return (M.d().TMPDIR or '/tmp/ShellCrash') end

function M.cfg(key)
 local s = M.read(M.c() .. '/configs/ShellCrash.cfg')
 local v = s:match('\n?%s*' .. key:gsub('([%W])', '%%%1') .. '%s*=%s*([^\r\n]*)')
 return M.trim((v or ''):gsub('^[\'"]', ''):gsub('[\'"]$', ''))
end

function M.hz()
 local cached = tonumber(M.read(M.PANEL .. '/panel.hz'))
 if cached and cached >= 50 and cached <= 4096 then return cached end
 local cmd = 's=$$; a=$(sed "s/.*) //" /proc/$s/stat | awk "{print \\$20}"); '
  .. 'sleep 1; b=$(sed "s/.*) //" /proc/$s/stat | awk "{print \\$20}"); echo $((b-a))'
 local out = M.exec(cmd)
 local hz = tonumber((out or ''):match('%d+'))
 if not hz or hz < 50 or hz > 4096 then hz = 100 end
 pcall(M.write, M.PANEL .. '/panel.hz', tostring(hz) .. '\n')
 return hz
end

function M.core_req(path, method, body)
 local d = M.detect()
 local port = tonumber(d.DB_PORT) or 9999
 if port < 1 or port > 65535 then return '', 0 end
 local cmd = 'curl --noproxy "*" -fsS --connect-timeout 2 --max-time 8'
 if d.SECRET ~= '' then cmd = cmd .. ' -H ' .. M.quote('Authorization: Bearer ' .. d.SECRET) end
 if method and method ~= 'GET' then
  cmd = cmd .. ' -X ' .. M.quote(method) .. ' -H "Content-Type: application/json" --data-binary ' .. M.quote(body or '')
 end
 local raw = M.exec(cmd .. ' -w "\\n%{http_code}" ' .. M.quote('http://127.0.0.1:' .. port .. path) .. ' 2>/dev/null')
 local content, status = raw:match('^(.*)\n(%d%d%d)$')
 return content or '', tonumber(status) or 0
end

function M.pid()
 local n = tonumber(M.read(M.t() .. '/core.pid'))
 if n and n > 1 and M.read('/proc/' .. n .. '/cmdline'):find('CrashCore', 1, true) then return n end
 local out = M.exec('pidof CrashCore 2>/dev/null')
 n = tonumber(out:match('^(%d+)'))
 return n or 0
end

function M.state()
 local d = M.detect()
 local pid = M.pid()
 local stat = M.read('/proc/' .. pid .. '/status')
 local mem = {}
 for k, v in M.read('/proc/meminfo'):gmatch('([%w_]+):%s+(%d+)') do mem[k] = tonumber(v) end
 local raw, status = M.core_req('/version')
 local api_version = ''
 if status >= 200 and status < 300 then
  local ok, obj = pcall(M.json.decode, raw)
  if ok and type(obj) == 'table' then api_version = obj.version or '' end
 end
 local uptime = ''
 if pid > 0 then
  local boot = tonumber(M.read('/proc/uptime'):match('^(%d+%.%d+)'))
  local st = M.read('/proc/' .. pid .. '/stat')
  local rest = st:match('%) (.*)$') or ''
  local fields = {}
  for f in rest:gmatch('%S+') do fields[#fields + 1] = f end
  -- field 22 of /proc/PID/stat is field 20 after the closing parenthesis.
  local start = tonumber(fields[20])
  if boot and start then
   local sec = math.floor(boot - start / M.hz())
   if sec >= 0 then uptime = sec end
  end
 end
 return {
  ok = d.CRASHDIR ~= nil and d.START_CMD ~= nil,
  layout = d.LAYOUT or 'official',
  running = pid > 0,
  pid = pid,
  core = d.CORE or M.cfg('crashcore'),
  core_version = (api_version ~= '' and api_version) or d.CORE_V or M.cfg('core_v'),
  api_ok = status >= 200 and status < 300,
  api_port = tonumber(d.DB_PORT) or 9999,
  rss_kb = tonumber(stat:match('VmRSS:%s+(%d+)')) or 0,
  mem_available_kb = mem.MemAvailable or mem.MemFree or 0,
  mem_total_kb = mem.MemTotal or 0,
  uptime_sec = uptime,
  tool_version = M.read((d.TOOL_PRESENT == '1'
   and ((d.TOOLDIR or '/data/ShellCrash-tool') .. '/version')
   or (M.c() .. '/version')), 64),
  script_version = M.read(M.c() .. '/version', 64),
  busy = M.read(M.PANEL .. '/busy') ~= '',
  last_action = M.load(M.PANEL .. '/last-action.json', {}),
 }
end

function M.proxies()
 local raw, status = M.core_req('/proxies')
 if status < 200 or status >= 300 then return {ok = false, groups = {}} end
 local ok, obj = pcall(M.json.decode, raw)
 if not ok or type(obj) ~= 'table' or type(obj.proxies) ~= 'table' then return {ok = false, groups = {}} end
 local groups, nodes = {}, {}
 for name, p in pairs(obj.proxies) do
  if type(p) == 'table' and type(p.type) == 'string' then
   local item = {name = name, type = p.type, now = p.now or '', alive = p.alive}
   if p.type == 'Selector' or p.type == 'URLTest' or p.type == 'Fallback' or p.type == 'LoadBalance' then
    -- Lua cjson encodes an empty table as {} (object); omit it so the UI sees a list.
    if type(p.options) == 'table' and #p.options > 0 then item.options = p.options end
    groups[#groups + 1] = item
   else
    nodes[#nodes + 1] = item
   end
  end
 end
 table.sort(groups, function(a, b) return a.name < b.name end)
 table.sort(nodes, function(a, b) return a.name < b.name end)
 return {ok = true, groups = groups, nodes = nodes}
end

function M.subscription()
 local d = M.detect()
 local entries = {}
 for line in M.read(d.SUB_CONFIG or '/data/ShellCrash/configs/providers.cfg'):gmatch('[^\r\n]+') do
  local name, url = line:match('^%s*(%S+)%s+(https?://%S+)%s*$')
  if name and url and #entries < 32 then entries[#entries + 1] = {name = name, url = url} end
 end
 return {path = d.SUB_CONFIG, rows = entries, can_generate = d.GEN_PROVIDERS == '1'}
end

DNS_KEYS = {'dns_mod', 'dns_nameserver', 'dns_fallback', 'dns_resolver',
            'dns_protect', 'hosts_opt', 'ecs_subnet', 'ipv6_dns', 'dns_redir_port'}
function M.dns()
 local out = {}
 for _, k in ipairs(DNS_KEYS) do out[k] = M.cfg(k) end
 return out
end

function M.logs(kind, max)
 local d = M.detect()
 local files = {}
 if kind == 'service' then
  files[#files + 1] = d.LOG_FILE
  files[#files + 1] = M.PANEL .. '/actions.log'
 else
  files[#files + 1] = d.LOG_FILE
  files[#files + 1] = M.t() .. '/core.log'
  files[#files + 1] = M.PANEL .. '/actions.log'
 end
 local chunks = {}
 for _, p in ipairs(files) do
  local text = M.read(p, max or 65536)
  if text ~= '' then chunks[#chunks + 1] = '=== ' .. p .. ' ===\n' .. text end
 end
 local result = table.concat(chunks, '\n')
 -- Hide subscription credentials from browser output.
 result = result:gsub('https?://[^%s"\']+', '[链接已隐藏]')
 return result
end

function M.action_lock(mode)
 local p = M.PANEL .. '/busy'
 if mode == true then
  local f = io.open(p, 'wx')
  if not f then return false end
  f:write(tostring(os.time())); f:close()
  return true
 elseif mode == 'expire' then
  local ts = tonumber(M.read(p, 32))
  if ts and os.time() - ts > M.BUSY_TTL then
   os.remove(p)
   return true
  end
  return false
 end
 os.remove(p)
 return true
end

return M
