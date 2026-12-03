# Merges config files into one config. Input: an array of objects,
# config.json first, then conf.d/*.json in name order.
#   hosts     merged by name (a later file's entry replaces an earlier one's)
#   sections  merged by id: a later file's checks are added after the earlier
#             ones', and its other keys (title, host, cache_ttl) win
#   menu      appended
#   anything else: the later file wins
reduce .[] as $f ({hosts: {}, sections: [], menu: []};
  .hosts += ($f.hosts // {})
  | .menu += ($f.menu // [])
  | reduce ($f.sections // [])[] as $s (.;
      if any(.sections[]; .id == $s.id) then
        .sections |= map(if .id == $s.id then . + ($s | del(.checks)) + {checks: ((.checks // []) + ($s.checks // []))} else . end)
      else .sections += [$s] end)
  | . + ($f | del(.hosts, .sections, .menu)))
