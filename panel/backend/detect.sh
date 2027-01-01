#!/bin/sh
# Read-only detection of an existing ShellCrash installation for the Xiaomi panel.
# Never prints the API secret; never modifies the ShellCrash installation.
set -eu
C=${SC_CRASHDIR:-/data/ShellCrash}
T=${SC_TOOLDIR:-/data/ShellCrash-tool}
TMP=${SC_TMPDIR:-/tmp/ShellCrash}
cfg="$C/configs/ShellCrash.cfg"
[ -f "$cfg" ] || { echo "ShellCrash config not found: $cfg" >&2; exit 1; }
start_cmd=''
if [ -x "$C/start.sh" ]; then start_cmd="$C/start.sh"
elif [ -x "$T/start.sh" ]; then start_cmd="$T/start.sh"
else echo 'ShellCrash start.sh not found' >&2; exit 1; fi
val() { sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$cfg" | head -1 | tr -d '\r\n'; }
envval() { sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$C/configs/command.env" 2>/dev/null | head -1 | tr -d '\r\n' | sed "s/^['\"]//;s/['\"]$//"; }
# Official ShellCrash records its runtime TMPDIR/BINDIR in configs/command.env.
env_tmp=$(envval TMPDIR); [ -z "${SC_TMPDIR:-}" ] && [ -n "$env_tmp" ] && TMP=$env_tmp
env_bindir=$(envval BINDIR); [ -n "$env_bindir" ] && BINDIR=$env_bindir
db_port=$(val db_port); [ -n "$db_port" ] || db_port=9999
crashcore=$(val crashcore); [ -n "$crashcore" ] || crashcore=singbox
core_v=$(val core_v)
firewall_mod=$(val firewall_mod); [ -n "$firewall_mod" ] || firewall_mod=unknown
layout=official
[ -d "$T" ] && [ -f "$C/ax6s/prepare.sh" ] && layout=adapted
sub_cfg="$C/configs/providers.cfg"
core_cfg=''
if echo "$crashcore" | grep -q 'singbox'; then core_cfg="$C/jsons/config.json"
else core_cfg="$C/yamls/config.yaml"; fi
log_file="$TMP/ShellCrash.log"
[ -f "$log_file" ] || log_file="$C/logs/ShellCrash.log"
printf 'CRASHDIR=%s\n' "$C"
printf 'TOOLDIR=%s\n' "$T"
printf 'TMPDIR=%s\n' "$TMP"
printf 'BINDIR=%s\n' "${BINDIR:-$C}"
printf 'FIREWALL_MOD=%s\n' "$firewall_mod"
printf 'START_CMD=%s\n' "$start_cmd"
printf 'DB_PORT=%s\n' "$db_port"
printf 'CORE=%s\n' "$crashcore"
printf 'CORE_V=%s\n' "$core_v"
printf 'LAYOUT=%s\n' "$layout"
printf 'SUB_CONFIG=%s\n' "$sub_cfg"
printf 'CORE_CONFIG=%s\n' "$core_cfg"
printf 'LOG_FILE=%s\n' "$log_file"
printf 'TOOL_PRESENT=%s\n' "$([ -x "$T/start.sh" ] && echo 1 || echo 0)"
printf 'MENU_PRESENT=%s\n' "$([ -f "$C/menu.sh" ] && echo 1 || echo 0)"
printf 'GEN_PROVIDERS=%s\n' "$([ -f "$C/menus/6_core_config.sh" ] && echo 1 || echo 0)"
printf 'SECRET_SET=%s\n' "$([ -n "$(val secret)" ] && echo 1 || echo 0)"
