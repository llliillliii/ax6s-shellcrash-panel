#!/bin/sh
# MiWiFi 1.2.7 (RB03) optimization & low-memory protection package.
# Idempotent, backupable and reversible; never touches kernel, uboot, partitions or ShellCrash.
# On snapshot systems /etc may be non-persistent, so sysctl and service changes are also
# stored under /data and re-applied from /data/auto_start.sh at boot.
# Usage: sh optimize_127.sh [--check|--apply|--rollback|--with-panel]
set -eu
ACTION=${1:---check}
R=${OPT_ROOT:-}
MARK=$R/data/ax6s-opt
BACKUP=$MARK/backup
DATE=$(date '+%Y%m%d-%H%M%S')
CRON_FILES="$R/etc/crontabs/root $R/data/etc/crontabs/root"
CRON_KEYS='otapredownload logrotate sec_cfg_bak sp_check.sh startscene_crontab.lua mobile_accel.sh'
SYSCTL_FILE=$R/etc/sysctl.conf
OPT_SYSCTL=$MARK/sysctl.conf
BOOT_SCRIPT=$MARK/boot.sh
AUTO_START=$R/data/auto_start.sh
# panic_on_oom=2 reboots the whole router on OOM; 0 lets the OOM killer drop only the
# largest process (normally CrashCore) so SSH and routing stay alive.
# conntrack/TW buckets are trimmed for 128 MB RAM without affecting typical home use.
SYSCTL_RULES='vm.panic_on_oom=0 net.netfilter.nf_conntrack_max=8192 net.ipv4.tcp_max_tw_buckets=8192'
# Xiaomi services must stay enabled: topomon drives the router page device/connection
# counts, trafficd feeds traffic statistics, xq_info_sync_mqtt syncs cloud state.
# Older releases disabled them; keep the names to detect and restore that state.
MEM_SERVICES=''
RESTORE_SERVICES='topomon xq_info_sync_mqtt trafficd'
XQ_VERSION=$R/usr/share/xiaoqiang/xiaoqiang_version

say(){ printf '%s\n' "$*"; }
need_root(){ [ "$(id -u)" = 0 ] || { echo '请以 root 执行' >&2; exit 1; }; }
sysctl_key(){ printf '%s' "$1" | cut -d= -f1; }
sysctl_val(){ printf '%s' "$1" | cut -d= -f2; }
sysctl_current(){
 [ -z "$R" ] || { echo ''; return 0; }
 cat "/proc/sys/$(sysctl_key "$1" | tr . /)" 2>/dev/null || echo ''
}
file_val(){ grep "^[[:space:]]*$1[[:space:]]*=" "$2" 2>/dev/null | head -1 | cut -d= -f2 | tr -d ' '; }

cron_paths(){
 for f in $CRON_FILES; do
  [ -f "$f" ] || continue
  printf '%s\n' "$f"
 done
}

file_rule_set(){
 f=$1; rule=$2
 key=$(sysctl_key "$rule"); val=$(sysctl_val "$rule")
 if grep -q "^[[:space:]]*${key}[[:space:]]*=" "$f" 2>/dev/null; then
  sed -i "s/^[[:space:]]*${key}[[:space:]]*=.*/${key}=${val}/" "$f"
 else
  printf '%s=%s\n' "$key" "$val" >> "$f"
 fi
}

write_boot(){
 mkdir -p "$MARK"
 {
  printf '#!/bin/sh\n'
  printf '# Re-apply MiWiFi 1.2.7 optimizations after boot (called from /data/auto_start.sh).\n'
  printf '[ -f "%s" ] && sysctl -p "%s" >/dev/null 2>&1 || true\n' "$OPT_SYSCTL" "$OPT_SYSCTL"
  if [ -n "$MEM_SERVICES" ]; then
   printf 'for s in %s; do\n' "$MEM_SERVICES"
   printf ' [ -x "%s/etc/init.d/$s" ] && { "%s/etc/init.d/$s" stop >/dev/null 2>&1; "%s/etc/init.d/$s" disable >/dev/null 2>&1; }\n' "$R" "$R" "$R"
   printf 'done\n'
  fi
  printf 'exit 0\n'
 } > "$BOOT_SCRIPT"
 chmod 755 "$BOOT_SCRIPT"
 hook="[ -x $BOOT_SCRIPT ] && sh $BOOT_SCRIPT #SC_AX6S_OPT"
 if [ -f "$AUTO_START" ]; then
  grep -qF '#SC_AX6S_OPT' "$AUTO_START" || printf '%s\n' "$hook" >> "$AUTO_START"
 else
  printf '#用于自定义需要开机启动的功能或者命令，会在开机后自动运行\n%s\n' "$hook" > "$AUTO_START"
 fi
}

