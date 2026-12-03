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
| ($c.name // $c.label) as $name
| ($c.grace_minutes // 30) as $grace
| ($p.now | num) as $now | ($in.host.facts.boot // 0) as $boot
| ($p.log_mtime | num) as $mtime | ($p.last_due | num) as $due
| ($mtime != null and $due != null and $mtime >= $due) as $ran
| ($mtime != null and $mtime >= $boot) as $since_boot
| ($p.last_exit | num | exit_code) as $exit
| ((($ran | not) and $due != null and ($now - $due) > $grace * 60)) as $missed
| def when: when($now);
  (if $p.loaded != "true" then row($name; "warn"; "not loaded on \($in.host.name) (moved? remove it from the config if so)")
   elif $p.pid then row($name; "ok"; "running now")
   elif $p.log_file == null then row($name; "warn"; "no log matching \($c.log)")
   elif $missed then
     row($name; "warn"; "missed its \($due | hhmm) run"
       + (if $due < $boot then " (\($in.host.name) was off or restarting)" else "" end)
       + "; last ran \($mtime | when)")
   elif $since_boot and $exit != null and $exit != 0 then
     row($name; "warn"; "\(if ($exit | type) == "string" then "killed by \($exit)" else "exited \($exit)" end) at \($mtime | when): \($p.first_error // $p.last_line // "see its log" | clip)")
   elif $p.first_error then row($name; "warn"; "\($p.first_error | clip) (\($mtime | when))")
   elif ($ran | not) and $due != null then row($name; "ok"; "due at \($c.at)")
   else row($name; "ok"; "ran \($mtime | when)" + (if $p.last_line then ": \($p.last_line | clip)" else "" end)) end)
  | {rows: [. + {ack_key: "\($mtime)/\($due)/\($p.loaded == "true")/\($missed)"}]}
