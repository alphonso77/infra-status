#!/usr/bin/env bash
# <xbar.title>infra-status</xbar.title>
# <xbar.version>v2</xbar.version>
# <xbar.author>alphonso77</xbar.author>
# <xbar.author.github>alphonso77</xbar.author.github>
# <xbar.desc>Self-hosted runners, servers and scheduled jobs, in one icon.</xbar.desc>
# <xbar.dependencies>gh,jq,ssh</xbar.dependencies>
# <xbar.abouturl>https://github.com/alphonso77/infra-status</xbar.abouturl>
# <xbar.about>https://github.com/alphonso77/infra-status</xbar.about>
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>
# <swiftbar.hideLastUpdated>false</swiftbar.hideLastUpdated>
#
# SwiftBar plugin. Symlink it into the SwiftBar plugin folder; the ".30s" in
# the name is the refresh interval. It wraps `infra-status --json --cached`.

# Menu-bar apps start with a minimal PATH; add where gh and jq usually live.
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"

# Follow the symlink from the plugin folder back to the checkout.
self=$0
while [ -L "$self" ]; do
  link=$(readlink "$self")
  case $link in /*) self=$link ;; *) self=$(dirname "$self")/$link ;; esac
done
BIN=${INFRA_STATUS_BIN:-$(cd "$(dirname "$self")/.." && pwd -P)/infra-status}

# --cached: reuse sections' last checks between refreshes (the "Refresh now" item
# below clears that cache first).
model=$("$BIN" --json --cached 2>&1)
if ! jq -e .state >/dev/null 2>&1 <<< "$model"; then
  echo "| sfimage=exclamationmark.triangle"
  echo "---"
  echo "infra-status failed | color=red"
  printf '%s\n' "$model" | head -5 | sed 's/|/¦/g; s/$/ | font=Menlo size=11/'
  echo "Refresh | refresh=true"
  exit 0
fi

jq -r --arg bin "$BIN" '
  def clean: tostring | gsub("\\|"; "¦");
  def color: if . == "ok" then "#2E9E44" elif . == "warn" then "#E8A317" else "#D23F31" end;
  ([.sections[].busy // 0] | add // 0) as $busy
  | (.issues | length) as $n
  # Menu bar title: an icon, plus a few words only when there is something to see.
  | (if .state == "ok" then "\(if $busy > 0 then "\($busy) busy " else "" end)| sfimage=checkmark.circle"
     elif .state == "warn" then "\($n) | sfimage=exclamationmark.triangle.fill sfcolor=#E8A317"
     else "\($n) | sfimage=xmark.octagon.fill sfcolor=#D23F31" end),
    (.sections[] |
      "---",
      ("\(.title)\(if .repo then " · \(.repo)" else "" end): \(.state | ascii_upcase), \(.summary)" | clean)
        + " | color=\(.state | color)",
      (.rows[] |
        if .acknowledged then
          ("\(.name): \(.text) (acknowledged\(if .ack_until then " until \(.ack_until | strflocaltime("%a %H:%M"))" else "" end))" | clean)
            + " | sfimage=checkmark.circle color=#8E8E93",
          "--Show the warning again | bash=\($bin | clean) param1=--unack param2=\(.ack_id | clean) terminal=false refresh=true"
        else
          ("\(.name): \(.text)" | clean)
            + " | sfimage=\(if .text | test("offline|not in GitHub|unreachable") then "circle.slash" else "server.rack" end)",
          (if .ack_id and .state == "warn" then
             "--Acknowledge \(if (.ack_ttl // 0) > 0 then "for " + (.ack_ttl as $t | if $t >= 3600 then ($t / 3600 | floor) as $h | "\($h) hour\(if $h == 1 then "" else "s" end)" else "\($t / 60 | floor) minutes" end) else "until its next run" end) | bash=\($bin | clean) param1=--ack param2=\(.ack_id | clean) terminal=false refresh=true"
           else empty end)
        end),
      (if .repo and ((.jobs // []) | length) > 0 then
         .repo as $repo | "---", "Jobs | size=11",
         (.jobs[] | ("\(.name) · run \(.run_id) · \(.status)"
                      + (if .on_runner and (.on_runner.busy | not) then " (\(.on_runner.name) finished it)" else "" end)
                     | clean)
                    + " | href=https://github.com/\($repo)/actions/runs/\(.run_id)")
       else empty end)),
    (if $n > 0 then "---", "Issues | size=11", (.issues[] | (.text | clean) + " | color=\(.level | color) size=12") else empty end),
    "---",
    ([.sections[].repo // empty] | unique | (length > 1) as $several
      | .[] | "Open GitHub Actions\(if $several then " for \(.)" else "" end) | href=https://github.com/\(.)/actions"),
    "Watch in Terminal | bash=\($bin | clean) param1=-w terminal=true",
    ([.sections[].ssh // empty] | unique[] | "ssh \(. | clean) in Terminal | bash=/usr/bin/ssh param1=\(. | clean) terminal=true"),
    # Items from the config: {title, href} or {title, run: [program, args...], terminal}.
    # SwiftBar hands Terminal one command line, so a leading ~ in an argument
    # expands on this Mac: for a path on an ssh host, give it relative to the home folder there.
    (.menu[]? | if .href then "\(.title | clean) | href=\(.href | clean)"
                elif .run then "\(.title | clean) | bash=\(.run[0] | clean)"
                  + ([.run[1:] | to_entries[] | " param\(.key + 1)=\(.value | clean | if test(" ") then "\"\(.)\"" else . end)"] | join(""))
                  + " terminal=\(if .terminal == false then "false" else "true" end)"
                else empty end),
    "Refresh now | bash=\($bin | clean) param1=--clear-cache terminal=false refresh=true",
    "infra-status on GitHub | href=https://github.com/alphonso77/infra-status"
' <<< "$model"
