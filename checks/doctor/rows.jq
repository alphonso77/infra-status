# doctor: the probe's output (the command's stdout, then "@@exit=N") and $in to rows.
include "common";
$in.config as $c
| ($c.name // "doctor") as $name
| (capture("@@exit=(?<n>[0-9]+)\\s*$").n // null) as $exit
| (sub("\n?@@exit=[0-9]+\\s*$"; "") | try fromjson catch null) as $checks
| if ($checks | type) != "array" then
    {rows: [row($name; "warn";
       if $exit == null then "\($c.command) didn't run on \($in.host.name)"
       elif $exit == "127" then "\($c.command | split(" ")[0]) wasn't found on \($in.host.name)"
       else "\($c.command) gave no JSON array (exit \($exit))" end)]}
  else
    {rows: [ $c.rows[] as $r
      | ($checks | map(select(.group as $g | $r.groups | index($g)))) as $mine
      | ($mine | map(select(.level == "fail"))) as $fails
      | if ($mine | length) == 0 then empty
        elif ($fails | length) > 0 then
          row($r.name;
              worst([$fails[] | .group as $g | if ($r.warn_groups // []) | index($g) then "warn" else "down" end]);
              $fails[0].text + (if ($fails | length) > 1 then " (+\($fails | length - 1) more)" else "" end))
        else
          row($r.name; "ok"; "\($mine | map(select(.level == "ok")) | length) checks ok"
                             + ($mine | map(select(.level == "note"))[0].text | if . then "; note: \(.)" else "" end))
        end ]}
  end
