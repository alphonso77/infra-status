#!/usr/bin/env bash
# Feeds made-up states through each check's rows.jq and lib/section.jq, and
# checks each row's state and text. No network. Run: tests/checks-test.sh
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
L=$ROOT/lib
NOW=1800000000                 # this Mac's clock
BOOT=$((NOW - 3 * 86400))      # the host has been up three days
DUE=$((NOW - 2 * 3600))        # the job was due two hours ago
iso() { date -u -r $((NOW - $1)) +%Y-%m-%dT%H:%M:%SZ; }  # iso <seconds ago>
fails=0

# expect <description> <want state> <want text substring> <got "state<TAB>text">
expect() {
  local state=${4%%$'\t'*} text=${4#*$'\t'}
  if [ "$state" = "$2" ] && [[ $text == *"$3"* ]]; then echo "ok   $1"
  else echo "FAIL $1"; echo "     want: $2 *$3*"; echo "     got:  $state $text"; fails=$((fails + 1)); fi
}
# first_row: a check's output to "state<TAB>text" of its first row ("absent" if none).
first_row() { jq -r '(.rows[0] | "\(.state)\t\(.text)") // "absent\t"'; }

HOST='{"name": "mac", "up": true, "facts": {"now": '$NOW', "boot": '$BOOT', "os": "Darwin", "console_user": "me"}}'

# --- scheduled-job ---------------------------------------------------------
JOB_CFG='{"name": "nightly", "label": "com.example.nightly", "at": "03:00", "log": "~/nightly/*.log"}'
JOB_PROBE="now=$NOW
loaded=true
last_exit=0
pid=
log_file=/x/1.log
log_mtime=$((DUE + 180))
first_error=
last_line=all good
last_due=$DUE"
# job <description> <want state> <want text> [sed edits to the probe lines] [jq edit to the input]
job() {
  local probe input
  probe=$(sed -e "${4:-}" <<< "$JOB_PROBE")
  input=$(jq -nc --argjson c "$JOB_CFG" --argjson h "$HOST" "{config: \$c, host: \$h} | ${5:-.}")
  expect "job: $1" "$2" "$3" "$(jq -Rs -L "$L" --argjson in "$input" -f "$ROOT/checks/scheduled-job/rows.jq" <<< "$probe" | first_row)"
}
job "ran after it was due" ok "all good"
job "missed its run" warn "missed its" "s/^log_mtime=.*/log_mtime=$((DUE - 86400 + 180))/"
job "missed while the host was off" warn "mac was off or restarting" "s/^log_mtime=.*/log_mtime=$((DUE - 86400 + 180))/" ".host.facts.boot = $((DUE + 600))"
job "just due, inside the grace period" ok "due" "s/^last_due=.*/last_due=$((NOW - 600))/; s/^log_mtime=.*/log_mtime=$((DUE - 86400))/"
job "running now" ok "running now" "s/^pid=.*/pid=123/; s/^log_mtime=.*/log_mtime=0/"
job "exited 1" warn "exited 1" "s/^last_exit=.*/last_exit=256/; s/^first_error=.*/first_error=jira: Command failed/"
job "exit 0 but an error line" warn "filing failed: twg" "s/^first_error=.*/first_error=filing failed: twg/"
job "just rebooted: status 0 isn't read as a result" ok "ran" "" ".host.facts.boot = $((DUE + 600))"
job "just rebooted: an old non-zero status is ignored too" ok "ran" "s/^last_exit=.*/last_exit=256/" ".host.facts.boot = $((DUE + 600))"
job "killed by a signal" warn "killed by signal 9" "s/^last_exit=.*/last_exit=9/"
job "a job with no time set: ran, not due 19:00" ok "ran" "s/^last_due=.*/last_due=/"
job "not loaded (moved away)" warn "not loaded on mac" "s/^loaded=.*/loaded=false/"
job "no log yet" warn "no log matching" "/^log_file=/d; /^log_mtime=/d"
job "a failure with no message falls back to the last line" warn "exited 1 at" "s/^last_exit=.*/last_exit=256/"
got=$(jq -Rs -L "$L" --argjson in "$(jq -nc --argjson c "$JOB_CFG" --argjson h "$HOST" '{config: $c, host: $h}')" \
        -f "$ROOT/checks/scheduled-job/rows.jq" <<< "$JOB_PROBE" | jq -r '.rows[0].ack_key')
[ "$got" = "$((DUE + 180))/$DUE/true/false" ] && echo "ok   job: ack_key names the run" || { echo "FAIL job ack_key: $got"; fails=$((fails + 1)); }

# systemd: the same row logic, with the journal's result instead of launchd's wait status.
SD_CFG='{"name": "nightly", "scheduler": "systemd", "unit": "nightly@daily.service", "timer": "nightly-daily.timer", "at": "04:30"}'
SD_PROBE="now=$NOW
scheduler=systemd
loaded=true
timer_active=active
log_file=journal
log_mtime=$((DUE + 180))
result=
last_line=all good
last_due=$DUE"
# sd <description> <want state> <want text> [sed edits to the probe lines] [jq edit to the input]
sd() {
  local probe input
  probe=$(sed -e "${4:-}" <<< "$SD_PROBE")
  input=$(jq -nc --argjson c "$SD_CFG" --argjson h "$HOST" "{config: \$c, host: \$h} | ${5:-.}")
  expect "systemd: $1" "$2" "$3" "$(jq -Rs -L "$L" --argjson in "$input" -f "$ROOT/checks/scheduled-job/rows.jq" <<< "$probe" | first_row)"
}
sd "ran after it was due" ok "all good"
sd "exited 2 (from the journal)" warn "exited 2 at" "s/^result=.*/result=exit-code/; \$a\\
exit_code=2"
sd "killed by a signal" warn "killed by signal 15" "s/^result=.*/result=signal/; \$a\\
exit_signal=15"
sd "a failure with no exit status (timeout)" warn "failed (timeout)" "s/^result=.*/result=timeout/"
sd "a failure before this boot still counts" warn "exited 1" "\$a\\
exit_code=1" ".host.facts.boot = $((DUE + 600))"
sd "running now" ok "running now" "\$a\\
running=true"
sd "the timer is stopped" warn "its timer nightly-daily.timer isn't active (inactive)" "s/^timer_active=.*/timer_active=inactive/"
sd "the timer's default name" warn "its timer nightly@daily.timer isn't active" "s/^timer_active=.*/timer_active=/" '.config |= del(.timer)'
sd "not loaded" warn "not loaded on mac" "s/^loaded=.*/loaded=false/"
sd "no run yet, no time set" ok "no run in the journal yet" "/^log_/d; /^last_due=/d" ".config.at = null"
sd "no run, and it missed one" warn "missed its" "/^log_/d"
sd "missed its run" warn "missed its" "s/^log_mtime=.*/log_mtime=$((DUE - 86400 + 180))/"
sd "the row name falls back to the unit" ok "all good" "" '.config |= del(.name)'
sd "a timer that doesn't exist" warn "its timer nightly-daily.timer doesn't exist" "s/^timer_active=.*/timer_active=inactive/; \$a\\
timer_load=not-found"
sd "an unknown time zone" warn "unknown time zone \"America/NewYork\"" "s|^last_due=.*|bad_tz=America/NewYork|"
sd "journal unreadable: systemd's own record of the run" warn "exited 3 at" "s/^log_file=.*/log_file=systemd/; \$a\\
journal_unreadable=true\\
exit_code=3"
sd "journal unreadable, ran fine" ok "isn't readable in the journal" "s/^log_file=.*/log_file=systemd/; /^last_line=/d; \$a\\
journal_unreadable=true"
got=$(jq -Rs -L "$L" --argjson in "$(jq -nc --argjson c "$SD_CFG" --argjson h "$HOST" '{config: $c, host: $h}')" \
        -f "$ROOT/checks/scheduled-job/rows.jq" <<< "$SD_PROBE" | jq -r '.rows[0].ack_key')
[ "$got" = "$((DUE + 180))/$DUE/true/false/active" ] && echo "ok   systemd: ack_key includes the timer's state" || { echo "FAIL systemd ack_key: $got"; fails=$((fails + 1)); }

# The probes' summary line: the last line matching summary_pattern, else the
# last line. probe.sh runs here (macOS); probe-systemd.sh shares its logic.
T=$(mktemp -d); printf 'start\nDev smoke OK 11/11 passed\nnoise\nfs-run finished with exit 0\n\n' > "$T/run.log"
summary_line() { JOB_LABEL=com.example.none JOB_LOG="$T/run.log" JOB_SUMMARY_PATTERN="$1" JOB_ERROR_PATTERN= \
  bash "$ROOT/checks/scheduled-job/probe.sh" 2>/dev/null | sed -n 's/^last_line=//p'; }
for c in "|fs-run finished with exit 0" "^Dev smoke |Dev smoke OK 11/11 passed" "no such line|fs-run finished with exit 0"; do
  got=$(summary_line "${c%%|*}")
  [ "$got" = "${c#*|}" ] && echo "ok   probe: summary_pattern '${c%%|*}'" \
    || { echo "FAIL probe: summary_pattern '${c%%|*}'"; echo "     want: ${c#*|}"; echo "     got:  $got"; fails=$((fails + 1)); }
done
rm -rf "$T"

# --- time-machine ----------------------------------------------------------
TM='{"found": true, "latest": "'$(iso 3600)'", "running": false, "mounted": true}'
# tm <description> <want state> <want text> [jq edit to $tm] [jq edit to the input]
tm() {
  local t input
  t=$(jq -c "${4:-.}" <<< "$TM")
  input=$(jq -nc --argjson h "$HOST" '{config: {destination_id: "DEST", volume: "TM"}, host: $h}' | jq -c "${5:-.}")
  expect "tm: $1" "$2" "$3" "$(jq -n -L "$L" --argjson in "$input" --argjson tm "$t" --argjson now $NOW -f "$ROOT/checks/time-machine/rows.jq" | first_row)"
}
tm "backup an hour ago" ok "last backup 1h"
tm "backup 30 h ago" warn "last backup 30h" ".latest = \"$(iso $((30 * 3600)))\""
tm "backup 4 days ago" down "last backup 4d" ".latest = \"$(iso $((96 * 3600)))\""
tm "backing up now, never stale" ok "backing up now" ".latest = \"$(iso $((96 * 3600)))\" | .running = true"
tm "destination not in settings" warn "isn't in this Mac's Time Machine settings" '.found = false | .latest = null'
tm "settings unreadable (no Full Disk Access)" warn "give the app running infra-status (SwiftBar, or your terminal) Full Disk Access" '.readable = false | .found = false | .latest = null'
unreadable_ack=$(jq -n -L "$L" --argjson in "$(jq -nc --argjson h "$HOST" '{config: {destination_id: "DEST"}, host: $h}')" \
  --argjson tm '{"readable": false, "found": false, "latest": null, "running": false, "mounted": null}' --argjson now $NOW \
  -f "$ROOT/checks/time-machine/rows.jq" | jq -r '.rows[0].ack_key // "none"')
expect "tm: unreadable settings can't be acknowledged" none "" "none	$unreadable_ack"
tm "volume not mounted on the host" warn "TM isn't mounted on mac" '.mounted = false'
tm "thresholds from settings" ok "last backup 30h" ".latest = \"$(iso $((30 * 3600)))\"" '.config.warn_hours = 48'
got=$(jq -n -L "$L" --argjson in "$(jq -nc --argjson h "$HOST" '{config: {destination_id: "D", ack_hours: 12}, host: $h}')" \
        --argjson tm "$TM" --argjson now $NOW -f "$ROOT/checks/time-machine/rows.jq" | jq -r '.rows[0] | "\(.ack_key) \(.ack_ttl)"')
[ "$got" = "$(iso 3600)/true/ok/mounted 43200" ] && echo "ok   tm: ack_key names the last backup; ack_hours sets the ttl" \
  || { echo "FAIL tm ack: $got"; fails=$((fails + 1)); }
# tmkey <jq edit to $tm>: the ack_key for that state
tmkey() { jq -n -L "$L" --argjson in "$(jq -nc --argjson h "$HOST" '{config: {destination_id: "D", volume: "V"}, host: $h}')" \
            --argjson tm "$(jq -c "$1" <<< "$TM")" --argjson now $NOW -f "$ROOT/checks/time-machine/rows.jq" | jq -r '.rows[0].ack_key'; }
[ "$(tmkey '.mounted = null')" = "$(tmkey .)" ] && echo "ok   tm: an unknown mount keeps the acknowledgment" || { echo "FAIL tm: unknown mount changes the key"; fails=$((fails + 1)); }
[ "$(tmkey ".mounted = false | .latest = \"$(iso $((30 * 3600)))\"")" != "$(tmkey '.mounted = false')" ] \
  && echo "ok   tm: a staleness warning after an unmounted one is new" || { echo "FAIL tm: staleness hidden by unmount ack"; fails=$((fails + 1)); }

# --- ollama ----------------------------------------------------------------
O='{"ok": true, "models": ["a:latest", "b:7b"], "loaded": ["a:latest"]}'
# ollama <description> <want state> <want text> [jq edit to $o] [jq edit to the input]
ollama() {
  local o input
  o=$(jq -c "${4:-.}" <<< "$O")
  input=$(jq -nc --argjson h "$HOST" '{config: {url: "http://mac:11434"}, host: $h}' | jq -c "${5:-.}")
  expect "ollama: $1" "$2" "$3" "$(jq -n -L "$L" --argjson in "$input" --argjson o "$o" -f "$ROOT/checks/ollama/rows.jq" | first_row)"
}
ollama "up" ok "2 models, loaded now: a:latest"
ollama "down" down "connection refused" '{ok: false, error: "connection refused"}'
ollama "nothing loaded" ok "none loaded" '.loaded = []'
ollama "keep_loaded, loaded (an untagged name means :latest)" ok "loaded now: a:latest" . '.config.keep_loaded = ["a"]'
ollama "keep_loaded, not loaded" warn "should be loaded: b:7b" . '.config.keep_loaded = ["a", "b:7b"]'

# --- doctor ----------------------------------------------------------------
DOC_CFG='{"command": "~/bin/doc --json", "name": "Remote Control",
  "rows": [{"name": "Tunnel", "groups": ["tunnel"]},
           {"name": "Remote Control", "groups": ["remote-control", "install"], "warn_groups": ["install"]}]}'