remove_boot(){
 if [ -f "$AUTO_START" ]; then
  sed -i '/#SC_AX6S_OPT/d' "$AUTO_START" 2>/dev/null || true
 fi
 rm -f "$OPT_SYSCTL" "$BOOT_SCRIPT"
}

show_mem(){
 if [ -z "$R" ] && [ -f /proc/meminfo ]; then
  say '=== 内存状态（只读）==='
  awk '/^(MemTotal|MemAvailable|MemFree|Buffers|Cached):/{print "  "$0}' /proc/meminfo
  for rule in $SYSCTL_RULES; do
   k=$(sysctl_key "$rule")
   cur=$(cat "/proc/sys/$(printf '%s' "$k" | tr . /)" 2>/dev/null || echo N/A)
   say "  $k = $cur（目标 $(sysctl_val "$rule")）"
  done
  say '  占用内存最高的进程（KB 名称 PID）:'
  for s in /proc/[0-9]*/status; do
   awk -v p="${s#/proc/}" '/^Name:/{n=$2}/^VmRSS:/{printf "  %s %s %s\n",$2,n,p}' "$s"
  done 2>/dev/null | sort -nr | head -8
 fi
}

check(){
 say '=== 1.2.7 优化状态（只读）==='
 for f in $(cron_paths); do
  say "crontab: $f"
  for k in $CRON_KEYS; do
   if grep -q "^[[:space:]]*[^#].*$k" "$f" 2>/dev/null; then
    say "  [建议关闭] $k"
   else
    say "  [已关闭]   $k"
   fi
  done
 done
 [ -f "$R/data/etc/crontabs/root" ] && say 'Snapshot 持久化 crontab: OK' || say 'Snapshot 持久化 crontab: 未发现（非 Snapshot 环境？）'
 if [ -x "$R/etc/init.d/stat_points" ] && "$R/etc/init.d/stat_points" enabled 2>/dev/null; then
  say '  [建议停用] stat_points 服务'
 else
  say '  [已停用]   stat_points 服务'
 fi
 say '=== 内存优化状态（只读）==='
 for rule in $SYSCTL_RULES; do
  k=$(sysctl_key "$rule"); val=$(sysctl_val "$rule")
  cur=$(sysctl_current "$rule")
  [ -n "$cur" ] || cur=$(file_val "$k" "$OPT_SYSCTL")
  [ -n "$cur" ] || cur=$(file_val "$k" "$SYSCTL_FILE")
  if [ "$cur" = "$val" ]; then say "  [已优化]   $k=$val"
  else say "  [建议优化] $k=${cur:-unknown} → $val"; fi
 done
 for s in $RESTORE_SERVICES; do
  if [ -x "$R/etc/init.d/$s" ] && ! "$R/etc/init.d/$s" enabled 2>/dev/null; then
   say "  [需恢复] $s 服务（管理页设备数量/连接统计依赖，重新执行 --apply 会自动恢复）"
  fi
 done
 if [ -f "$OPT_SYSCTL" ] && grep -qF '#SC_AX6S_OPT' "$AUTO_START" 2>/dev/null; then
  say '  开机持久化: OK（/data/ax6s-opt/boot.sh 由 /data/auto_start.sh 调用）'
 else
  say '  开机持久化: 未启用'
 fi
 show_mem
 ch=$(uci -c "$R/usr/share/xiaoqiang" get xiaoqiang_version.version.CHANNEL 2>/dev/null || true)
 say "固件通道: ${ch:-unknown}（开发版请为 debug）"
 if command -v nft >/dev/null 2>&1; then say '防火墙后端: nftables 可用'
 else say '防火墙后端: 仅 iptables（1.2.7 正常）'; fi
 [ -f "$R/etc/init.d/qca-nss-ecm" ] && say '提示: Tproxy 模式需处理 qca-nss-ecm 的 bridge-nf-call-iptables'
 say '提示: TUN 模式需官方 ShellCrash tunfix 提供 tun.ko'
 if [ -x "$(dirname "$0")/../panel/check.sh" ]; then
  say '=== 面板接入诊断 ==='
  sh "$(dirname "$0")/../panel/check.sh" || true
 fi
}

