# Runs on a Linux host and prints key=value lines about one systemd service
# started by a timer: is it loaded, is its timer active, is it running, and
# its last run's end time, result and output. Read-only; needs no sudo for
# system units, but reading the journal needs membership in systemd-journal
# or adm. Set ahead of it: JOB_UNIT (the service), JOB_TIMER (default: the
# service's name with .timer), JOB_AT (HH:MM or empty), JOB_TZ (the zone JOB_AT
# is in, default the host's), JOB_LOG (a log file instead of the journal, may
# start with ~), JOB_RUN_MARKER and JOB_ERROR_PATTERN (extended regexes, may be empty).
expand() { case $1 in "~"|"~/"*) printf '%s' "$HOME${1#\~}" ;; *) printf '%s' "$1" ;; esac; }
now=$(date +%s)
echo "now=$now"
echo "scheduler=systemd"
svc=$JOB_UNIT
case $svc in *.service) ;; *) svc=$svc.service ;; esac
timer=${JOB_TIMER:-${svc%.service}.timer}
show() { systemctl show "$1" -p "$2" --value 2>/dev/null; }

[ "$(show "$svc" LoadState)" = loaded ] && echo "loaded=true" || echo "loaded=false"
echo "timer_active=$(show "$timer" ActiveState)"
case $(show "$svc" ActiveState) in activating|active|reloading) echo "running=true" ;; esac

# The last run: the service's InvocationID while systemd remembers it (until a
# reboot), else the newest one the journal has for the unit.
id=$(show "$svc" InvocationID)
if [ -z "$id" ]; then
  id=$(journalctl -q -u "$svc" -o export --no-pager 2>/dev/null \
         | grep -a -E '^(_SYSTEMD_)?INVOCATION_ID=' | tail -1 | cut -d= -f2)
fi
if [ -n "$id" ]; then
  # systemd's own messages about the run carry INVOCATION_ID; the program's
  # output carries _SYSTEMD_INVOCATION_ID. A failure adds EXIT_CODE and
  # EXIT_STATUS ("Main process exited") and UNIT_RESULT ("Failed with result").
  fields=$(journalctl -q INVOCATION_ID="$id" + _SYSTEMD_INVOCATION_ID="$id" -o export --no-pager 2>/dev/null \
             | grep -a -E '^(__REALTIME_TIMESTAMP|EXIT_CODE|EXIT_STATUS|UNIT_RESULT)=')
  end=$(printf '%s\n' "$fields" | grep '^__REALTIME_TIMESTAMP=' | tail -1 | cut -d= -f2)
  if [ -n "$end" ]; then
    echo "log_file=journal"
    echo "log_mtime=$((end / 1000000))"
    code=$(printf '%s\n' "$fields" | grep '^EXIT_CODE=' | tail -1 | cut -d= -f2)
    status=$(printf '%s\n' "$fields" | grep '^EXIT_STATUS=' | tail -1 | cut -d= -f2)
    case $code in
      exited) echo "exit_code=$status" ;;
      killed|dumped) echo "exit_signal=$status" ;;
    esac
    echo "result=$(printf '%s\n' "$fields" | grep '^UNIT_RESULT=' | tail -1 | cut -d= -f2)"
  fi
fi

# The run's output: its log file if one is set, else its lines in the journal.
block=""
if [ -n "${JOB_LOG:-}" ]; then
  log=$(expand "$JOB_LOG")
  # shellcheck disable=SC2086
  file=$(IFS=$'\n'; ls -t $log 2>/dev/null | head -1)
  if [ -n "$file" ] && [ -f "$file" ]; then
    start=1
    if [ -n "${JOB_RUN_MARKER:-}" ]; then
      start=$(grep -nE -- "$JOB_RUN_MARKER" "$file" | tail -1 | cut -d: -f1)
      start=${start:-1}
    fi
    block=$(tail -n +"$start" "$file")
  fi
elif [ -n "$id" ]; then
  block=$(journalctl -q _SYSTEMD_INVOCATION_ID="$id" -o cat --no-pager 2>/dev/null)
  if [ -n "${JOB_RUN_MARKER:-}" ]; then
    start=$(printf '%s\n' "$block" | grep -nE -- "$JOB_RUN_MARKER" | tail -1 | cut -d: -f1)
    block=$(printf '%s\n' "$block" | tail -n +"${start:-1}")
  fi
fi
if [ -n "$block" ]; then
  [ -n "${JOB_ERROR_PATTERN:-}" ] && echo "first_error=$(printf '%s\n' "$block" | grep -m1 -E -- "$JOB_ERROR_PATTERN" | cut -c1-300)"
  echo "last_line=$(printf '%s\n' "$block" | grep -v '^[[:space:]]*$' | tail -1 | cut -c1-300)"
fi

# The most recent time the job was due, in JOB_TZ (GNU date). "today HH:MM" in
# that zone holds across a daylight-saving change.
if [ -n "${JOB_AT:-}" ]; then
  [ -n "${JOB_TZ:-}" ] && export TZ="$JOB_TZ"
  due=$(date -d "today $JOB_AT" +%s 2>/dev/null)
  if [ -n "$due" ] && [ "$due" -gt "$now" ]; then due=$(date -d "yesterday $JOB_AT" +%s 2>/dev/null); fi
  echo "last_due=$due"
fi
exit 0
