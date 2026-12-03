# Runs on the Studio (macOS, /bin/bash 3.2) and prints one JSON object
# describing it. Read-only. Sent over SSH by infra-status, with these set
# ahead of it: RC_DOCTOR (path, may start with ~), TM_VOLUME (volume name or
# empty), JOBS (JSON array of {name, label, at, log, run_marker, error_pattern}).

JQ=$(command -v jq || echo /usr/bin/jq)
if [ ! -x "$JQ" ]; then
  printf '{"error":"jq not found on the Studio (macOS 15 or later ships /usr/bin/jq)"}\n'
  exit 0
fi
expand() { case $1 in "~"|"~/"*) printf '%s' "$HOME${1#\~}" ;; *) printf '%s' "$1" ;; esac; }

now=$(date +%s)
boot=$(sysctl -n kern.boottime | sed -E 's/^.*[{] sec = ([0-9]+),.*/\1/')
console=$(stat -f %Su /dev/console 2>/dev/null)

# rc-doctor's own checks, without contacting GitHub. It exits non-zero when a
# check fails, so judge it by its output, not its exit status.
rcd=null
f=$(expand "${RC_DOCTOR:-}")
if [ -n "$f" ] && [ -x "$f" ]; then
  out=$("$f" --json --no-fetch 2>/dev/null)
  if printf '%s' "$out" | "$JQ" -e 'type == "array"' >/dev/null 2>&1; then rcd=$out
  else rcd='"rc-doctor gave no JSON (needs claude-remote-studio with rc-doctor --json)"'; fi
elif [ -n "$f" ]; then
  rcd=$("$JQ" -n --arg f "$f" '"no rc-doctor at \($f)"')
fi

tm=null
if [ -n "${TM_VOLUME:-}" ]; then
  # mount's "<dev> on <path> (<options>)" keeps a path with spaces whole; df's columns don't.
  if mount | grep -qF " on /Volumes/$TM_VOLUME ("
  then tm='{"mounted":true}'; else tm='{"mounted":false}'; fi
fi

# One object per scheduled job: is it loaded, its last exit, and what its
# newest log (or the last run's block of an appended log) says.
jobs_json=$(
  n=$(printf '%s' "${JOBS:-[]}" | "$JQ" 'length')
  i=0
  while [ "$i" -lt "$n" ]; do
    get() { printf '%s' "$JOBS" | "$JQ" -r ".[$i].$1 // empty"; }
    label=$(get label); at=$(get at); log=$(expand "$(get log)")
    marker=$(get run_marker); pattern=$(get error_pattern)
    lc=$(launchctl list "$label" 2>/dev/null); loaded=$?
    status=$(printf '%s\n' "$lc" | sed -n 's/.*"LastExitStatus" = \(-\{0,1\}[0-9]*\);.*/\1/p')
    pid=$(printf '%s\n' "$lc" | sed -n 's/.*"PID" = \([0-9]*\);.*/\1/p')
    # The newest file the log pattern matches (it may be a glob).
    file=""
    if [ -n "$log" ]; then
      # Unquoted so the glob expands; IFS of a newline so spaces in the path don't split it.
      # shellcheck disable=SC2086
      file=$(IFS=$'\n'; ls -t $log 2>/dev/null | head -1)
    fi
    mtime="" first_error="" last_line=""
    if [ -n "$file" ] && [ -f "$file" ]; then
      mtime=$(stat -f %m "$file")
      start=1
      if [ -n "$marker" ]; then
        start=$(grep -nE -- "$marker" "$file" | tail -1 | cut -d: -f1)
        start=${start:-1}
      fi
      block=$(tail -n +"$start" "$file")
      [ -n "$pattern" ] && first_error=$(printf '%s\n' "$block" | grep -m1 -E -- "$pattern")
      last_line=$(printf '%s\n' "$block" | grep -v '^[[:space:]]*$' | tail -1)
    fi
    # The most recent time the job was due, by the Studio's own clock and zone.
    # Yesterday's is found with -v-1d, not by subtracting 86400 s, so the
    # wall-clock time holds across a daylight-saving change.
    due=""
    if [ -n "$at" ]; then
      today=$(date +%Y-%m-%d)
      due=$(date -j -f '%Y-%m-%d %H:%M:%S' "$today $at:00" +%s 2>/dev/null)
      if [ -n "$due" ] && [ "$due" -gt "$now" ]; then
        due=$(date -j -v-1d -f '%Y-%m-%d %H:%M:%S' "$today $at:00" +%s 2>/dev/null)
      fi
    fi
    "$JQ" -nc --arg label "$label" --argjson loaded "$([ $loaded = 0 ] && echo true || echo false)" \
      --arg status "$status" --arg pid "$pid" --arg file "$file" --arg mtime "$mtime" \
      --arg due "$due" --arg first_error "$first_error" --arg last_line "$last_line" \
      '{label: $label, loaded: $loaded,
        last_exit: ($status | if . == "" then null else tonumber end),
        running: ($pid != ""),
        log_file: (if $file == "" then null else $file end),
        log_mtime: ($mtime | if . == "" then null else tonumber end),
        last_due: ($due | if . == "" then null else tonumber end),
        first_error: (if $first_error == "" then null else $first_error[:300] end),
        last_line: (if $last_line == "" then null else $last_line[:300] end)}'
    i=$((i + 1))
  done | "$JQ" -s .
)

"$JQ" -n --argjson now "$now" --argjson boot "${boot:-0}" --arg console "$console" \
  --argjson rcd "$rcd" --argjson tm "$tm" --argjson jobs "${jobs_json:-[]}" \
  '{now: $now, boot: $boot, console_user: $console, rc_doctor: $rcd, tm_volume: $tm, jobs: $jobs}'
exit 0
