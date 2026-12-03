# Turns a version 1 config ({runners, studio}) into the current shape. Used by
# infra-status --migrate-config, which prints the result.
. as $v1
| ($v1.studio // null) as $s
| {
    hosts: (
      ((($v1.runners.hosts // []) | map({key: .name, value: ({ssh} + (if .wsl then {wsl} else {} end))})) | from_entries)
      + (if $s then {studio: ({ssh: $s.ssh} + (if $s.unlock_ssh then {unlock_ssh: $s.unlock_ssh} else {} end))} else {} end)),
    sections: [
      (if $v1.runners then
         {id: "runners", title: "Runners", checks: [{type: "gha-runners", repo: $v1.runners.repo,
           runners: [$v1.runners.hosts[] | {name, host: .name} + (if .dir then {dir} else {} end)]}]}
       else empty end),
      (if $s then
         {id: "studio", title: "Studio", host: "studio", cache_ttl: ($s.cache_ttl // 300), checks: [
           (if $s.ollama_url then {type: "ollama", url: $s.ollama_url} else empty end),
           {type: "doctor", name: "Remote Control", command: "\($s.rc_doctor // "~/.local/bin/rc-doctor") --json --no-fetch",
            rows: [{name: "Tunnel", groups: ["tunnel"]},
                   {name: "Remote Control", groups: ["remote-control", "install"], warn_groups: ["install"]}]},
           (if $s.tm_destination_id then
              {type: "time-machine", destination_id: $s.tm_destination_id}
              + (if $s.tm_volume then {volume: $s.tm_volume} else {} end)
              + (if $s.tm_warn_hours then {warn_hours: $s.tm_warn_hours} else {} end)
              + (if $s.tm_down_hours then {down_hours: $s.tm_down_hours} else {} end)
            else empty end),
           (($s.jobs // [])[] | {type: "scheduled-job"} + .
              + (if $s.job_grace_minutes then {grace_minutes: $s.job_grace_minutes} else {} end))
         ]}
       else empty end)
    ],
    menu: (if $s then [{title: "Run rc-doctor in Terminal",
                        run: ["/usr/bin/ssh", "-t", $s.ssh, (($s.rc_doctor // "~/.local/bin/rc-doctor") | sub("^~/"; ""))]}]
           else [] end)
  }
  + (if $s.tailscale_cli then {tailscale_cli: $s.tailscale_cli} else {} end)
