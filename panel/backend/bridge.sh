#!/bin/sh
# Action executor for the Xiaomi ShellCrash panel.
# Only calls official ShellCrash entrypoints and edits official config files atomically.
set -eu
trap '' HUP
PANEL=${SC_PANEL:-/data/ShellCrash/panel}
C=${SC_CRASHDIR:-/data/ShellCrash}
LOG=$PANEL/actions.log
PENDING=$PANEL/pending.env
RESULT=$PANEL/last-action.json
CFG=$C/configs/ShellCrash.cfg
PROV=$C/configs/providers.cfg
DETECT_OUT=$(sh "$PANEL/backend/detect.sh" 2>/dev/null || true)
detect_val(){ printf '%s\n' "$DETECT_OUT" | sed -n "s/^$1=//p" | head -1; }
pending_val(){ sed -n "s/^[[:space:]]*$1[[:space:]]*=//p" "$PENDING" | head -1 | tr -d '\r\n'; }
START_CMD=$(detect_val START_CMD); [ -n "$START_CMD" ] || START_CMD=$C/start.sh
GEN_PROVIDERS=$(detect_val GEN_PROVIDERS)
CORE=$(detect_val CORE)
TMPDIR=$(detect_val TMPDIR); [ -n "$TMPDIR" ] || TMPDIR=/tmp/ShellCrash

log(){ printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$LOG"; }
fail(){
 log "ERROR [$action]: $*"
 finish 1 "$*"
}
finish(){
 code=$1; msg=${2:-ok}
 trap - EXIT INT TERM
 [ "$code" = 0 ] && log "OK [$action]: $msg"
 printf '{"ok":%s,"action":%s,"message":%s,"time":%s}\n' \
  "$([ "$code" = 0 ] && echo true || echo false)" \
  "\"$action\"" "\"$(printf '%s' "$msg" | sed 's/\\/\\\\/g;s/"/\\"/g')\"" \
  "$(date +%s)" > "$RESULT.new" 2>/dev/null || true
 [ -f "$RESULT.new" ] && mv -f "$RESULT.new" "$RESULT" || true
 rm -f "$PENDING" "$PANEL/busy" 2>/dev/null || true
 exit "$code"
}
trap 'finish 1 "interrupted"' INT TERM
trap 'if [ -n "${BUSY_OWNED:-}" ]; then finish 1 "unexpected_error"; fi' EXIT

action=${1:-}
if [ -z "$action" ]; then
 rm -f "$PENDING" "$PANEL/busy" 2>/dev/null || true
 exit 2
fi
case "$action" in
 service|set_dns|set_sub|update_sub|switch_core|select_proxy|clear_logs) ;;
 *) rm -f "$PENDING" "$PANEL/busy" 2>/dev/null || true; exit 2;;
esac
BUSY_OWNED=1

cfg_set(){
 key=$1; val=$2
 printf '%s' "$val" | grep -q '^[^[:cntrl:]"'"'"']*$' || return 1
 {
  grep -v "^[[:space:]]*${key}[[:space:]]*=" "$CFG" 2>/dev/null || true
  printf '%s=%s\n' "$key" "$val"
 } > "$CFG.new"
 mv -f "$CFG.new" "$CFG"
}

valid_dns(){
 key=$1; val=$2
 case "$key" in
  dns_mod) [ "$val" = mix ] || [ "$val" = route ] || [ "$val" = redir_host ];;
  dns_protect|hosts_opt|ecs_subnet|ipv6_dns) [ "$val" = ON ] || [ "$val" = OFF ];;
  dns_nameserver|dns_fallback|dns_resolver)
   # IPv4/IPv6 lists or DoH URLs; no shell metacharacters, quotes or newlines.
   [ -n "$val" ] && printf '%s' "$val" | grep -Eq '^[0-9a-zA-Z.:, /?=&%_-]+$';;
  dns_redir_port) printf '%s' "$val" | grep -Eq '^[0-9]+$' && [ "$val" -ge 1 ] && [ "$val" -le 65535 ];;
  *) return 1;;
 esac
}

load_pending(){ [ -f "$PENDING" ] || fail '请求已过期，请重试'; }

