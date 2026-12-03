# time-machine: $in (the check's input), $tm ({found, latest (ISO), running, mounted}) and $now to rows.
include "common";
$in.config as $c
| ($c.name // "Time Machine") as $name
| ($c.warn_hours // 24) as $warn_h | ($c.down_hours // 72) as $down_h
| (if $tm.latest then $now - ($tm.latest | fromdateiso8601) else null end) as $age
| (if $tm.found | not then ["warn", "destination \($c.destination_id) isn't in this Mac's Time Machine settings"]
   elif $tm.running then ["ok", "backing up now" + (if $age then "; last completed \($age | dur) ago" else "" end)]
   elif $age == null then ["down", "no completed backup to it yet"]
   elif $age > $down_h * 3600 then ["down", "last backup \($age | dur) ago (\($tm.latest | fromdateiso8601 | when($now)))"]
   elif $age > $warn_h * 3600 then ["warn", "last backup \($age | dur) ago (\($tm.latest | fromdateiso8601 | when($now)))"]
   else ["ok", "last backup \($age | dur) ago"] end) as [$level, $text]
| ($tm.mounted == false) as $unmounted
| {
    rows: [row($name; worst([$level, (if $unmounted then "warn" else empty end)]);
               $text + (if $unmounted then "; \($c.volume) isn't mounted on \($in.host.name)" else "" end))],
    summary: ($text | sub(";.*"; ""))
  }