DOC='[{"group": "install", "level": "ok", "text": "clone is at origin/main"},
      {"group": "remote-control", "level": "ok", "text": "rc-loop is running"},
      {"group": "chrome", "level": "fail", "text": "no browser"},
      {"group": "tunnel", "level": "ok", "text": "tunnel asks for credentials"}]'
# doctor <description> <row name> <want state> <want text> [jq edit to the checks, or "raw:<output>"]
doctor() {
  local out input
  case ${5:-.} in raw:*) out=${5#raw:} ;; *) out="$(jq -c "${5:-.}" <<< "$DOC")"$'\n@@exit=1' ;; esac
  input=$(jq -nc --argjson c "$DOC_CFG" --argjson h "$HOST" '{config: $c, host: $h}')
  expect "doctor: $1" "$3" "$4" "$(jq -Rs -L "$L" --argjson in "$input" -f "$ROOT/checks/doctor/rows.jq" <<< "$out" \
    | jq -r --arg r "$2" '(.rows[] | select(.name == $r) | "\(.state)\t\(.text)") // "absent\t"')"
}
doctor "all ok (a non-zero exit is fine)" "Remote Control" ok "2 checks ok"
doctor "groups no row lists are ignored" Tunnel ok "1 checks ok"
doctor "tunnel open to anyone" Tunnel down "anyone" '.[3] = {group: "tunnel", level: "fail", text: "answered without credentials; anyone can use it"}'
doctor "no tunnel checks: no row" Tunnel absent "" 'map(select(.group != "tunnel"))'
doctor "server down" "Remote Control" down "no remote-control server" '.[1] = {group: "remote-control", level: "fail", text: "no remote-control server is running"}'
doctor "a warn group only warns" "Remote Control" warn "isn't at origin/main" '.[0] = {group: "install", level: "fail", text: "clone isn'"'"'t at origin/main"}'
doctor "two fails" "Remote Control" down "(+1 more)" '.[0].level = "fail" | .[1].level = "fail"'
doctor "a note is shown, not counted as ok" "Remote Control" ok "2 checks ok; note: no sign-in status yet" '. + [{group: "remote-control", level: "note", text: "no sign-in status yet"}]'
doctor "not JSON" "Remote Control" warn "gave no JSON array (exit 2)" $'raw:usage: doc\n@@exit=2'
doctor "not found" "Remote Control" warn "~/bin/doc wasn't found on mac" $'raw:\n@@exit=127'
doctor "didn't run (SSH failed)" "Remote Control" warn "didn't run on mac" "raw:"

