# Builds the Studio section from what the CLI gathered.
# Inputs:
#   $now     epoch seconds on this Mac
#   $cfg     the studio config, with defaults filled in
#   $remote  {fetched_at, reach: {state, detail}, probe, ollama}
#            reach.state: ok | tailscale_off | no_tailscale | locked | unreachable
#            probe: lib/studio-probe.sh's object, or {error}
#            ollama: null (not configured) or {ok, models[], loaded[], error}
#   $tm      null (not configured) or {found, latest (ISO, completed backups only), running, result}
#   $acks    {label: run key} of job warnings acknowledged with --ack (may be {})
# Output: a section {id, title, state, summary, rows[], issues[], fetched_at, ssh, rc_doctor}.

def worst($levels): if any($levels[]; . == "down") then "down" elif any($levels[]; . == "warn") then "warn" else "ok" end;
def dur: if . == null then "?"
  elif . < 60 then "\(. | floor)s"
  elif . < 3600 then "\(. / 60 | floor)m"
  elif . < 172800 then "\(. / 3600 | floor)h \(. % 3600 / 60 | floor)m"
  else "\(. / 86400 | floor)d" end;
def hhmm: strflocaltime("%H:%M");
def when: if $now - . < 72000 then hhmm else strflocaltime("%a %H:%M") end;
def row($name; $state; $text): {name: $name, state: $state, text: $text};
def clip: if length > 120 then .[:119] + "…" else . end;
# `launchctl list <label>` gives LastExitStatus as a wait status: exit n is n * 256,
# and a value from 1 to 255 is the signal that killed it (the plain table shows those negated).
def exit_code: if . == null then null elif . < 0 then "signal \(-.)" elif . >= 256 then (. / 256 | floor)
  elif . > 0 then "signal \(.)" else 0 end;

$remote.reach as $reach
| $remote.probe as $p
| ($reach.state == "ok" and ($p.error | not)) as $probed
| ($probed and $p.console_user == "root") as $logged_out

# Reachable: the ladder, worked out by the CLI.
| (if $reach.state == "ok" then
     if $p.error then row("Reachable"; "warn"; "SSH works, but the probe failed: \($p.error)")
     elif $logged_out then row("Reachable"; "down"; "logged out: Screen Share to the Studio and log in")
     else row("Reachable"; "ok"; "up \(($p.now - $p.boot) | dur), \($p.console_user) logged in") end
   elif $reach.state == "tailscale_off" then row("Reachable"; "warn"; "this Mac's Tailscale is off, so the Studio can't be checked")
   elif $reach.state == "no_tailscale" then row("Reachable"; "down"; "booted, but its own Tailscale is down (it answers only through the unlock path)")
   elif $reach.state == "locked" then row("Reachable"; "down"; "locked after a restart: run ssh \($cfg.unlock_ssh) and enter the Mac password")
   else row("Reachable"; "down"; "unreachable: the Studio\(if $cfg.unlock_ssh then " (or the unlock path)" else "" end) is down\(if $reach.detail then " (\($reach.detail))" else "" end)") end) as $reach_row

# Everything below needs a logged-in, probed Studio; otherwise it's left out
# rather than reported as a pile of failures with one cause.
| ($probed and ($logged_out | not)) as $up
| ($p.rc_doctor | if type == "array" then . else null end) as $rcd

| (if $up and $remote.ollama then
     $remote.ollama as $o
     | if $o.ok then row("Ollama"; "ok"; "\($o.models | length) model\(if ($o.models | length) == 1 then "" else "s" end)"
                      + (if ($o.loaded | length) > 0 then ", loaded now: \($o.loaded | join(", "))" else ", none loaded" end))
       else row("Ollama"; "down"; "not answering at \($cfg.ollama_url)\(if $o.error then ": \($o.error)" else "" end)") end
   else null end) as $ollama_row

# rc-doctor checks, by group. fail in a group that matters is down; in install, warn.
| def rcd_row($name; $groups; $fail_level; ok_text):
    ($rcd | map(select(.group as $g | $groups | index($g)))) as $checks
    | ($checks | map(select(.level == "fail"))) as $fails
    | if ($checks | length) == 0 then null
      elif ($fails | length) > 0 then
        row($name; ($fails | map(if .group == "install" then "warn" else $fail_level end)) as $l | worst($l);
            $fails[0].text + (if ($fails | length) > 1 then " (+\($fails | length - 1) more)" else "" end))
      else row($name; "ok"; $checks | ok_text) end;
  def oks: "\(map(select(.level == "ok")) | length) checks ok"
           + (map(select(.level == "note"))[0].text | if . then "; note: \(.)" else "" end);
  (if $up and $rcd then rcd_row("Tunnel"; ["tunnel"]; "down"; oks) else null end) as $tunnel_row