case "$action" in
 service)
  load_pending
  case "$(pending_val op)" in start|stop|restart) ;; *) fail '不支持的服务操作';; esac
  [ -x "$START_CMD" ] || fail '未找到 ShellCrash 启动脚本'
  "$START_CMD" "$(pending_val op)" >> "$LOG" 2>&1 || fail "服务启动脚本执行失败"
  finish 0 "服务 $(pending_val op) 已执行"
  ;;
 set_dns)
  load_pending
  [ -f "$CFG" ] || fail '未找到 ShellCrash.cfg'
  cp -p "$CFG" "$PANEL/backup-cfg.env"
  changed=0
  while IFS= read -r line || [ -n "$line" ]; do
   [ -n "$line" ] || continue
   case "$line" in *=*) ;; *) continue;; esac
   key=${line%%=*}; val=${line#*=}
   valid_dns "$key" "$val" || { cp -p "$PANEL/backup-cfg.env" "$CFG"; fail "DNS 参数无效：$key"; }
   cfg_set "$key" "$val" || { cp -p "$PANEL/backup-cfg.env" "$CFG"; fail "DNS 参数包含非法字符：$key"; }
   changed=1
  done < "$PENDING"
  [ "$changed" = 1 ] || fail '没有可保存的 DNS 设置'
  if ! "$START_CMD" restart >> "$LOG" 2>&1; then
   cp -p "$PANEL/backup-cfg.env" "$CFG"
   "$START_CMD" restart >> "$LOG" 2>&1 || true
   fail 'DNS 已回滚：服务重启失败'
  fi
  finish 0 'DNS 设置已保存并重启服务'
  ;;
 set_sub|update_sub)
  if [ "$action" = set_sub ]; then
   load_pending
   [ -f "$PANEL/pending-providers" ] || fail '订阅内容缺失'
   cp -p "$PROV" "$PANEL/backup-providers.cfg" 2>/dev/null || :
   cp "$PANEL/pending-providers" "$PROV.new"
   mv -f "$PROV.new" "$PROV"
  fi
  [ -f "$PROV" ] || fail '未找到 providers.cfg'
  if [ "$GEN_PROVIDERS" = 1 ] && [ -f "$C/menus/6_core_config.sh" ]; then
   # Official generators end with an interactive restart prompt; stdin is closed so
   # we rely on their success/failure markers and the generated config file instead
   # of the function exit status (EOF on read -p would otherwise look like failure).
   if echo "$CORE" | grep -q singbox; then target="$C/jsons/config.json"
   else target="$C/yamls/config.yaml"; fi
   gen_out=$(
    CRASHDIR="$C" TMPDIR="$TMPDIR" CRASHCORE="$CORE" sh -c '
     . "$CRASHDIR/libs/get_config.sh"
     . "$CRASHDIR/libs/set_config.sh"
     . "$CRASHDIR/libs/check_cmd.sh"
     . "$CRASHDIR/libs/web_get.sh"
     . "$CRASHDIR/libs/web_get_bin.sh"
     . "$CRASHDIR/libs/urlencode.sh"
     . "$CRASHDIR/libs/logger.sh"
     . "$CRASHDIR/libs/set_cron.sh"
     . "$CRASHDIR/starts/check_core.sh"
     . "$CRASHDIR/menus/1_start.sh"
     . "$CRASHDIR/menus/6_core_config.sh"
     [ -n "${crashcore:-}" ] || crashcore=$CRASHCORE
     if echo "$crashcore" | grep -q singbox; then coretype=singbox; gen_singbox_providers
     else coretype=clash; gen_clash_providers; fi
    ' </dev/null 2>&1
   ) || true
   printf '%s\n' "$gen_out" >> "$LOG" 2>/dev/null || true
   gen_ok=0
   if printf '%s' "$gen_out" | grep -q '生成配置文件出错'; then
    gen_ok=0
   elif [ -s "$target" ] && printf '%s' "$gen_out" | grep -q '配置文件生成成功'; then
    gen_ok=1
   fi
   if [ "$gen_ok" = 0 ]; then
    [ -f "$PANEL/backup-providers.cfg" ] && cp -p "$PANEL/backup-providers.cfg" "$PROV"
    fail '订阅下载或配置生成失败，已恢复原订阅'
   fi
  fi
  if ! "$START_CMD" restart >> "$LOG" 2>&1; then
   [ -f "$PANEL/backup-providers.cfg" ] && cp -p "$PANEL/backup-providers.cfg" "$PROV"
   "$START_CMD" restart >> "$LOG" 2>&1 || true
   fail '订阅更新失败，已恢复原配置'
  fi
  finish 0 '订阅已更新并重启服务'
  ;;
 switch_core)
  load_pending
  case "$(pending_val core)" in singbox|meta|clash|clashpre|singboxr) ;; *) fail '不支持的内核类型';; esac
  [ "$(pending_val core)" = "${CORE:-}" ] && finish 0 "当前已是 $(pending_val core) 内核"
  cp -p "$CFG" "$PANEL/backup-cfg.env"
  cfg_set crashcore "$(pending_val core)" || { cp -p "$PANEL/backup-cfg.env" "$CFG"; fail '内核配置写入失败'; }
  if ! "$START_CMD" restart >> "$LOG" 2>&1; then
   cp -p "$PANEL/backup-cfg.env" "$CFG"
   "$START_CMD" restart >> "$LOG" 2>&1 || true
   fail "切换到 $(pending_val core) 失败，已恢复原内核"
  fi
  finish 0 "已切换到 $(pending_val core) 内核"
  ;;
 select_proxy)
  load_pending
  # Executed synchronously by api.lua through core API; bridge kept for audit logs only.
  finish 0 '节点切换请求已记录'
  ;;
 clear_logs)
  : > "$LOG"
  if [ -f "$PANEL/backend/service.log" ]; then : > "$PANEL/backend/service.log"; fi
  finish 0 '面板日志已清空'
  ;;
esac
