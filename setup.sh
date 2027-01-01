#!/bin/sh
# One-line bootstrap for Redmi AX6S / RB03 (MiWiFi 1.2.7) with an existing ShellCrash.
# Pulls only runtime files from jsDelivr CDN (no raw.githubusercontent.com / codeload).
# Usage:
#   curl -fsSL https://cdn.jsdelivr.net/gh/llliillliii/ax6s-shellcrash-panel@main/setup.sh | sh
#   curl -fsSL .../setup.sh | sh -s -- --check
#   curl -fsSL .../setup.sh | sh -s -- --uninstall
# Optional: PANEL_BASE=https://<mirror>/... to override the CDN base URL.
set -eu
mode=${1:-install}
case "$mode" in install|--install|check|--check|uninstall|--uninstall) ;; *)
 echo '用法：sh setup.sh [--check|--uninstall]' >&2; exit 2;; esac
fail(){ echo "$*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail '请以 root 执行'
[ "$(uname -m)" = aarch64 ] || fail '仅支持 ARM64（aarch64）红米 AX6S / RB03'
grep -q "HARDWARE 'RB03'" /usr/share/xiaoqiang/xiaoqiang_version 2>/dev/null || fail '未检测到 RB03 硬件'
[ -f /data/etc/crontabs/root ] || fail '未检测到小米镜像化系统'
for cmd in curl mktemp; do command -v "$cmd" >/dev/null || fail "缺少依赖：$cmd"; done

# Pin a commit so jsDelivr edge caches can never mix an old setup.sh with new files.
# Maintainers bump PIN on every release; users can override with PANEL_REF=<sha>.
REF=${PANEL_REF:-c80c1cf9ec5cadc6fbbbfc0d071131acf3acb55f}
# gcore is tried first: cdn.jsdelivr.net is TLS-reset on some home networks.
BASES=${PANEL_BASE:-https://gcore.jsdelivr.net/gh/llliillliii/ax6s-shellcrash-panel@${REF} https://cdn.jsdelivr.net/gh/llliillliii/ax6s-shellcrash-panel@${REF}}
RUN_FILES='panel/backend/bridge.sh panel/backend/detect.sh panel/check.sh panel/install.sh
panel/lua/api.lua panel/lua/backend.lua panel/lua/controller.lua panel/lua/view.htm
panel/luci-overlay.sh panel/menu.lua panel/uninstall.sh panel/ui/index.html panel/ui/panel.js
tools/optimize_127.sh'
CHECK_FILES='tools/optimize_127.sh panel/check.sh panel/backend/detect.sh panel/luci-overlay.sh'
UNINSTALL_FILES='panel/uninstall.sh panel/luci-overlay.sh tools/optimize_127.sh'

case "$mode" in
 check|--check) FILES=$CHECK_FILES ;;
 uninstall|--uninstall) FILES=$UNINSTALL_FILES ;;
 *) FILES=$RUN_FILES ;;
esac

tmp=$(mktemp -d /tmp/ax6s-setup.XXXXXX)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
src=$tmp/panel
mkdir -p "$src"

fetch(){
 f=$1
 mkdir -p "$src/$(dirname "$f")"
 for b in $BASES; do
  n=0
  while [ "$n" -lt 2 ]; do
   # A unique query string bypasses stale jsDelivr @main edges after a new push.
   if curl -4 -fsSL --connect-timeout 8 --max-time 30 "${b%/}/$f?v=$(date +%s)$$$n" -o "$src/$f" && [ -s "$src/$f" ]; then
    return 0
   fi
   n=$((n + 1))
  done
 done
 echo "拉取失败: $f" >&2
 return 1
}

echo '正在从 jsDelivr CDN 拉取精简版接入包…'
for f in $FILES; do fetch "$f" || fail '网络不可达，可设置 PANEL_BASE 指向其他可用镜像后重试'; done
grep -q 'luci-overlay' "$src/panel/install.sh" || fail 'CDN 返回了旧版本文件，请稍后重试（版本 '${REF}'）'
echo '拉取完成。'
# Keep the optimizer at a stable path so it stays usable even if a later step fails.
mkdir -p /data/ax6s-opt
cp "$src/tools/optimize_127.sh" /data/ax6s-opt/optimize_127.sh
chmod 755 /data/ax6s-opt/optimize_127.sh

case "$mode" in
 check|--check)
  sh "$src/tools/optimize_127.sh" --check
  sh "$src/panel/check.sh"
  ;;
 uninstall|--uninstall)
  sh "$src/panel/uninstall.sh"
  sh "$src/tools/optimize_127.sh" --rollback
  ;;
 *)
  sh "$src/tools/optimize_127.sh" --check
  sh "$src/tools/optimize_127.sh" --apply
  sh "$src/panel/check.sh"
  sh "$src/panel/install.sh"
  echo '完成：已优化 1.2.7 并接入小米管理页「ShellCrash」菜单。'
  echo '本地卸载：sh /data/ShellCrash/panel/uninstall.sh'
  echo '本地回滚优化：sh /data/ax6s-opt/optimize_127.sh --rollback'
  ;;
esac
