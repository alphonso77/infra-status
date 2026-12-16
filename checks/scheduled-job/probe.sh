# Runs on the host (macOS, /bin/bash 3.2) and prints key=value lines about one
# launchd job: is it loaded, its last exit, when it was last due, and what its
# newest log (or the last run's block of an appended log) says. Read-only.
# Set ahead of it: JOB_LABEL, JOB_AT (HH:MM or empty), JOB_TZ (its zone, or empty
# for the host's), JOB_LOG (path or glob,
# may start with ~), JOB_RUN_MARKER, JOB_ERROR_PATTERN and JOB_SUMMARY_PATTERN
# (extended regexes, may be empty).
expand() { case $1 in "~"|"~/"*) printf '%s' "$HOME${1#\~}" ;; *) printf '%s' "$1" ;; esac; }
now=$(date +%s)
echo "now=$now"

lc=$(launchctl list "$JOB_LABEL" 2>/dev/null) && echo "loaded=true" || echo "loaded=false"
# LastExitStatus is a wait status: exit n is n * 256; 1 to 255 is the signal that killed it.
echo "last_exit=$(printf '%s\n' "$lc" | sed -n 's/.*"LastExitStatus" = \(-\{0,1\}[0-9]*\);.*/\1/p')"
echo "pid=$(printf '%s\n' "$lc" | sed -n 's/.*"PID" = \([0-9]*\);.*/\1/p')"

# The newest file the log pattern matches. Unquoted so the glob expands; IFS of
# a newline so spaces in the path don't split it.
log=$(expand "${JOB_LOG:-}")
file=""
# shellcheck disable=SC2086
[ -n "$log" ] && file=$(IFS=$'\n'; ls -t $log 2>/dev/null | head -1)
if [ -n "$file" ] && [ -f "$file" ]; then
  echo "log_file=$file"
  echo "log_mtime=$(stat -f %m "$file")"
  start=1
  if [ -n "${JOB_RUN_MARKER:-}" ]; then
    start=$(grep -nE -- "$JOB_RUN_MARKER" "$file" | tail -1 | cut -d: -f1)
    start=${start:-1}
  fi
  block=$(tail -n +"$start" "$file")
  [ -n "${JOB_ERROR_PATTERN:-}" ] && echo "first_error=$(printf '%s\n' "$block" | grep -m1 -E -- "$JOB_ERROR_PATTERN" | cut -c1-300)"
  # The line the row shows: the last one matching JOB_SUMMARY_PATTERN, else the last line.
  summary=""
  [ -n "${JOB_SUMMARY_PATTERN:-}" ] && summary=$(printf '%s\n' "$block" | grep -E -- "$JOB_SUMMARY_PATTERN" | grep -v '^[[:space:]]*$' | tail -1)
  [ -n "$summary" ] || summary=$(printf '%s\n' "$block" | grep -v '^[[:space:]]*$' | tail -1)
  echo "last_line=$(printf '%s\n' "$summary" | cut -c1-300)"
fi

# The most recent time the job was due, by the host's own clock and zone.
# Yesterday's is found with -v-1d, not by subtracting 86400 s, so the
# wall-clock time holds across a daylight-saving change.
if [ -n "${JOB_TZ:-}" ] && [ ! -f "/usr/share/zoneinfo/$JOB_TZ" ]; then
  # date would quietly use UTC for a zone it doesn't know.
  echo "bad_tz=$JOB_TZ"
elif [ -n "${JOB_AT:-}" ]; then
  [ -n "${JOB_TZ:-}" ] && export TZ="$JOB_TZ"
  today=$(date +%Y-%m-%d)
  due=$(date -j -f '%Y-%m-%d %H:%M:%S' "$today $JOB_AT:00" +%s 2>/dev/null)
  if [ -n "$due" ] && [ "$due" -gt "$now" ]; then
    due=$(date -j -v-1d -f '%Y-%m-%d %H:%M:%S' "$today $JOB_AT:00" +%s 2>/dev/null)
  fi
  echo "last_due=$due"
fi
exit 0
