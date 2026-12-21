# Host access, shared by infra-status and the checks. Source it; it needs
# INFRA_STATUS_HOSTS (the config's hosts object, as JSON) and INFRA_STATUS_LIB.
# bash 3.2 compatible (macOS's /bin/bash).
#
# A host is {ssh, wsl, unlock_ssh} or {local: true}:
#   ssh         an SSH destination (a ~/.ssh/config Host works)
#   wsl         run inside this WSL distribution (the SSH shell is Windows cmd.exe)
#   unlock_ssh  a second way in that answers while the host's own network is down or
#               at a FileVault prompt (see host_state)
#   local       this Mac itself; no SSH

# One SSH connection per host, shared: the first call to a host opens it and
# later calls run as sessions inside it. It stays open 60 s after the last
# session, so the next refresh reuses it, and the keepalives end it within
# ~10 s if the network changes under it (sleep, a move between networks).
# sshd allows 10 sessions per connection by default; past that, a call falls
# back to its own connection.
#
# ssh fails outright (rc 255, after logging in) when it can't create the
# socket, so sharing is used only while the socket folder is safe and usable:
# ours, mode 700, and short enough (ssh adds the 40-character %C and a
# 17-character temporary suffix, and a socket path must be under 104).
# Checked on every call, so a folder removed mid-way (-w) is made again.
SSH_MUX_DIR=${SSH_MUX_DIR:-/tmp/infra-status-$(id -u)}
SSH_BASE_OPTS=(-o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2)
ssh_opts_set() {  # sets SSH_OPTS: the base options, plus sharing when the folder passes
  SSH_OPTS=("${SSH_BASE_OPTS[@]}")
  [ ${#SSH_MUX_DIR} -le 45 ] || return 0
  [ -e "$SSH_MUX_DIR" ] || (umask 077; mkdir -p "$SSH_MUX_DIR") 2>/dev/null
  if [ -d "$SSH_MUX_DIR" ] && [ ! -L "$SSH_MUX_DIR" ] && [ -O "$SSH_MUX_DIR" ] && [ -w "$SSH_MUX_DIR" ] \
     && [ "$(stat -f %Lp "$SSH_MUX_DIR" 2>/dev/null)" = 700 ]; then
    SSH_OPTS+=(-o ControlMaster=auto -o "ControlPath=$SSH_MUX_DIR/%C" -o ControlPersist=60)
  fi
}
ssh_opts_set

host_field() { jq -r --arg h "$1" --arg f "$2" '.[$h][$f] // empty' <<< "$INFRA_STATUS_HOSTS"; }

# on_host <host> <script file> [NAME=value ...]: run a bash script on a host
# with those variables set, and print what it prints. The script travels as
# base64, so no shell on the way can mangle it, and its stderr is passed
# through. Returns ssh's 255 when it couldn't connect, else the script's status.
on_host() {
  local host=$1 file=$2 ssh wsl pre="" kv b64 rc
  shift 2
  jq -e --arg h "$host" 'has($h)' <<< "$INFRA_STATUS_HOSTS" >/dev/null || { echo "no host \"$host\" in the config" >&2; return 64; }
  ssh_opts_set
  for kv in "$@"; do pre="${pre}export ${kv%%=*}=$(printf '%q' "${kv#*=}")"$'\n'; done
  ssh=$(host_field "$host" ssh); wsl=$(host_field "$host" wsl)
  if [ -z "$ssh" ]; then
    { printf '%s' "$pre"; cat "$file"; } | bash
    return
  fi
  b64=$({ printf '%s' "$pre"; cat "$file"; } | base64 | tr -d '\n')
  if [ -n "$wsl" ]; then
    # wsl.exe output is UTF-16-ish over SSH; strip NULs and CRs.
    ssh "${SSH_OPTS[@]}" "$ssh" "wsl -d $wsl -- bash -c \"echo $b64 | base64 -d | bash\"" | tr -d '\000\r'
    rc=${PIPESTATUS[0]}
    return "$rc"
  fi
  ssh "${SSH_OPTS[@]}" "$ssh" "echo $b64 | base64 -d | bash"
}

# host_event <host> <state> <detail>: append one line to the host-event log, so a
# red row that has cleared by the time anyone looks still leaves a trace: when, which
# host, what failed, and this Mac's Tailscale state then. Logged are every state but
# ok, and a first attempt that failed and then worked ("recovered on retry": a path
# that needed more than one try, the usual sign of a flaky network). The log is
# INFRA_STATUS_LOG, by default host-events.log in the cache folder; past ~100 KB
# it keeps its last 500 lines. A host that stays in the same state logs once, not
# on every refresh.
host_event() {
  local log=${INFRA_STATUS_LOG:-${INFRA_STATUS_CACHE:-$HOME/Library/Caches/infra-status}/host-events.log} ts backend line last tmp
  ts=${INFRA_STATUS_TAILSCALE:-/Applications/Tailscale.app/Contents/MacOS/Tailscale}
  backend=n/a
  [ -x "$ts" ] && backend=$("$ts" status --json 2>/dev/null | jq -r '.BackendState // "unknown"' 2>/dev/null)
  mkdir -p "$(dirname "$log")" 2>/dev/null || return 0
  line="host=$1 state=$2 tailscale=${backend:-unknown}${3:+ detail=\"${3//\"/\'}\"}"
  # A host that stays in the same state doesn't repeat: only its first line is kept,
  # so a long outage can't push the earlier lines out.
  # A recovery is always logged, so the next outage isn't mistaken for a repeat.
  last=$(grep -F " host=$1 state=" "$log" 2>/dev/null | tail -n 1)
  [ "$2" != ok ] && [ "${last#* * * }" = "$line" ] && return 0
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S %z')" "$line" >> "$log" 2>/dev/null || return 0
  if [ "$(stat -f %z "$log" 2>/dev/null || echo 0)" -gt 102400 ]; then
    tmp=$(mktemp "$log.XXXXXX" 2>/dev/null) || return 0
    tail -n 500 "$log" > "$tmp" 2>/dev/null && mv "$tmp" "$log" 2>/dev/null
    rm -f "$tmp"
  fi
  return 0
}

# tailscale_running: false only when this Mac's Tailscale reports it isn't running
# (an absent CLI counts as running, as in host_state's own check).
tailscale_running() {
  local ts=${INFRA_STATUS_TAILSCALE:-/Applications/Tailscale.app/Contents/MacOS/Tailscale}
  [ ! -x "$ts" ] || [ "$("$ts" status --json 2>/dev/null | jq -r '.BackendState // empty' 2>/dev/null)" = Running ]
}

# host_state <host>: print {name, ssh, reach: {state, detail}, facts} as JSON.
# reach.state is ok, probe_failed, tailscale_off, no_tailscale, locked or unreachable.
# When SSH can't connect, work out why: this Mac's Tailscale is off, the host's
# own Tailscale is down (the unlock path still answers), or it's locked at
# FileVault (the unlock path refuses keys).
#
# A connection that fails to connect (not a refused key, and not while this Mac's
# Tailscale is off) is tried once more, after INFRA_STATUS_RETRY_PAUSE seconds (2 by
# default), before the host counts as down; the unlock probe is not retried.
# Why: the first connection to an idle peer on a new network (a cafe's Wi-Fi) can
# need longer than the connect timeout while Tailscale finds a path, and the
# second one finds it ready.
host_state() {
  local host=$1 out rc errf reach=ok detail="" facts=null unlock ts uerr urc first="" note=""
  local pause=${INFRA_STATUS_RETRY_PAUSE:-2}
  errf=$(mktemp)
  out=$(on_host "$host" "$INFRA_STATUS_LIB/facts-probe.sh" 2> "$errf"); rc=$?
  if [ $rc = 255 ] && ! grep -q 'Permission denied (' "$errf" && tailscale_running; then
    first=$(grep -v '^$' "$errf" | head -1)
    sleep "$pause"
    out=$(on_host "$host" "$INFRA_STATUS_LIB/facts-probe.sh" 2> "$errf"); rc=$?
    [ $rc = 255 ] || note="recovered on retry (first attempt: $first)"
  fi
  if [ $rc = 0 ] && grep -q '^now=[0-9]' <<< "$out"; then
    facts=$(jq -Rs -L "$INFRA_STATUS_LIB" 'include "common"; kv | {now: (.now | num), boot: (.boot | num), os, console_user}' <<< "$out")
  elif [ $rc != 255 ]; then
    reach=probe_failed detail="exit $rc: $(grep -v '^$' "$errf" | head -1)"
  else
    unlock=$(host_field "$host" unlock_ssh)
    ts=${INFRA_STATUS_TAILSCALE:-/Applications/Tailscale.app/Contents/MacOS/Tailscale}
    if [ -x "$ts" ] && [ "$("$ts" status --json 2>/dev/null | jq -r '.BackendState // empty' 2>/dev/null)" != Running ]; then
      reach=tailscale_off
    elif [ -n "$unlock" ]; then
      # Not retried: the primary route's retry has already woken the path, and a retry
      # here would push a down host past the menu bar's 30 s refresh (~26 s without it).
      uerr=$(ssh "${SSH_OPTS[@]}" "$unlock" true 2>&1); urc=$?
      if [ $urc = 0 ]; then reach=no_tailscale
      # Only the login refusal ("Permission denied (publickey,...)"), not, say, a socket error.
      elif grep -q 'Permission denied (' <<< "$uerr"; then reach=locked
      else reach=unreachable detail=$(grep -v '^$' <<< "$uerr" | head -1); fi
    else
      reach=unreachable detail=$(grep -v '^$' "$errf" | head -1)
    fi
  fi
  rm -f "$errf"
  if [ "$reach" != ok ]; then host_event "$host" "$reach" "${detail:-$first}"
  elif [ -n "$note" ]; then host_event "$host" ok "$note"
  elif grep -F " host=$host state=" "${INFRA_STATUS_LOG:-${INFRA_STATUS_CACHE:-$HOME/Library/Caches/infra-status}/host-events.log}" 2>/dev/null | tail -n 1 | grep -vq " state=ok "; then
    host_event "$host" ok "recovered"
  fi
  jq -nc --arg name "$host" --arg ssh "$(host_field "$host" ssh)" --arg unlock "$(host_field "$host" unlock_ssh)" \
    --arg reach "$reach" --arg detail "$detail" --argjson facts "$facts" \
    '{name: $name, ssh: (if $ssh == "" then null else $ssh end), unlock_ssh: (if $unlock == "" then null else $unlock end),
      reach: {state: $reach, detail: (if $detail == "" then null else $detail end)}, facts: $facts}'
}
