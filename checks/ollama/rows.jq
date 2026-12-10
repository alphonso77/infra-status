# ollama: $in (the check's input) and $o ({ok, models[], loaded[]} or {ok: false, error}) to rows.
include "common";
$in.config as $c
| ($c.name // "Ollama") as $name
| def tagged: if test(":") then . else . + ":latest" end;
  if $o.ok then
    ($o.models | length) as $n
    | [ ($c.keep_loaded // [])[] | tagged | select(. as $m | $o.loaded | index($m) | not) ] as $missing
    | {
        rows: [row($name; if ($missing | length) > 0 then "warn" else "ok" end;
                   plural($n; "model")
                   + (if ($o.loaded | length) > 0 then ", loaded now: \($o.loaded | join(", "))" else ", none loaded" end)
                   + (if ($missing | length) > 0 then "; should be loaded: \($missing | join(", "))" else "" end))],
        summary: "\($name) \(plural($n; "model"))"
      }
  else
    {rows: [row($name; "down"; "not answering at \($c.url)\(if $c.on_host == true then " on \($in.host.name)" else "" end)\(if $o.error then ": \($o.error)" else "" end)")],
     summary: "\($name) down"}
  end
