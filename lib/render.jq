# Renders the status model (from combine.jq) as a terminal screen.
# Input: the model. $color: "1" for ANSI colors.

def c($code): if $color == "1" then "\u001b[\($code)m" else "" end;
def reset: c("0");
def bold($s): c("1") + $s + reset;
def dim($s): c("2") + $s + reset;
def tone($state; $s):
  (if $state == "ok" then c("32") elif $state == "warn" then c("33") else c("31") end) + $s + reset;
def dur: if . == null then "?"
  elif . < 60 then "\(. | floor)s"
  elif . < 3600 then "\(. / 60 | floor)m"
  else "\(. / 3600 | floor)h \(. % 3600 / 60 | floor)m" end;
def ago($t): try ((now - ($t | fromdateiso8601)) | dur) catch "?";
def hhmm: . as $t | try (fromdateiso8601 | strflocaltime("%H:%M:%S")) catch $t;
def pad($n): tostring | . + (" " * ([$n - length, 0] | max));
def header: bold(.title) + "  " + tone(.state; .state | ascii_upcase) + "  " + .summary;

# The Runners section: GitHub's view and the runner's own, per runner, then unfinished jobs.
def runners_body:
  (.runners | map(.name | length) | max // 4) as $w
  | (.runners[] |
      ( if .github == null then tone("down"; "not in GitHub")
        else (tone(if .github.status == "online" then "ok" else "down" end; .github.status)
              + ", " + (if .github.busy then "busy" else "idle" end)) end ) as $gh
      | ( if .host.error then tone("warn"; .host.error)
          elif .host.busy then "running \(.host.job) (run \(.host.run_id // "?")) since \(.host.job_started | hhmm), \(ago(.host.job_started))"
          elif .host.last_finished then "idle · last: \(.host.job) \(.host.last_result) at \(.host.last_finished | hhmm), \(ago(.host.last_finished)) ago"
          else "idle · no jobs in this log" end ) as $rn
      | (bold(.name | pad($w)) + "  GitHub: " + $gh + "   Runner: " + $rn),
        ( if .host.error then empty else
            (" " * $w) + "  " + dim(
              "service \(.host.service // "?")"
              + " · clock " + (if (.host.clock_skew_s // 0) == 0 then "in sync" else "\(.host.clock_skew_s)s off" end)
              + (if .host.errors_15m > 0 then " · \(.host.errors_15m) error burst\(if .host.errors_15m > 1 then "s" else "" end) in 15m (last \(.host.last_error | hhmm))" else "" end)
              + (if .github then " · " + (.github.labels | join(",")) else "" end))
          end )
    ),
    (if (.jobs | length) > 0 then
       "", "  " + bold("Jobs"),
       (.jobs[] | "  \(.name)  run \(.run_id)  \(.status) \(.age_s | dur)"
                  + (if .runner then " on \(.runner)" else "" end)
                  + (if .on_runner == null then ""
                     elif .on_runner.busy then (if .status == "queued" then dim("  (\(.on_runner.name) is running it)") else "" end)
                     else dim("  (\(.on_runner.name) finished it: \(.on_runner.result))") end))
     else empty end);

# Any other section: one line per row.
def rows_body:
  (.rows | map(.name | length) | max // 4) as $w
  | .rows[] | bold(.name | pad($w)) + "  "
    + (if .acknowledged then dim("ack ") + "  " + dim(.text + (if .ack_until then " (acknowledged until \(.ack_until | strflocaltime("%a %H:%M")))" else "" end))
       else tone(.state; .state | pad(4)) + "  " + .text end);

[
  bold("infra-status") + "  " + dim(.checked_at | hhmm) + "   " + tone(.state; .state | ascii_upcase),
  (.sections[] |
     "",
     (if .repo then header + "  " + dim(.repo) else header end),
     "",
     (if .runners then runners_body else rows_body end)),
  (if (.issues | length) > 0 then
     "", bold("Issues"),
     (.issues[] | "  " + tone(.level; "!") + " " + .text)
   else empty end)
]
| .[]
