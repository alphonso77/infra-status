# Runs on a Linux host and prints key=value lines about one systemd service
# started by a timer: is it loaded, is its timer active, is it running, and
# its last run's end time, result and output. Read-only; needs no sudo for
# system units, but reading the journal needs membership in systemd-journal
# or adm. Set ahead of it: JOB_UNIT (the service), JOB_TIMER (default: the
# service's name with .timer), JOB_AT (HH:MM or empty), JOB_TZ (the zone JOB_AT
# is in, default the host's), JOB_LOG (a log file instead of the journal, may
# start with ~), JOB_RUN_MARKER, JOB_ERROR_PATTERN and JOB_SUMMARY_PATTERN (extended
# regexes, may be empty).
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
echo "timer_load=$(show "$timer" LoadState)"
case $(show "$svc" ActiveState) in activating|active|reloading) echo "running=true" ;; esac

# The last run: the service's InvocationID while systemd remembers it (until a
# reboot), else the newest one in systemd's own messages about the unit (read
# newest first and stopped at the first match, so a long history costs nothing).
id=$(show "$svc" InvocationID)
if [ -z "$id" ]; then
  id=$(journalctl -q -r _PID=1 UNIT="$svc" -o export --output-fields=INVOCATION_ID --no-pager 2>/dev/null \
         | grep -a -m1 '^INVOCATION_ID=' | cut -d= -f2)
fi
if [ -n "$id" ]; then
  # systemd's own messages about the run carry INVOCATION_ID; the program's
  # output carries _SYSTEMD_INVOCATION_ID. A failure adds EXIT_CODE and
  # EXIT_STATUS ("Main process exited") and UNIT_RESULT ("Failed with result").
  # Only these fields are exported (__REALTIME_TIMESTAMP always is), so a big
  # run's output isn't copied, and no MESSAGE line can pose as one of them.
  fields=$(journalctl -q INVOCATION_ID="$id" + _SYSTEMD_INVOCATION_ID="$id" -o export \
             --output-fields=EXIT_CODE,EXIT_STATUS,UNIT_RESULT --no-pager 2>/dev/null \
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
  elif [ -n "$(show "$svc" ExecMainStartTimestampMonotonic | grep -v '^0$')" ]; then
    # The journal had nothing (not readable?), but systemd remembers this boot's
    # last run: its end, result and exit (ExecMainCode 1 exited, 2 killed, 3 dumped).
    echo "journal_unreadable=true"
    end=$(systemctl show "$svc" -p ExecMainExitTimestamp --value --timestamp=unix 2>/dev/null | tr -d '@')
    [ -n "$end" ] || end=$(systemctl show "$svc" -p ExecMainStartTimestamp --value --timestamp=unix 2>/dev/null | tr -d '@')
    echo "log_file=systemd"
    echo "log_mtime=$end"
    status=$(show "$svc" ExecMainStatus)
    case $(show "$svc" ExecMainCode) in
      1) [ "$status" != 0 ] && echo "exit_code=$status" ;;
      2|3) echo "exit_signal=$status" ;;
    esac
    echo "result=$(show "$svc" Result)"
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
  # The line the row shows: the last one matching JOB_SUMMARY_PATTERN, else the last line.
  summary=""
  [ -n "${JOB_SUMMARY_PATTERN:-}" ] && summary=$(printf '%s\n' "$block" | grep -E -- "$JOB_SUMMARY_PATTERN" | grep -v '^[[:space:]]*$' | tail -1)
  [ -n "$summary" ] || summary=$(printf '%s\n' "$block" | grep -v '^[[:space:]]*$' | tail -1)
  echo "last_line=$(printf '%s\n' "$summary" | cut -c1-300)"
fi

# The most recent time the job was due, in JOB_TZ (GNU date). "today HH:MM" in
# that zone holds across a daylight-saving change.
if [ -n "${JOB_TZ:-}" ] && [ ! -f "/usr/share/zoneinfo/$JOB_TZ" ]; then
  # date would quietly use UTC for a zone it doesn't know.
  echo "bad_tz=$JOB_TZ"
elif [ -n "${JOB_AT:-}" ]; then
  [ -n "${JOB_TZ:-}" ] && export TZ="$JOB_TZ"
  due=$(date -d "today $JOB_AT" +%s 2>/dev/null)
  if [ -n "$due" ] && [ "$due" -gt "$now" ]; then due=$(date -d "yesterday $JOB_AT" +%s 2>/dev/null); fi
  echo "last_due=$due"
fi
exit 0