# --- lib/section.jq: the host's Reachable row, summary and acknowledgments ---
RAW=$(jq -nc --argjson now $NOW --argjson boot $BOOT '{
  id: "mac", title: "Mac", fetched_at: $now,
  host: {name: "mac", ssh: "mac.example", unlock_ssh: "mac-unlock", reach: {state: "ok", detail: null},
         facts: {now: $now, boot: $boot, os: "Darwin", console_user: "me"}},
  other_hosts: [],
  checks: [
    {type: "ollama", rows: [{name: "Ollama", state: "ok", text: "2 models"}], summary: "Ollama 2 models"},
    {type: "time-machine", rows: [{name: "Time Machine", state: "ok", text: "last backup 1h 0m ago"}], summary: "last backup 1h 0m ago"},
    {type: "scheduled-job", rows: [{name: "nightly job", state: "warn", text: "exited 1", ack_key: "k1"}]}]}')
# sec <description> <row name> <want state> <want text> [jq edit to the raw section] [acks json]
sec() {
  local raw acks='{}'
  [ -n "${6:-}" ] && acks=$6
  raw=$(jq -c "${5:-.}" <<< "$RAW")
  expect "section: $1" "$3" "$4" "$(jq -L "$L" --argjson now $NOW --argjson acks "$acks" -f "$L/section.jq" <<< "$raw" \
    | jq -r --arg r "$2" '(.rows[] | select(.name == $r) | "\(.state)\t\(.text)\(if .acknowledged then " (ack)" else "" end)") // "absent\t"')"
}
sec "healthy" Reachable ok "up 3d, me logged in"
sec "a Linux host" Reachable ok "up 3d" '.host.facts = {now: 1800000000, boot: 1799740800, os: "Linux"}'
sec "logged out at the login window" Reachable down "logged out: Screen Share to mac.example" '.host.facts.console_user = "root"'
sec "this Mac's Tailscale is off" Reachable warn "this Mac's Tailscale is off, so mac.example can't be checked" '.host.reach.state = "tailscale_off" | .host.facts = null'
sec "booted, its Tailscale down" Reachable down "its own Tailscale is down" '.host.reach.state = "no_tailscale" | .host.facts = null'
sec "locked at FileVault" Reachable down "run ssh mac-unlock" '.host.reach.state = "locked" | .host.facts = null'
sec "unreachable" Reachable down "unreachable: mac.example (or the unlock path) is down (timed out)" '.host.reach = {state: "unreachable", detail: "timed out"} | .host.facts = null'
sec "SSH works, the probe fails" Reachable warn "the probe failed: exit 1: no bash" '.host.reach = {state: "probe_failed", detail: "exit 1: no bash"} | .host.facts = null'
sec "no host: no Reachable row" Reachable absent "" '.host = null'
sec "another host a check uses is down" "Reachable (gar2)" down "unreachable: gar2" '.other_hosts = [{name: "gar2", ssh: "gar2", reach: {state: "unreachable"}, facts: null}]'
sec "a warning with an ack_key" "nightly job" warn "exited 1"
sec "acknowledged" "nightly job" ok "exited 1 (ack)" . '{"mac/nightly-job": "k1"}'
sec "an acknowledgment of an older run doesn't apply" "nightly job" warn "exited 1" . '{"mac/nightly-job": "k0"}'
sec "an acknowledgment with time left" "nightly job" ok "exited 1 (ack)" . "{\"mac/nightly-job\": {\"key\": \"k1\", \"until\": $((NOW + 60))}}"
sec "an acknowledgment that has lapsed" "nightly job" warn "exited 1" . "{\"mac/nightly-job\": {\"key\": \"k1\", \"until\": $((NOW - 60))}}"
sec "a timed acknowledgment of another key" "nightly job" warn "exited 1" . "{\"mac/nightly-job\": {\"key\": \"k0\", \"until\": $((NOW + 60))}}"