apply(){
 need_root
 grep -q "HARDWARE 'RB03'" "$XQ_VERSION" 2>/dev/null || {
  echo '未检测到 RB03 硬件，拒绝执行' >&2; exit 1; }
 need=0
 for f in $(cron_paths); do
  for k in $CRON_KEYS; do
   if grep -q "^[[:space:]]*[^#].*$k" "$f"; then need=1; fi
  done
 done
 sp_need=0
 if [ -x "$R/etc/init.d/stat_points" ] && "$R/etc/init.d/stat_points" enabled 2>/dev/null; then
  sp_need=1
 fi
 for rule in $SYSCTL_RULES; do
  k=$(sysctl_key "$rule"); val=$(sysctl_val "$rule")
  cur=$(sysctl_current "$rule")
  [ -n "$cur" ] || cur=$(file_val "$k" "$OPT_SYSCTL")
  [ -n "$cur" ] || cur=$(file_val "$k" "$SYSCTL_FILE")
  [ "$cur" = "$val" ] || need=1
 done
 if [ -f "$BOOT_SCRIPT" ] && grep -q 'topomon' "$BOOT_SCRIPT"; then need=1; fi
 for s in $RESTORE_SERVICES; do
  if [ -x "$R/etc/init.d/$s" ] && ! "$R/etc/init.d/$s" enabled 2>/dev/null; then need=1; fi
 done
 if [ ! -f "$OPT_SYSCTL" ] || ! grep -qF '#SC_AX6S_OPT' "$AUTO_START" 2>/dev/null; then need=1; fi
 if [ "$need" = 0 ] && [ "$sp_need" = 0 ]; then
  say '已是优化状态，无需重复执行（保留原备份以便回滚）'
  return 0
 fi
 # Already applied earlier: migrate in place without overwriting the original backup.
 prev=$(cat "$MARK/last-apply" 2>/dev/null || true)
 if [ -n "$prev" ] && [ -d "$BACKUP/$prev" ]; then
  for s in $RESTORE_SERVICES; do
   if [ -x "$R/etc/init.d/$s" ] && ! "$R/etc/init.d/$s" enabled 2>/dev/null; then
    "$R/etc/init.d/$s" enable >/dev/null 2>&1 || true
    "$R/etc/init.d/$s" start >/dev/null 2>&1 || true
   fi
  done
  [ -f "$OPT_SYSCTL" ] || { if [ -r "$SYSCTL_FILE" ]; then cp -p "$SYSCTL_FILE" "$OPT_SYSCTL" 2>/dev/null || : > "$OPT_SYSCTL"; else : > "$OPT_SYSCTL"; fi; }
  for rule in $SYSCTL_RULES; do
   file_rule_set "$OPT_SYSCTL" "$rule"
   if [ -w "$SYSCTL_FILE" ]; then file_rule_set "$SYSCTL_FILE" "$rule" 2>/dev/null || true; fi
  done
  if [ -z "$R" ] && command -v sysctl >/dev/null 2>&1; then sysctl -p "$OPT_SYSCTL" >/dev/null 2>&1 || true; fi
  write_boot
  say '已更新现有优化（保留原备份与回滚点，恢复管理页依赖的服务）'
  return 0
 fi
 mkdir -p "$BACKUP/$DATE"
 say "备份目录: $BACKUP/$DATE"
 for f in $(cron_paths); do
  rel=${f#$R}
  cp -p "$f" "$BACKUP/$DATE/$(printf '%s' "$rel" | tr '/' '_')"
  for k in $CRON_KEYS; do
   sed -i "/^[[:space:]]*[^#].*$k/ s/^/#ax6s-opt /" "$f"
  done
  say "已优化 crontab: $f"
 done
 if [ -x "$R/etc/init.d/cron" ]; then "$R/etc/init.d/cron" restart >/dev/null 2>&1 || true; fi
 if [ -x "$R/etc/init.d/stat_points" ]; then
  cp -p "$R/etc/init.d/stat_points" "$BACKUP/$DATE/init.d_stat_points" 2>/dev/null || true
  "$R/etc/init.d/stat_points" stop >/dev/null 2>&1 || true
  "$R/etc/init.d/stat_points" disable >/dev/null 2>&1 || true
  say '已停用 stat_points 服务'
 fi
 # Persistent copy under /data (independent of whether /etc survives reboot).
 if [ -f "$SYSCTL_FILE" ]; then
  rel=${SYSCTL_FILE#$R}
  cp -p "$SYSCTL_FILE" "$BACKUP/$DATE/$(printf '%s' "$rel" | tr '/' '_')"
 fi
 if [ -r "$SYSCTL_FILE" ]; then
  cp -p "$SYSCTL_FILE" "$OPT_SYSCTL" 2>/dev/null || : > "$OPT_SYSCTL"
 else
  : > "$OPT_SYSCTL"
 fi
 for rule in $SYSCTL_RULES; do
  file_rule_set "$OPT_SYSCTL" "$rule"
  if [ -w "$SYSCTL_FILE" ]; then file_rule_set "$SYSCTL_FILE" "$rule" 2>/dev/null || true; fi
 done
 if [ -z "$R" ] && command -v sysctl >/dev/null 2>&1; then
  sysctl -p "$OPT_SYSCTL" >/dev/null 2>&1 || true
 fi
 say '已应用低内存 sysctl 保护（OOM 不再整机重启，conntrack/TW 已收缩）'
 : > "$BACKUP/$DATE/mem-services"
 for s in $MEM_SERVICES; do
  if [ -x "$R/etc/init.d/$s" ] && "$R/etc/init.d/$s" enabled 2>/dev/null; then
   printf '%s\n' "$s" >> "$BACKUP/$DATE/mem-services"
   "$R/etc/init.d/$s" stop >/dev/null 2>&1 || true
   "$R/etc/init.d/$s" disable >/dev/null 2>&1 || true
   say "已停用非核心常驻服务: $s"
  fi
 done
 write_boot
 say '已写入开机持久化脚本（/data/auto_start.sh → boot.sh）'
 printf '%s\n' "$DATE" > "$MARK/last-apply"
 say '优化完成；回滚命令：sh optimize_127.sh --rollback'
}

rollback(){
 need_root
 last=$(cat "$MARK/last-apply" 2>/dev/null || true)
 [ -n "$last" ] && [ -d "$BACKUP/$last" ] || {
  echo '未找到可回滚的备份' >&2; exit 1; }
 for b in "$BACKUP/$last"/*; do
  [ -f "$b" ] || continue
  name=$(basename "$b")
  case "$name" in
   _etc_crontabs_root|_data_etc_crontabs_root|_etc_sysctl.conf)
    rel=$(printf '%s' "$name" | tr '_' '/'); dest="$R$rel" ;;
   init.d_stat_points) dest="$R/etc/init.d/stat_points" ;;
   *) continue ;;
  esac
  if [ -w "$dest" ] || [ ! -e "$dest" ]; then
   cp -p "$b" "$dest" && say "已恢复: $dest" || say "恢复失败: $dest"
  else
   say "跳过只读文件: $dest"
  fi
 done
 remove_boot
 if [ -z "$R" ] && command -v sysctl >/dev/null 2>&1 && [ -f "$SYSCTL_FILE" ]; then
  sysctl -p "$SYSCTL_FILE" >/dev/null 2>&1 || true
 fi
 if [ -x "$R/etc/init.d/stat_points" ] && [ -f "$BACKUP/$last/init.d_stat_points" ]; then
  "$R/etc/init.d/stat_points" enable >/dev/null 2>&1 || true
  "$R/etc/init.d/stat_points" start >/dev/null 2>&1 || true
 fi
 if [ -f "$BACKUP/$last/mem-services" ]; then
  while IFS= read -r s; do
   [ -n "$s" ] || continue
   if [ -x "$R/etc/init.d/$s" ]; then
    "$R/etc/init.d/$s" enable >/dev/null 2>&1 || true
    "$R/etc/init.d/$s" start >/dev/null 2>&1 || true
    say "已恢复服务: $s"
   fi
  done < "$BACKUP/$last/mem-services"
 fi
 if [ -x "$R/etc/init.d/cron" ]; then "$R/etc/init.d/cron" restart >/dev/null 2>&1 || true; fi
 rm -f "$MARK/last-apply"
 say "已回滚到 $last"
}

case "$ACTION" in
 --check) check ;;
 --apply) apply ;;
 --rollback) rollback ;;
 --with-panel)
  apply
  script=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)/panel/install.sh
  [ -f "$script" ] || { echo '未找到 panel/install.sh' >&2; exit 1; }
  sh "$script"
  ;;
 *) echo '用法: sh optimize_127.sh [--check|--apply|--rollback|--with-panel]' >&2; exit 2;;
esac
