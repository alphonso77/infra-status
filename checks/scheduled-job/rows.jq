# scheduled-job: the probe's key=value lines (input) and $in (the check's input) to a row.
# The row's ack_key names this run's result: acknowledging it lasts until the
# job runs again or misses its next run.
include "common";
# LastExitStatus as a wait status: exit n is n * 256, and 1 to 255 is the signal
# that killed it (the plain table shows those negated).
def exit_code: if . == null then null elif . < 0 then "signal \(-.)" elif . >= 256 then (. / 256 | floor)
  elif . > 0 then "signal \(.)" else 0 end;

kv | map_values(if . == "" then null else . end) as $p   # an empty value is no value
| $in.config as $c
| ($c.name // $c.label // $c.unit) as $name
| ($p.scheduler == "systemd") as $systemd
| ($c.grace_minutes // 30) as $grace
| ($p.now | num) as $now | ($in.host.facts.boot // 0) as $boot
| ($p.log_mtime | num) as $mtime | ($p.last_due | num) as $due
| ($mtime != null and $due != null and $mtime >= $due) as $ran
| ($mtime != null and $mtime >= $boot) as $since_boot
# launchd gives a wait status; systemd's journal gives the code or the signal.
| (if $p.last_exit then $p.last_exit | num | exit_code
   elif $p.exit_signal then "signal \($p.exit_signal)"
   elif $p.exit_code then ($p.exit_code | num // $p.exit_code)
   elif ($p.result // "success") != "success" then $p.result
   else null end) as $exit
| ((($ran | not) and $due != null and ($now - $due) > $grace * 60)) as $missed
| def when: when($now);
  (if $p.loaded != "true" then row($name; "warn"; "not loaded on \($in.host.name) (moved? remove it from the config if so)")
   elif $p.bad_tz then row($name; "warn"; "unknown time zone \($p.bad_tz | tojson) (its tz setting), so when it was due isn't known")
   elif $systemd and $p.timer_active != "active" then
     row($name; "warn"; "its timer \($c.timer // ($c.unit | sub("\\.service$"; "")) + ".timer") "
       + (if $p.timer_load == "not-found" then "doesn't exist" else "isn't active (\($p.timer_active // "?"))" end))
   elif $p.pid or $p.running == "true" then row($name; "ok"; "running now")
   elif $p.log_file == null and $systemd and ($c.log | not) then
     if $missed then row($name; "warn"; "missed its \($due | hhmm) run; no run in the journal")
     else row($name; "ok"; "no run in the journal yet") end
   elif $p.log_file == null then row($name; "warn"; "no log matching \($c.log)")
   elif $missed then
     row($name; "warn"; "missed its \($due | hhmm) run"
       + (if $due < $boot then " (\($in.host.name) was off or restarting)" else "" end)
       + "; last ran \($mtime | when)")
   # After a reboot launchd reports exit 0 for a job that hasn't run since, so
   # its status counts only for a run since boot; the journal's status is
   # always that run's own.
   elif ($systemd or $since_boot) and $exit != null and $exit != 0 then
     row($name; "warn"; "\(if ($exit | type) == "number" then "exited \($exit)" elif ($exit | startswith("signal")) then "killed by \($exit)" else "failed (\($exit))" end) at \($mtime | when): \($p.first_error // $p.last_line // "see its log" | clip)")
   elif $p.first_error then row($name; "warn"; "\($p.first_error | clip) (\($mtime | when))")
   elif ($ran | not) and $due != null then row($name; "ok"; "due at \($due | hhmm)")
   else row($name; "ok"; "ran \($mtime | when)" + (if $p.last_line then ": \($p.last_line | clip)"
                                                     elif $p.journal_unreadable then " (its output isn't readable in the journal)" else "" end)) end)
  # The key names what the warning is about; for systemd that includes the timer's state.
  | {rows: [. + {ack_key: ("\($mtime)/\($due)/\($p.loaded == "true")/\($missed)"
                          + (if $systemd then "/\($p.timer_active)" else "" end))}]}