# summary <description> <want "state summary"> [jq edit to the raw section]
summary() {
  local got
  got=$(jq -c "${3:-.}" <<< "$RAW" | jq -L "$L" --argjson now $NOW --argjson acks '{}' -f "$L/section.jq" | jq -r '"\(.state) \(.summary)"')
  if [ "$got" = "$2" ]; then echo "ok   summary: $1"; else echo "FAIL summary: $1"; echo "     want: $2"; echo "     got:  $got"; fails=$((fails + 1)); fi
}
summary "checks' summaries and the issue count" "warn Ollama 2 models, last backup 1h 0m ago, 1 issue"
summary "the host's trouble comes first" "down unreachable: mac.example (or the unlock path) is down, 2 issues" '.host.reach.state = "unreachable" | .host.facts = null'
summary "no summaries: just the issue count" "warn 1 issue" '.checks |= map(del(.summary))'
summary "no summaries, no issues" "ok all ok" '.checks |= map(del(.summary)) | .checks |= .[:2]'
summary "a check's own issues replace its rows'" "down Ollama 2 models, last backup 1h 0m ago, 2 issues" '.checks[0].issues = [{level: "down", text: "x"}]'

# --- lib/config.jq and lib/migrate-v1.jq -------------------------------------
got=$(jq -sc -f "$L/config.jq" <<< '{"hosts": {"a": {"ssh": "a"}}, "sections": [{"id": "s", "title": "S", "checks": [{"type": "x"}]}], "menu": [{"title": "m1"}]}
{"hosts": {"b": {"ssh": "b"}}, "sections": [{"id": "s", "host": "b", "checks": [{"type": "y"}]}, {"id": "t", "checks": [{"type": "z"}]}], "menu": [{"title": "m2"}]}' \
  | jq -c '[(.hosts | keys), (.sections | map([.id, .title, .host, (.checks | map(.type))])), (.menu | map(.title))]')
want='[["a","b"],[["s","S","b",["x","y"]],["t",null,null,["z"]]],["m1","m2"]]'
[ "$got" = "$want" ] && echo "ok   config: conf.d files merge by host name and section id" || { echo "FAIL config merge"; echo "     want: $want"; echo "     got:  $got"; fails=$((fails + 1)); }

got=$(jq -c -f "$L/migrate-v1.jq" "$ROOT/tests/v1-config.json" \
  | jq -c '[(.hosts | keys), (.sections | map([.id, .host, (.checks | map(.type))])), .sections[1].cache_ttl, (.sections[1].checks[-1] | [.label, .grace_minutes]), .menu[0].run]')
want='[["runner-1","runner-2","studio"],[["runners",null,["gha-runners"]],["studio","studio",["ollama","doctor","time-machine","scheduled-job"]]],300,["com.example.nightly",45],["/usr/bin/ssh","-t","my-mac",".local/bin/rc-doctor"]]'
[ "$got" = "$want" ] && echo "ok   migrate: a v1 config" || { echo "FAIL migrate"; echo "     want: $want"; echo "     got:  $got"; fails=$((fails + 1)); }

[ $fails = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
