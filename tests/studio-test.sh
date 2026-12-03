#!/usr/bin/env bash
# Feeds made-up Studio states through lib/studio.jq and checks each row's
# state and text. No network. Run: tests/studio-test.sh
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
NOW=1800000000                 # this Mac's clock
BOOT=$((NOW - 3 * 86400))      # the Studio has been up three days
DUE=$((NOW - 2 * 3600))        # the job was due two hours ago
iso() { date -u -r $((NOW - $1)) +%Y-%m-%dT%H:%M:%SZ; }  # iso <seconds ago>
fails=0

CFG=$(jq -nc '{ssh: "studio", unlock_ssh: "studio-unlock", ollama_url: "http://studio:11434",
  tm_destination_id: "DEST", tm_volume: "TM", tm_warn_hours: 24, tm_down_hours: 72, job_grace_minutes: 30,
  jobs: [{name: "nightly", label: "com.example.nightly", at: "03:00", log: "~/nightly/*.log"}]}')

# A healthy Studio: every rc-doctor group ok, one job that ran after it was due.
REMOTE=$(jq -nc --argjson now $NOW --argjson boot $BOOT --argjson due $DUE '{
  fetched_at: $now, reach: {state: "ok", detail: null},
  ollama: {ok: true, models: ["a", "b"], loaded: ["a"]},
  probe: {now: $now, boot: $boot, console_user: "me", tm_volume: {mounted: true},
    rc_doctor: [
      {group: "install", level: "ok", text: "clone is at origin/main"},
      {group: "remote-control", level: "ok", text: "rc-loop is running"},
      {group: "chrome", level: "fail", text: "no browser"},
      {group: "ollama", level: "ok", text: "Ollama answers"},
      {group: "tunnel", level: "ok", text: "tunnel asks for credentials"}],
    jobs: [{label: "com.example.nightly", loaded: true, last_exit: 0, running: false,
            log_file: "/x/1.log", log_mtime: ($due + 180), last_due: $due,
            first_error: null, last_line: "all good"}]}}')
TM=$(jq -nc --arg latest "$(iso 3600)" '{found: true, latest: $latest, result: "0", running: false}')

