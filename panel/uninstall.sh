#!/bin/sh
# Remove only the Xiaomi management page integration; ShellCrash stays untouched.
set -eu
C=${SC_CRASHDIR:-/data/ShellCrash}
P=$C/panel
L=${SC_LUCI_ROOT:-/usr/lib/lua/luci}
header=${SC_HEADER:-$L/view/web/inc/header.htm}
AUTO_START=${SC_AUTO_START:-/data/auto_start.sh}

# Read-only LuCI overlay: drop bind mounts first so the stock files are visible again.
if [ -x "$P/luci-overlay.sh" ] || [ -f "$P/luci-overlay.sh" ]; then
 sh "$P/luci-overlay.sh" remove || true
fi

if [ -f "$header" ]; then
 lua - "$header" <<'LUA' || true
local p=arg[1];local f=io.open(p);if not f then return end
local s=f:read('*a');f:close()
local needle='<li><a href="<%=luci.dispatcher.build_url("web","scpanel")%>">ShellCrash</a></li>'
local out=s:gsub(needle:gsub('([%W])','%%%1')..'\r?\n','')
if out==s then return end
local o=assert(io.open(p..'.new','w'));assert(o:write(out));o:close();assert(os.rename(p..'.new',p))
LUA
fi
rm -f "$L/controller/web/scpanel.lua" "$L/view/web/scpanel.htm" 2>/dev/null || true
if [ -f "$AUTO_START" ]; then
 sed -i '/#SC_AX6S_PANEL/d' "$AUTO_START" 2>/dev/null || true
fi
rm -rf "$P"
echo '已移除 ShellCrash 管理页接入；已安装的 ShellCrash 未改动。'
