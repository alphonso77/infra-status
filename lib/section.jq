# Assembles a section from its host's state and its checks' output, applying
# acknowledgments. Runs on every refresh, also when the raw part came from the
# cache, so an acknowledgment shows at once.
# Input:  {id, title, fetched_at (epoch), host (host state or null),
#          other_hosts [host states of checks that override the host],
#          checks [{type, name, rows[], issues[]?, summary?, extra{}?}]}
# Args:   $now (epoch), $acks ({"<section id>/<row name, spaces as ->": ack_key or {key, until}})
# Output: {id, title, state, summary, rows[], issues[], fetched_at, ssh} plus
#         each check's extra fields (e.g. the runners' repo, runners and jobs).
include "common";

# The "Reachable" row of a host.
def host_row($label):
  .reach as $r | .facts as $f | (.ssh // .name) as $where
  | if $r.state == "ok" then
      if ($f.os == "Darwin" and $f.console_user == "root") then row($label; "down"; "logged out: Screen Share to \($where) and log in")
      else row($label; "ok"; "up \(if $f.boot then ($f.now - $f.boot) | dur else "?" end)"
                             + (if $f.os == "Darwin" and ($f.console_user // "") != "" then ", \($f.console_user) logged in" else "" end)) end
    elif $r.state == "probe_failed" then row($label; "warn"; "SSH works, but the probe failed: \($r.detail)")
    elif $r.state == "tailscale_off" then row($label; "warn"; "this Mac's Tailscale is off, so \($where) can't be checked")
    elif $r.state == "no_tailscale" then row($label; "down"; "booted, but its own Tailscale is down (it answers only through the unlock path)")
    elif $r.state == "locked" then row($label; "down"; "locked after a restart: run ssh \(.unlock_ssh) and enter the Mac password")
    else row($label; "down"; "unreachable: \($where)\(if .unlock_ssh then " (or the unlock path)" else "" end) is down\(if $r.detail then " (\($r.detail))" else "" end)") end;

.id as $sid
| (if .host and .host.ssh then .host | host_row("Reachable") else null end) as $host_row
| [ (.other_hosts // [])[] | select(host_up | not) | host_row("Reachable (\(.name))") ] as $other_rows
# Acknowledgments: a warning whose ack_key matches the one recorded shows as ok.
| [ .checks[] | .rows = [ .rows[] | if .ack_key then
      # Spaces and the like become "-", so the id passes through a menu bar's parameters whole.
      "\($sid)/\(.name | gsub("[^A-Za-z0-9._:-]+"; "-"))" as $aid
      | .ack_id = $aid
      # An acknowledgment is the ack_key it was given for, or {key, until} for a
      # row with an ack_ttl: it then lapses at that time.
      | ($acks[$aid] // null) as $a
      | if .state == "warn" and (($a | type) == "string" and $a == .ack_key
                                 or ($a | type) == "object" and $a.key == .ack_key and $now < ($a.until // infinite))
        then .state = "ok" | .acknowledged = true | (if ($a | type) == "object" and $a.until then .ack_until = $a.until else . end)
        else . end
    else . end ] ] as $checks
| ([$host_row | select(. != null)] + $other_rows + [$checks[].rows[]]) as $rows
| [ ([$host_row | select(. != null)] + $other_rows)[] | select(.state != "ok") | {level: .state, text: "\(.name): \(.text)"} ] as $host_issues
| ($host_issues + [ $checks[] | if .issues then .issues[]
                               else .rows[] | select(.state != "ok") | {level: .state, text: "\(.name): \(.text)"} end ]) as $issues
| ([ (if $host_row and $host_row.state != "ok" then $host_row.text
      else $checks[].summary | select(. != null and . != "") end),
     (if ($issues | length) > 0 then plural($issues | length; "issue") else empty end) ]
   | if length == 0 then "all ok" else join(", ") end) as $summary
| (reduce $checks[] as $c ({}; . + ($c.extra // {})))
  + {
      id: $sid,
      title: .title,
      ssh: (.host.ssh // null),
      fetched_at: (.fetched_at | todate),
      state: worst([$rows[].state] + [$issues[].level]),
      summary: $summary,
      rows: $rows,
      issues: $issues
    }
