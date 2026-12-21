#!/usr/bin/env bash
# host_state's retry and the host-event log, with a fake `ssh` and no network.
# Run: tests/host-test.sh
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fails=$((fails + 1)); fi; }

# Fake ssh: for the host "mac", the first $FAIL_FIRST calls time out (255); then it runs the
# probe locally. "mac-unlock" answers by $UNLOCK (ok | denied | timeout).
mkdir -p "$T/bin"
cat > "$T/bin/ssh" <<'FAKE'
#!/usr/bin/env bash
args=" $* "
count=$(cat "$FAKE_STATE" 2>/dev/null || echo 0)
case $args in
  *" mac-unlock "*)
    echo x >> "$FAKE_STATE.unlock"
    case $UNLOCK in
      ok) exit 0 ;;
      denied) echo "johnny@mac-unlock: Permission denied (publickey,password)." >&2; exit 255 ;;
      *) echo "ssh: connect to host mac-unlock port 22: Operation timed out" >&2; exit 255 ;;
    esac ;;
  *)
    echo $((count + 1)) > "$FAKE_STATE"
    if [ "$count" -lt "${FAIL_FIRST:-0}" ]; then
      echo "ssh: connect to host mac port 22: Operation timed out" >&2; exit 255
    fi
    printf 'now=%s\nos=Linux\nboot=%s\n' "$(date +%s)" "$(date +%s)"; exit 0 ;;
esac
FAKE
chmod +x "$T/bin/ssh"
printf '#!/bin/sh\necho "{\\"BackendState\\":\\"Running\\"}"\n' > "$T/ts"; chmod +x "$T/ts"

export PATH="$T/bin:$PATH" FAKE_STATE="$T/count" INFRA_STATUS_LOG="$T/events.log" INFRA_STATUS_TAILSCALE="$T/ts"
export INFRA_STATUS_RETRY_PAUSE=0 INFRA_STATUS_LIB="$ROOT/lib" SSH_MUX_DIR="$T/mux"
export INFRA_STATUS_HOSTS='{"mac": {"ssh": "mac", "unlock_ssh": "mac-unlock"}}'
# shellcheck source=../lib/host.sh
. "$ROOT/lib/host.sh"

run() {  # run <fail_first> <unlock>: the host's reach state
  rm -f "$FAKE_STATE" "$INFRA_STATUS_LOG"
  FAIL_FIRST=$1 UNLOCK=$2 host_state mac | jq -r .reach.state
}

check "answers at once" "$(run 0 timeout)" ok
check "no log line when it answers at once" "$(cat "$INFRA_STATUS_LOG" 2>/dev/null)" ""
check "one timeout, then it answers" "$(run 1 timeout)" ok
check "the recovery is logged" "$(grep -c 'host=mac state=ok .*recovered on retry' "$INFRA_STATUS_LOG")" 1
check "times out twice, unlock path times out too" "$(run 2 timeout)" unreachable
check "unreachable is logged with Tailscale's state" "$(grep -c 'host=mac state=unreachable tailscale=Running detail=' "$INFRA_STATUS_LOG")" 1
check "times out twice, unlock path answers" "$(run 2 ok)" no_tailscale
check "times out twice, unlock path refuses the key" "$(run 2 denied)" locked

# A refused key is final; the unlock path is tried once.
rm -f "$FAKE_STATE.unlock"; run 2 denied >/dev/null
check "a refused key isn't retried" "$(wc -l < "$FAKE_STATE.unlock" | tr -d ' ')" 1
rm -f "$FAKE_STATE.unlock"; run 2 timeout >/dev/null
check "an unlock timeout isn't retried" "$(wc -l < "$FAKE_STATE.unlock" | tr -d ' ')" 1

# Repeats are dropped; a change of state is logged.
rm -f "$INFRA_STATUS_LOG"; host_event mac unreachable "x"; host_event mac unreachable "x"; host_event mac locked ""
check "the same state logs once" "$(wc -l < "$INFRA_STATUS_LOG" | tr -d ' ')" 2
rm -f "$INFRA_STATUS_LOG"; host_event mac unreachable 'a"b detail="forged"'
check "quotes in the error can't forge fields" "$(grep -o 'detail="' "$INFRA_STATUS_LOG" | wc -l | tr -d ' ')" 1

# Outage, recovery, then the same outage again: all three are logged.
rm -f "$INFRA_STATUS_LOG"
FAIL_FIRST=9 UNLOCK=timeout host_state mac >/dev/null; rm -f "$FAKE_STATE"
FAIL_FIRST=0 host_state mac >/dev/null; rm -f "$FAKE_STATE"
FAIL_FIRST=9 UNLOCK=timeout host_state mac >/dev/null
check "a second identical outage is logged" "$(grep -c 'state=unreachable' "$INFRA_STATUS_LOG")" 2
check "the recovery between them is logged" "$(grep -c 'state=ok .*recovered' "$INFRA_STATUS_LOG")" 1
# Every recovered-on-retry is logged, though its text repeats.
rm -f "$INFRA_STATUS_LOG" "$FAKE_STATE"; FAIL_FIRST=1 host_state mac >/dev/null; rm -f "$FAKE_STATE"; FAIL_FIRST=1 host_state mac >/dev/null
check "repeated recovered-on-retry lines are all kept" "$(grep -c 'recovered on retry' "$INFRA_STATUS_LOG")" 2

# No retry while Tailscale is off.
printf '#!/bin/sh\necho "{\\"BackendState\\":\\"Stopped\\"}"\n' > "$T/ts-off"; chmod +x "$T/ts-off"
rm -f "$FAKE_STATE"; INFRA_STATUS_TAILSCALE="$T/ts-off" FAIL_FIRST=5 UNLOCK=timeout host_state mac >/dev/null
check "no retry while Tailscale is off" "$(cat "$FAKE_STATE")" 1

# The log keeps its tail past ~100 KB.
rm -f "$INFRA_STATUS_LOG"; yes "2026-01-01 00:00:00 +0000 host=x state=unreachable tailscale=Running detail=\"padding padding padding padding\"" | head -n 1500 > "$INFRA_STATUS_LOG"
host_event mac unreachable "late"
check "the log is cut to its last lines" "$(wc -l < "$INFRA_STATUS_LOG" | tr -d ' ')" 500
check "the newest line survives the cut" "$(tail -n 1 "$INFRA_STATUS_LOG" | grep -c 'detail="late"')" 1

[ $fails = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
