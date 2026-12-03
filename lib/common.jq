# Shared jq helpers. Load with: jq -L "$INFRA_STATUS_LIB" 'include "common"; ...'
# (or `include "common";` at the top of a -f file).

def rank: {"ok": 0, "warn": 1, "down": 2}[.] // 2;
# The worst of a list of states; an empty list is ok.
def worst($levels): if any($levels[]; . == "down") then "down" elif any($levels[]; . == "warn") then "warn" else "ok" end;
def row($name; $state; $text): {name: $name, state: $state, text: $text};
def plural($n; $word): "\($n) \($word)\(if $n == 1 then "" else "s" end)";
def clip: if length > 120 then .[:119] + "…" else . end;
# Seconds as a short duration: 45s, 12m, 3h 5m, 4d.
def dur: if . == null then "?"
  elif . < 60 then "\(. | floor)s"
  elif . < 3600 then "\(. / 60 | floor)m"
  elif . < 172800 then "\(. / 3600 | floor)h \(. % 3600 / 60 | floor)m"
  else "\(. / 86400 | floor)d" end;
def hhmm: strflocaltime("%H:%M");
# An epoch time, as HH:MM if within the last 20 hours, else with the weekday.
def when($now): if $now - . < 72000 then hhmm else strflocaltime("%a %H:%M") end;
# key=value lines (what probes print, so hosts need no jq) to an object of strings.
def kv: split("\n") | map(capture("^(?<key>[a-z_0-9]+)=(?<value>.*)$")) | from_entries;
def num: if . == null or . == "" then null else tonumber? // null end;
# Given a host state (lib/host.sh's host_state): can checks run on it? Reached,
# probed, and on macOS someone logged in (at the login window, console_user is root).
def host_up: .reach.state == "ok" and .facts != null and ((.facts.os == "Darwin" and .facts.console_user == "root") | not);
