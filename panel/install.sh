#!/bin/sh
# Integrate an existing ShellCrash installation into the Xiaomi router web UI.
# Does NOT install, patch, restart, or take over ShellCrash itself.
# On MiWiFi 1.2.7 the LuCI directory lives on a read-only squashfs; in that case
# the panel is installed through a bind-mount overlay kept under /data.
set -eu
source=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
C=${SC_CRASHDIR:-/data/ShellCrash}
P=$C/panel
T=${SC_TOOLDIR:-/data/ShellCrash-tool}
L=${SC_LUCI_ROOT:-/usr/lib/lua/luci}
AUTO_START=${SC_AUTO_START:-/data/auto_start.sh}
fail(){ echo "$*" >&2;exit 1; }
[ "$(id -u)" = 0 ] || fail '请以 root 执行'
[ "$(uname -m)" = aarch64 ] || fail '仅支持 ARM64（aarch64）红米 AX6S / RB03'
grep -q "HARDWARE 'RB03'" /usr/share/xiaoqiang/xiaoqiang_version 2>/dev/null || fail '未检测到 RB03 硬件'
[ -f /data/etc/crontabs/root ] || fail '未检测到小米镜像化系统'
for cmd in lua curl base64 head pidof date awk sed grep md5sum;do command -v "$cmd" >/dev/null || fail "缺少依赖：$cmd";done
lua -e 'require("cjson");require("luci.http");require("nixio")' || fail 'LuCI/Lua 依赖不完整'
sh "$source/backend/detect.sh" >/dev/null || fail '未检测到已安装的 ShellCrash；请先安装 ShellCrash 本体'
[ -f "$L/view/web/inc/header.htm" ] || fail '未找到小米管理页菜单文件'
mkdir -p "$P/backend" "$P/lua" "$P/ui"

relocate(){
 SC_SRC=$1 SC_DST=$2 SC_P=$P SC_C=$C SC_T=$T lua - <<'LUA'
local f=assert(io.open(os.getenv('SC_SRC'),'rb'));local s=f:read('*a');f:close()
local P,C,T=os.getenv('SC_P'),os.getenv('SC_C'),os.getenv('SC_T')
-- Lua 5.1 has no '?' quantifier; use placeholders so replacements are never rescanned.
s=s:gsub('/data/ShellCrash/panel','\1P\1')
s=s:gsub('/data/ShellCrash%-tool','\1T\1')
s=s:gsub('/data/ShellCrash','\1C\1')
s=s:gsub('\1P\1',P):gsub('\1T\1',T):gsub('\1C\1',C)
local o=assert(io.open(os.getenv('SC_DST'),'wb'));o:write(s);o:close()
LUA
}

relocate "$source/backend/detect.sh" "$P/backend/detect.sh"
relocate "$source/backend/bridge.sh" "$P/backend/bridge.sh"
chmod 755 "$P/backend/detect.sh" "$P/backend/bridge.sh"
relocate "$source/lua/backend.lua" "$P/lua/backend.lua"
relocate "$source/lua/api.lua" "$P/lua/api.lua"
cp "$source/ui/index.html" "$source/ui/panel.js" "$P/ui/"
cp "$source/check.sh" "$P/check.sh"
chmod 755 "$P/check.sh"
cp "$source/luci-overlay.sh" "$P/luci-overlay.sh"
chmod 755 "$P/luci-overlay.sh"
# Keep a local copy of the reversible 1.2.7 optimizer for offline rollback.
[ ! -f "$source/../tools/optimize_127.sh" ] || cp "$source/../tools/optimize_127.sh" "$P/optimize_127.sh"

# BusyBox test -w uses mode bits and returns true for root on a read-only squashfs,
# so probe by actually creating a file.
writable_luci(){
 p1="$L/controller/.scpanel-w.$$"; p2="$L/view/web/.scpanel-w.$$"
 ( : > "$p1" ) 2>/dev/null || return 1
 ( : > "$p2" ) 2>/dev/null || { rm -f "$p1"; return 1; }
 rm -f "$p1" "$p2"
 return 0
}

overlay=0
if [ "${SC_LUCI_RO:-0}" = 1 ] || ! writable_luci; then
 overlay=1
 echo '检测到只读 LuCI 目录，启用覆盖挂载模式（原始文件不改动）'
 sh "$source/luci-overlay.sh" setup
fi

relocate "$source/lua/controller.lua" "$L/controller/web/scpanel.lua"
cp "$source/lua/view.htm" "$L/view/web/scpanel.htm"
[ -f "$P/header-before.htm" ] || cp "$L/view/web/inc/header.htm" "$P/header-before.htm"

# Cache kernel clock ticks once so the status page can show accurate uptime.
s=$$; a=$(sed 's/.*) //' "/proc/$s/stat" 2>/dev/null | awk '{print $20}' || true); sleep 1
b=$(sed 's/.*) //' "/proc/$s/stat" 2>/dev/null | awk '{print $20}' || true)
a=${a:-0}; b=${b:-0}
hz=$((b - a)) || hz=0
[ "$hz" -ge 50 ] && [ "$hz" -le 4096 ] && printf '%s\n' "$hz" > "$P/panel.hz" || true

if ! SC_HEADER="${SC_HEADER:-$L/view/web/inc/header.htm}" lua "$source/menu.lua"; then
 rm -f "$L/controller/web/scpanel.lua" "$L/view/web/scpanel.htm"
 fail '管理页菜单注入失败，已保留原 header.htm'
fi

if [ "$overlay" = 1 ]; then
 # Re-apply the bind mounts at boot through the ShellCrash snapshot startup hook.
 hook="[ -x $P/luci-overlay.sh ] && sh $P/luci-overlay.sh ensure #SC_AX6S_PANEL"
 if [ -f "$AUTO_START" ]; then
  grep -qF '#SC_AX6S_PANEL' "$AUTO_START" || printf '%s\n' "$hook" >> "$AUTO_START"
 else
  printf '#用于自定义需要开机启动的功能或者命令，会在开机后自动运行\n%s\n' "$hook" > "$AUTO_START"
 fi
fi

cat > "$P/env" <<EOF
CRASHDIR=$C
PANEL=$P
TOOLDIR=$T
LUCI_ROOT=$L
OVERLAY=$overlay
EOF
echo '已接入小米管理页：打开路由器管理页，点击菜单「ShellCrash」。'
if [ "$overlay" = 1 ]; then
 echo '已启用只读根目录的覆盖挂载；重启后由 /data/auto_start.sh 自动恢复。'
fi
echo 'ShellCrash 本体、开机启动与守护进程均未改动。'
