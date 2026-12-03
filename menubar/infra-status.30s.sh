#!/usr/bin/env bash
# <xbar.title>infra-status</xbar.title>
# <xbar.desc>Self-hosted GitHub Actions runners and a Mac server, in one icon.</xbar.desc>
# <xbar.dependencies>gh,jq,ssh</xbar.dependencies>
# <xbar.abouturl>https://github.com/alphonso77/infra-status</xbar.abouturl>
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>
# <swiftbar.hideLastUpdated>false</swiftbar.hideLastUpdated>
#
# SwiftBar plugin. Symlink it into the SwiftBar plugin folder; the ".30s" in
# the name is the refresh interval. It wraps `infra-status --json`.

# Menu-bar apps start with a minimal PATH; add where gh and jq usually live.
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"

# Follow the symlink from the plugin folder back to the checkout.
self=$0
while [ -L "$self" ]; do
  link=$(readlink "$self")
  case $link in /*) self=$link ;; *) self=$(dirname "$self")/$link ;; esac
done
BIN=${INFRA_STATUS_BIN:-$(cd "$(dirname "$self")/.." && pwd -P)/infra-status}

# --cached: reuse the Studio check between refreshes (the "Refresh now" item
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
  (.sections | map(select(.id == "runners")) | first) as $runners
  | (.sections | map(select(.id == "studio")) | first) as $studio
  # SwiftBar hands Terminal one command line, where a leading ~ would expand to
  # the home folder on this Mac. ssh runs remote commands from the home folder on the server, so
  # the rc-doctor shortcut drops "~/" and uses the path relative to it.
  | ($runners.busy // 0) as $busy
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
          ("\(.name): \(.text) (acknowledged)" | clean) + " | sfimage=checkmark.circle color=#8E8E93",
          "--Show the warning again | bash=\($bin | clean) param1=--unack param2=\(.label | clean) terminal=false refresh=true"
        else
          ("\(.name): \(.text)" | clean)
            + " | sfimage=\(if .text | test("offline|not in GitHub|unreachable") then "circle.slash" else "server.rack" end)",
          (if .label and .state == "warn" then
             "--Acknowledge until its next run | bash=\($bin | clean) param1=--ack param2=\(.label | clean) terminal=false refresh=true"
           else empty end)
        end),
      (if .id == "runners" and (.jobs | length) > 0 then
         .repo as $repo | "---", "Jobs | size=11",
         (.jobs[] | ("\(.name) · run \(.run_id) · \(.status)"
                      + (if .on_runner and (.on_runner.busy | not) then " (\(.on_runner.name) finished it)" else "" end)
                     | clean)
                    + " | href=https://github.com/\($repo)/actions/runs/\(.run_id)")
       else empty end)),
    (if $n > 0 then "---", "Issues | size=11", (.issues[] | (.text | clean) + " | color=\(.level | color) size=12") else empty end),
    "---",
    (if $runners.repo then "Open GitHub Actions | href=https://github.com/\($runners.repo)/actions" else empty end),
    "Watch in Terminal | bash=\($bin | clean) param1=-w terminal=true",
    (if $studio.ssh then
       "ssh \($studio.ssh | clean) in Terminal | bash=/usr/bin/ssh param1=\($studio.ssh | clean) terminal=true",
       "Run rc-doctor in Terminal | bash=/usr/bin/ssh param1=-t param2=\($studio.ssh | clean) param3=\($studio.rc_doctor | clean | sub("^~/"; "")) terminal=true"
     else empty end),
    "Refresh now | bash=\($bin | clean) param1=--clear-cache terminal=false refresh=true"
' <<< "$model"
