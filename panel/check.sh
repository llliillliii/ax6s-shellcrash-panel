#!/bin/sh
# Read-only diagnostics for the ShellCrash management page integration and 1.2.7 runtime.
set -eu
source=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
L=${SC_LUCI_ROOT:-/usr/lib/lua/luci}
C=${SC_CRASHDIR:-/data/ShellCrash}
header=${SC_HEADER:-$L/view/web/inc/header.htm}
P=$C/panel
echo '=== ShellCrash 探测 ==='
sh "$source/backend/detect.sh" || { echo '未检测到 ShellCrash 安装'; exit 1; }
echo '=== 面板接入状态 ==='
for p in "$L/controller/web/scpanel.lua" "$L/view/web/scpanel.htm" \
         "$P/lua/backend.lua" "$P/lua/api.lua" "$P/ui/index.html" "$P/ui/panel.js"; do
 printf '%-64s %s\n' "$p" "$([ -f "$p" ] && echo OK || echo MISSING)"
done
grep -q 'build_url("web","scpanel")' "$header" 2>/dev/null && echo '菜单注入: OK' || echo '菜单注入: MISSING'
if [ -f "$P/luci-overlay.sh" ]; then
 sh "$P/luci-overlay.sh" status 2>/dev/null || echo '覆盖挂载: 未启用'
else
 echo '覆盖挂载: 未启用'
fi
if [ -f "$P/env" ] && grep -q '^OVERLAY=1$' "$P/env" 2>/dev/null; then
 if grep -q '#SC_AX6S_PANEL' /data/auto_start.sh 2>/dev/null; then
  echo '开机自动挂载钩子: OK'
 else
  echo '开机自动挂载钩子: 缺失（重启后管理页会消失）'
 fi
fi
if [ -f "$P/busy" ]; then
 echo "操作锁: BUSY ($(cat "$P/busy" 2>/dev/null || true))"
else
 echo '操作锁: 空闲'
fi
echo '=== 1.2.7 运行环境检查 ==='
[ -f /data/etc/crontabs/root ] && echo 'Snapshot 持久化 crontab: OK' || echo 'Snapshot 持久化 crontab: 未发现'
if grep -q '^[^#]*otapredownload' /etc/crontabs/root 2>/dev/null; then
 echo '建议优化: 自动 OTA 检查(otapredownload) 仍启用，可能推送固件覆盖'
else
 echo '自动 OTA 检查: 已关闭'
fi
if grep -q '^[^#]*logrotate' /etc/crontabs/root 2>/dev/null; then
 echo '建议优化: logrotate 每 2 分钟写闪存，Snapshot 设备建议注释'
else
 echo 'logrotate 定时写盘: 已关闭'
fi
if command -v nft >/dev/null 2>&1; then
 echo '防火墙后端: nftables 可用'
else
 echo '防火墙后端: 仅 iptables（1.2.7 正常，ShellCrash 会自动选择）'
fi
if [ -f /etc/init.d/qca-nss-ecm ]; then
 echo '建议优化: qca-nss-ecm 存在，Tproxy 模式需关闭 bridge-nf-call-iptables'
fi
