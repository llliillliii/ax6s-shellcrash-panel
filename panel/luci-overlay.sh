#!/bin/sh
# Bind-mount overlay for read-only /usr/lib/lua/luci (MiWiFi 1.2.7 snapshot rootfs).
# Copies the stock LuCI controller/view trees into /data and bind-mounts them back,
# so the web panel files can be written without touching the squashfs.
# Usage: sh luci-overlay.sh [setup|ensure|remove|status]
set -eu
L=${SC_LUCI_ROOT:-/usr/lib/lua/luci}
C=${SC_CRASHDIR:-/data/ShellCrash}
OV=$C/panel/luci
PROC_MOUNTS=${SC_PROC_MOUNTS:-/proc/mounts}
mounted(){ grep -q " $1 " "$PROC_MOUNTS" 2>/dev/null; }
umount_if(){ mounted "$1" || return 0; umount "$1" 2>/dev/null || umount -l "$1" 2>/dev/null || true; }

setup(){
 umount_if "$L/controller"
 umount_if "$L/view"
 rm -rf "$OV"
 mkdir -p "$OV"
 cp -a "$L/controller" "$OV/controller"
 cp -a "$L/view" "$OV/view"
 mount -o bind "$OV/controller" "$L/controller" || { echo '无法挂载 LuCI 控制器覆盖层' >&2; exit 1; }
 if ! mount -o bind "$OV/view" "$L/view"; then
  umount_if "$L/controller"
  echo '无法挂载 LuCI 视图覆盖层' >&2
  exit 1
 fi
 echo "LuCI 覆盖挂载已启用: $OV"
}

ensure(){
 [ -d "$OV/controller" ] && [ -d "$OV/view" ] || exit 0
 mounted "$L/controller" || mount -o bind "$OV/controller" "$L/controller" 2>/dev/null || true
 mounted "$L/view" || mount -o bind "$OV/view" "$L/view" 2>/dev/null || true
}

remove(){
 umount_if "$L/controller"
 umount_if "$L/view"
 rm -rf "$OV"
}

status(){
 if mounted "$L/controller" && mounted "$L/view"; then
  echo '覆盖挂载: OK'
 elif mounted "$L/controller" || mounted "$L/view"; then
  echo '覆盖挂载: 部分挂载（建议重新执行 setup）'
 elif [ -d "$OV/controller" ] && [ -d "$OV/view" ]; then
  echo '覆盖挂载: 已准备但未挂载（重启后需 ensure）'
 else
  echo '覆盖挂载: 未启用'
 fi
}

case "${1:-status}" in
 setup) setup ;;
 ensure) ensure ;;
 remove) remove ;;
 status) status ;;
 *) echo '用法: sh luci-overlay.sh [setup|ensure|remove|status]' >&2; exit 2;;
esac