| (if $up and $rcd then rcd_row("Remote Control"; ["remote-control", "install"]; "down"; oks)
   elif $up and ($p.rc_doctor | type) == "string" then row("Remote Control"; "warn"; $p.rc_doctor)
   else null end) as $rc_row

# Time Machine: this Mac's last completed backup to the Studio, and the Studio's mount.
| (if $tm == null then null
   else
     (if $tm.latest then $now - ($tm.latest | fromdateiso8601) else null end) as $age
     | (if $tm.found | not then ["warn", "destination \($cfg.tm_destination_id) isn't in this Mac's Time Machine settings"]
        elif $tm.running then ["ok", "backing up now" + (if $age then "; last completed \($age | dur) ago" else "" end)]
        elif $age == null then ["down", "no completed backup to the Studio yet"]
        elif $age > $cfg.tm_down_hours * 3600 then ["down", "last backup \($age | dur) ago (\($tm.latest | fromdateiso8601 | when))"]
        elif $age > $cfg.tm_warn_hours * 3600 then ["warn", "last backup \($age | dur) ago (\($tm.latest | fromdateiso8601 | when))"]
        else ["ok", "last backup \($age | dur) ago"] end) as [$level, $text]
     | ($up and $p.tm_volume.mounted == false) as $unmounted
     | row("Time Machine"; worst([$level, (if $unmounted then "warn" else empty end)]);
           $text + (if $unmounted then "; \($cfg.tm_volume) isn't mounted on the Studio" else "" end))
   end) as $tm_row

# Scheduled jobs: ran when due, and what its last run said. Never worse than warn.
| [ if $up then
      ($cfg.jobs // []) as $jc
      | range(0; $jc | length) as $i
      | $jc[$i] as $c | ($p.jobs[$i] // {}) as $j
      | ($c.name // $c.label) as $name
      | ($j.log_mtime != null and $j.last_due != null and $j.log_mtime >= $j.last_due) as $ran
      | ($j.log_mtime != null and $j.log_mtime >= $p.boot) as $since_boot
      | ($j.last_exit | exit_code) as $exit
      | (($ran | not) and $j.last_due != null and ($p.now - $j.last_due) > $cfg.job_grace_minutes * 60) as $missed
      | ( if ($j.loaded | not) then row($name; "warn"; "not loaded on the Studio (moved? remove it from the config if so)")
        elif $j.running then row($name; "ok"; "running now")
        elif $j.log_file == null then row($name; "warn"; "no log matching \($c.log)")
        elif $missed then
          row($name; "warn"; "missed its \($j.last_due | hhmm) run"
            + (if $j.last_due < $p.boot then " (the Studio was off or restarting)" else "" end)
            + "; last ran \($j.log_mtime | when)")
        elif $since_boot and $exit != null and $exit != 0 then
          row($name; "warn"; "\(if ($exit | type) == "string" then "killed by \($exit)" else "exited \($exit)" end) at \($j.log_mtime | when): \($j.first_error // $j.last_line // "see its log" | clip)")
        elif $j.first_error then row($name; "warn"; "\($j.first_error | clip) (\($j.log_mtime | when))")
        elif ($ran | not) and $j.last_due != null then row($name; "ok"; "due at \($c.at)")
        else row($name; "ok"; "ran \($j.log_mtime | when)" + (if $j.last_line then ": \($j.last_line | clip)" else "" end)) end )
      # The run key names this run, this due time and whether that run was missed,
      # so an acknowledgment lasts until the job runs again or misses a run.
      | . + {label: $c.label, run: "\($j.log_mtime)/\($j.last_due)/\($j.loaded)/\($missed)"}
      | if .state == "warn" and ($acks[.label] // null) == .run then .state = "ok" | .acknowledged = true else . end
    else empty end ] as $job_rows

| ([$reach_row, $ollama_row, $tunnel_row, $rc_row, $tm_row | select(. != null)] + $job_rows) as $rows
| [ $rows[] | select(.state != "ok") | {level: .state, text: "\(.name): \(.text)"} ] as $issues
| {
    id: "studio",
    title: "Studio",
    ssh: $cfg.ssh,
    rc_doctor: $cfg.rc_doctor,
    fetched_at: ($remote.fetched_at | todate),
    state: worst([$rows[].state]),
    summary: ((if $reach_row.state != "ok" then $reach_row.text
               else [ (if $ollama_row then "Ollama \(if $ollama_row.state == "ok" then $ollama_row.text | sub(",.*"; "") else "down" end)" else empty end),
                      (if $tm_row then ($tm_row.text | sub(";.*"; "")) else empty end) ] | join(", ") end)
              + (if ($issues | length) > 0 then ", \($issues | length) issue\(if ($issues | length) > 1 then "s" else "" end)" else "" end)),
    rows: $rows,
    issues: $issues
  }
