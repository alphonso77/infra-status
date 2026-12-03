# Combines sections into the top-level status model.
# Input: an array of sections, each {id, title, state, summary, rows[], issues[], ...}.
# $now: epoch seconds. $menu: the config's menu items, passed through for the menu bar.
# Output: {checked_at, state, summary, sections[], issues[], menu[]}. The overall state
# is the worst section's; each issue keeps its level and text and gains the
# section it came from.

def rank: {"ok": 0, "warn": 1, "down": 2}[.] // 2;

{
  checked_at: ($now | todate),
  state: (if length == 0 then "ok" else max_by(.state | rank).state end),
  summary: (if length == 1 then .[0].summary else map("\(.title) \(.summary)") | join("; ") end),
  sections: .,
  issues: [ .[] | .id as $id | .issues[] | . + {section: $id} ],
  menu: ($menu // [])
}
