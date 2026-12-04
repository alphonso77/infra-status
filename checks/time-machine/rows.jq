# time-machine: $in (the check's input), $tm ({readable, found, latest (ISO), running, mounted}) and $now to rows.
include "common";
$in.config as $c
| ($c.name // "Time Machine") as $name
| ($c.warn_hours // 24) as $warn_h | ($c.down_hours // 72) as $down_h
| (if $tm.latest then $now - ($tm.latest | fromdateiso8601) else null end) as $age
| (if $tm.readable == false then ["warn", "can't read this Mac's Time Machine settings: give the app running infra-status (SwiftBar, or your terminal) Full Disk Access"]
   elif $tm.found | not then ["warn", "destination \($c.destination_id) isn't in this Mac's Time Machine settings"]
   elif $tm.running then ["ok", "backing up now" + (if $age then "; last completed \($age | dur) ago" else "" end)]
   elif $age == null then ["down", "no completed backup to it yet"]
   elif $age > $down_h * 3600 then ["down", "last backup \($age | dur) ago (\($tm.latest | fromdateiso8601 | when($now)))"]
   elif $age > $warn_h * 3600 then ["warn", "last backup \($age | dur) ago (\($tm.latest | fromdateiso8601 | when($now)))"]
   else ["ok", "last backup \($age | dur) ago"] end) as [$level, $text]
| ($tm.mounted == false) as $unmounted
# A warning can be acknowledged for ack_hours (24), e.g. while away from the
# network the destination is on; a new backup ends it.
| {
    rows: [row($name; worst([$level, (if $unmounted then "warn" else empty end)]);
               $text + (if $unmounted then "; \($c.volume) isn't mounted on \($in.host.name)" else "" end))
           # The key names what warns: the backup's age level and an unmounted volume.
           # An unknown mount (the host unreachable) counts as mounted, so an
           # SSH hiccup doesn't end the acknowledgment, and a staleness warning
           # that starts later isn't hidden by one for the volume.
           # Unreadable settings can't be acknowledged: that would hide everything,
           # a backup past down_hours included, since nothing can be computed.
           + if $tm.readable == false then {} else {ack_key: "\($tm.latest // "none")/\($tm.found)/\($level)/\(if $unmounted then "unmounted" else "mounted" end)",
              ack_ttl: ((($c.ack_hours // 24) | tonumber? // 24) * 3600 | floor)} end],
    summary: ($text | sub(";.*"; ""))
  }