# check <description> <row name> <want state> <want text substring> [remote jq edit] [tm jq edit] [acks json]
check() {
  local remote tm got state text acks='{}'
  [ $# -ge 7 ] && acks=$7
  remote=$(jq -c "${5:-.}" <<< "$REMOTE"); tm=$(jq -c "${6:-.}" <<< "$TM")
  got=$(jq -n --argjson now $NOW --argjson cfg "$CFG" --argjson remote "$remote" --argjson tm "$tm" --argjson acks "$acks" \
          -f "$ROOT/lib/studio.jq" | jq -r --arg r "$2" '(.rows[] | select(.name == $r) | "\(.state)\t\(.text)") // "absent\t"')
  state=${got%%$'\t'*}; text=${got#*$'\t'}
  if [ "$state" = "$3" ] && [[ $text == *"$4"* ]]; then echo "ok   $1"
  else echo "FAIL $1"; echo "     want: $3 *$4*"; echo "     got:  $state $text"; fails=$((fails + 1)); fi
}

# Reachability ladder
check "healthy" Reachable ok "up 3d, me logged in"
check "logged out at the login window" Reachable down "logged out" '.probe.console_user = "root"'
check "logged out hides the rows that need a login" Ollama absent "" '.probe.console_user = "root"'
check "this Mac's Tailscale is off" Reachable warn "this Mac's Tailscale is off" '.reach.state = "tailscale_off" | .probe = null'
check "...and nothing else is blamed" "Remote Control" absent "" '.reach.state = "tailscale_off" | .probe = null'
check "booted, its Tailscale down" Reachable down "its own Tailscale is down" '.reach.state = "no_tailscale" | .probe = null'
check "locked at FileVault" Reachable down "ssh studio-unlock" '.reach.state = "locked" | .probe = null'
check "unreachable" Reachable down "unreachable" '.reach = {state: "unreachable", detail: "timed out"} | .probe = null'
check "SSH works, probe fails" Reachable warn "the probe failed: no jq" '.probe = {error: "no jq"}'
check "Time Machine still shown while unreachable" "Time Machine" ok "last backup 1h" '.reach.state = "unreachable" | .probe = null'

# Ollama, tunnel, Remote Control
check "Ollama up" Ollama ok "2 models, loaded now: a"
check "Ollama down" Ollama down "connection refused" '.ollama = {ok: false, error: "connection refused"}'
check "Ollama not configured" Ollama absent "" '.ollama = null'
check "tunnel open to anyone" Tunnel down "anyone" '.probe.rc_doctor[4] = {group: "tunnel", level: "fail", text: "answered without credentials; anyone can use it"}'
check "no tunnel set up" Tunnel absent "" '.probe.rc_doctor |= map(select(.group != "tunnel"))'
check "server down" "Remote Control" down "no remote-control server" '.probe.rc_doctor[1] = {group: "remote-control", level: "fail", text: "no remote-control server is running"}'
check "clone behind: install only warns" "Remote Control" warn "isn't at origin/main" '.probe.rc_doctor[0] = {group: "install", level: "fail", text: "clone isn'"'"'t at origin/main"}'
check "chrome fails are ignored" "Remote Control" ok "checks ok"
check "old rc-doctor without --json" "Remote Control" warn "needs claude-remote-studio" '.probe.rc_doctor = "rc-doctor gave no JSON (needs claude-remote-studio with rc-doctor --json)"'

# Time Machine (thresholds 24 h / 72 h)
check "backup an hour ago" "Time Machine" ok "last backup 1h"
check "backup 30 h ago" "Time Machine" warn "last backup 30h" . ".latest = \"$(iso $((30 * 3600)))\""
check "backup 4 days ago" "Time Machine" down "last backup 4d" . ".latest = \"$(iso $((96 * 3600)))\""
check "backing up now, never stale" "Time Machine" ok "backing up now" . ".latest = \"$(iso $((96 * 3600)))\" | .running = true"
check "destination not in settings" "Time Machine" warn "isn't in this Mac's Time Machine settings" . '.found = false | .latest = null'
check "volume not mounted on the Studio" "Time Machine" warn "TM isn't mounted" '.probe.tm_volume.mounted = false'

# Scheduled jobs
check "ran after it was due" nightly ok "all good"
check "missed its run" nightly warn "missed its" ".probe.jobs[0].log_mtime = ($DUE - 86400 + 180)"
check "missed while the Studio was off" nightly warn "was off or restarting" ".probe.jobs[0].log_mtime = ($DUE - 86400 + 180) | .probe.boot = ($DUE + 600)"
check "just due, inside the grace period" nightly ok "due" ".probe.jobs[0].last_due = ($NOW - 600) | .probe.jobs[0].log_mtime = ($DUE - 86400)"
check "running now" nightly ok "running now" '.probe.jobs[0].running = true | .probe.jobs[0].log_mtime = 0'
check "exited 1" nightly warn "exited 1" '.probe.jobs[0].last_exit = 256 | .probe.jobs[0].first_error = "jira: Command failed"'
check "exit 0 but an error line" nightly warn "filing failed: twg" '.probe.jobs[0].first_error = "filing failed: twg"'
check "just rebooted: status 0 isn't read as a result" nightly ok "ran" ".probe.boot = ($DUE + 600) | .probe.jobs[0].last_exit = 0"
check "just rebooted: an old non-zero status is ignored too" nightly ok "ran" ".probe.boot = ($DUE + 600) | .probe.jobs[0].last_exit = 256"
check "killed by a signal" nightly warn "killed by signal 9" '.probe.jobs[0].last_exit = 9'
check "a job with no time set: ran, not due 19:00" nightly ok "ran" '.probe.jobs[0].last_due = null'
check "rc-doctor note shown, not counted as ok" "Remote Control" ok "2 checks ok; note: no sign-in status yet" '.probe.rc_doctor += [{group: "remote-control", level: "note", text: "no sign-in status yet"}]'
check "not loaded (moved off the Studio)" nightly warn "not loaded on the Studio" '.probe.jobs[0].loaded = false'
check "no log yet" nightly warn "no log matching" '.probe.jobs[0].log_file = null | .probe.jobs[0].log_mtime = null'

# Acknowledged job warnings: hidden for this run only
FAILED='.probe.jobs[0].first_error = "filing failed: twg"'
RUN="$(( DUE + 180 ))/$DUE/true/false"
check "acknowledged warning reads ok" nightly ok "filing failed" "$FAILED" . "{\"com.example.nightly\": \"$RUN\"}"
check "acknowledgment for an older run doesn't apply" nightly warn "filing failed" "$FAILED" . '{"com.example.nightly": "1/2/true"}'
check "a new run brings the warning back" nightly warn "filing failed" "$FAILED | .probe.jobs[0].log_mtime += 86400 | .probe.jobs[0].last_due += 86400" . "{\"com.example.nightly\": \"$RUN\"}"
check "next due time passes with no run: missed shows despite the ack" nightly warn "missed its" "$FAILED | .probe.jobs[0].last_due += 86400 | .probe.now += 86400" . "{\"com.example.nightly\": \"$RUN\"}"
# Acknowledged inside the grace window, before the run is due: once the grace
# period passes with no run, "missed" must show despite the acknowledgment.
OLD="$FAILED | .probe.jobs[0].log_mtime = ($DUE - 86400 + 180)"
GRACE_KEY="$(( DUE - 86400 + 180 ))/$DUE/true/false"
check "ack in the grace window: still acknowledged inside it" nightly ok "filing failed" "$OLD | .probe.now = ($DUE + 600)" . "{\"com.example.nightly\": \"$GRACE_KEY\"}"
check "ack in the grace window doesn't hide the missed run after it" nightly warn "missed its" "$OLD | .probe.now = ($DUE + 3600)" . "{\"com.example.nightly\": \"$GRACE_KEY\"}"
got=$(jq -n --argjson now $NOW --argjson cfg "$CFG" --argjson remote "$(jq -c "$FAILED" <<< "$REMOTE")" --argjson tm "$TM" \
  --argjson acks "{\"com.example.nightly\": \"$RUN\"}" -f "$ROOT/lib/studio.jq" | jq -r '"\(.state) \(.issues | length) \(.rows[] | select(.name == "nightly") | .acknowledged)"')
if [ "$got" = "ok 0 true" ]; then echo "ok   acknowledged: section ok, no issue, row flagged"
else echo "FAIL acknowledged section"; echo "     want: ok 0 true"; echo "     got:  $got"; fails=$((fails + 1)); fi

# Section state and summary
got=$(jq -n --argjson now $NOW --argjson cfg "$CFG" --argjson remote "$REMOTE" --argjson tm "$TM" --argjson acks '{}' -f "$ROOT/lib/studio.jq" | jq -r '"\(.id) \(.state) \(.summary)"')
want="studio ok Ollama 2 models, last backup 1h 0m ago"
if [ "$got" = "$want" ]; then echo "ok   section: healthy summary"; else echo "FAIL section summary"; echo "     want: $want"; echo "     got:  $got"; fails=$((fails + 1)); fi

[ $fails = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
