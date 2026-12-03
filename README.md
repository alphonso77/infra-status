# infra-status

One status screen and one menu-bar icon for the machines you look after at home: self-hosted GitHub Actions runners, and a Mac (a Mac Studio, here) that serves things to the rest of your network. Read-only everywhere; nothing is installed on the machines it watches.

It supersedes [gha-runner-status](https://github.com/alphonso77/gha-runner-status), whose runner checks it carries over unchanged.

```
infra-status  13:53:12   WARN

Runners  WARN  2/2 online, 0 busy, 1 issue  your-account/your-repo

runner-1  GitHub: online, idle   Runner: idle · last: ci Succeeded at 13:33:13, 19m ago
          service active/running · clock in sync · self-hosted,Linux,X64,wsl
runner-2  GitHub: online, idle   Runner: idle · last: ci Succeeded at 13:47:25, 5m ago
          service active/running · clock in sync · self-hosted,Linux,X64,native

  Jobs
  ci  run 1234567890  queued 8m  (runner-2 finished it: Succeeded)

Issues
  ! GitHub shows ci (run 1234567890) queued, but runner-2 finished it at 13:47:25 (Succeeded)
```

The output is made of sections. Each section has a state (ok, warn or down), and the worst one sets the overall state.

| Section | What it watches |
|---|---|
| Runners | self-hosted GitHub Actions runners: GitHub's view next to each runner's own log |
| Studio | a Mac server: whether it's reachable, logged in or locked; Ollama and its tunnel; a Claude Remote Control server; this Mac's Time Machine backups to it; its scheduled launchd jobs |

## Runners

GitHub's view of each self-hosted runner next to the runner's own log, read over SSH, and the issues raised when they disagree.

That `Issues` line in the example is why this exists. GitHub's UI and API can show a job as queued for minutes after a runner has picked it up, or even finished it. From GitHub alone, that looks like a dead runner. From the runner's log, it's plainly fine.

### What it checks

From GitHub (`gh api`): each runner's online/offline and busy/idle state, and every unfinished job in queued or in-progress runs.

From each runner, over SSH (read-only; nothing is installed on the runner):

- the runner's systemd service state
- the job it's running (name, run id, start time), or the last one it finished and the result
- error bursts in the runner log in the last 15 minutes
- clock skew against the machine running this script

Then it raises an issue when:

- a runner is offline or missing in GitHub, unreachable over SSH, or its service isn't active
- GitHub and the runner disagree about busy/idle for more than 20 seconds
- GitHub shows a job queued, or in progress, that a runner is running or has already finished
- a job has been queued over a minute and no runner has it
- a runner's clock is more than 5 seconds off

## Studio

A Mac that serves things to the rest of your network, set up with [claude-remote-studio](https://github.com/alphonso77/claude-remote-studio). One row per check:

```
Studio  WARN  Ollama 2 models, last backup 34m ago, 1 issue

Reachable        ok    up 24h 20m, me logged in
Ollama           ok    2 models, none loaded
Tunnel           ok    3 checks ok
Remote Control   ok    15 checks ok
Time Machine     ok    last backup 34m ago
nightly smoke    warn  exited 1 at 04:33: jira: Command failed: ...
```

| Row | ok when | warn / down |
|---|---|---|
| Reachable | `ssh` answers and someone is logged in at the console | When SSH fails, it works out why instead of blaming the Mac: this Mac's Tailscale is off (warn); the server booted but its own Tailscale is down, it's locked at the FileVault prompt after a restart, or it's unreachable (down). Logged out at the login window is down too, since everything below needs a login. In each of those cases the rows that need a logged-in server are left out. |
| Ollama | `ollama_url` answers `/api/tags`, asked from this Mac (which also proves this Mac can reach it); shows the model count and what's loaded | down |
| Tunnel | rc-doctor's `tunnel` checks pass | down. Left out if no tunnel is set up. |
| Remote Control | rc-doctor's `remote-control` and `install` checks pass | down for a `remote-control` failure; warn for an `install` one (say, the clone is behind). rc-doctor's Chrome checks are left out. |
| Time Machine | this Mac's latest completed backup to `tm_destination_id` is under `tm_warn_hours` (24) old | warn after 24 h, down after `tm_down_hours` (72); a backup in progress is never stale. Also warn if `tm_volume` isn't mounted on the server. |
| one per job | the launchd job ran when it was last due and its last run went well | warn (never down): missed its run, exited non-zero, or an error line in its last run's log (shown); not loaded at all (moved elsewhere? remove it from the config) |

How it works: one SSH round trip runs `lib/studio-probe.sh` on the server (read-only; it needs the `jq` that macOS 15 and later ship) and calls `rc-doctor --json --no-fetch` there. Ollama and Time Machine are checked from this Mac. After a reboot launchd reports exit 0 for a job that hasn't run yet, so a job's exit status only counts when its log shows a run since boot.

A job's warning describes its last run, so it can stand for a day after the cause is fixed. Acknowledge it (`infra-status --ack <label>`, or "Acknowledge until its next run" under the row in the menu) and the row shows as `ack` and stops counting toward the state. It comes back when the job runs again, or misses its next run, if that run warns too; `--unack <label>` shows it again sooner. Acknowledgments are kept in `~/Library/Caches/infra-status/acks.json`. Only job rows can be acknowledged; the live checks can't.

The network part is cached in `~/Library/Caches/infra-status/` for `cache_ttl` seconds (300): `-w` and the menu bar reuse it, a plain `infra-status` checks now, and the menu's "Refresh now" clears it.

## Setup

Needs `jq` and `ssh`. The Studio section needs key-based SSH to the server and rc-doctor from claude-remote-studio (with `--json`) installed there. The runners section also needs `gh` (logged in, with access to the repo) and key-based SSH login to each runner host. Runners are expected to be the standard `actions-runner` install on Linux, running as a systemd service, either native or inside WSL2 on Windows.

```sh
git clone https://github.com/alphonso77/infra-status
mkdir -p ~/.config/infra-status
cp infra-status/config.example.json ~/.config/infra-status/config.json
# edit it: your repo and runners
infra-status/infra-status

# optional: put it on your PATH
ln -s "$PWD/infra-status/infra-status" ~/.local/bin/infra-status
```

### config.json

```json
{
  "runners": {
    "repo": "your-account/your-private-repo",
    "hosts": [
      { "name": "runner-1", "ssh": "runner-1.local" },
      { "name": "runner-2", "ssh": "windows-box", "wsl": "Ubuntu-24.04" },
      { "name": "runner-3", "ssh": "runner-3", "dir": "/opt/actions-runner" }
    ]
  }
}
```

Each top-level key is a section; leave out any you don't need. In `runners`:

- `repo` is the repository the runners are registered to. Only repo-level runners are supported for now.
- `hosts[].name` is the runner's name as GitHub shows it.
- `hosts[].ssh` is anything `ssh` accepts: a host alias from `~/.ssh/config`, `user@host`, an IP.
- `hosts[].wsl` (Windows hosts only) is the WSL distro the runner lives in. The probe is sent through `wsl.exe`, base64-encoded so cmd.exe quoting can't mangle it.
- `hosts[].dir` (optional) is the runner directory. By default the probe uses the first of `/home/*/actions-runner` and `/opt/actions-runner`.

In `studio` (only `ssh` is required; leave out what you don't use, and its row goes away):

- `ssh`: the server's SSH host. `unlock_ssh`: a second route to it that still works when the server's own Tailscale isn't running (for example through a subnet router), used to tell "locked after a restart" from "down".
- `ollama_url`: Ollama's address as seen from this Mac.
- `tm_destination_id`: the backup destination's ID from `tmutil destinationinfo`. `tm_volume`: its volume name on the server. `tm_warn_hours` (24) and `tm_down_hours` (72).
- `jobs[]`: the server's launchd jobs to watch. `label` is the launchd label; `at` is when it runs each day (`HH:MM`, server time); `log` is its log file or a glob (the newest match is read); `run_marker` (optional) is a regex for the line that starts each run in a log that runs append to; `error_pattern` (optional, default `failed:|failed \(|[Ee]rror:`) finds the error line to show. `job_grace_minutes` (30): how long after `at` a missing run still counts as on its way.
- `rc_doctor` (`~/.local/bin/rc-doctor`), `tailscale_cli` (the Tailscale app's CLI on this Mac), `cache_ttl` (300).

Set `INFRA_STATUS_CONFIG` to use a config file somewhere else.

Coming from gha-runner-status? Your old config converts with:

```sh
jq '{runners: {repo, hosts: .runners}}' ~/.config/runner-status/config.json > ~/.config/infra-status/config.json
```

## Usage

```sh
infra-status                  # print once
infra-status -w               # refresh every 10 seconds (-w 5 for every 5)
infra-status --oneline        # OK 2/2 online, 1 busy
infra-status --json           # the full status model
infra-status --only studio    # one section only
infra-status --cached         # reuse the Studio's last check if it's fresh
```

Exit status is `0` ok, `1` warn, `2` down, `64` for a usage or setup error.

`--json` prints `{checked_at, state, summary, sections[], issues[]}`. Each section has `id`, `title`, `state`, `summary`, `rows[]` (`name`, `state`, `text`) and `issues[]` (`level`, `text`); the runners section also has `repo`, `busy`, `runners[]` and `jobs[]`. The top-level `issues[]` collects every section's issues, each tagged with its `section`.

## Menu bar (macOS)

`menubar/infra-status.30s.sh` is a [SwiftBar](https://swiftbar.app) plugin. It refreshes every 30 seconds (the `.30s` in the name) and shows:

- in the menu bar: a check mark when all is well (plus "1 busy" while a job runs), an orange triangle with the issue count on a warning, a red stop sign when something is down
- in the menu: a block per section with one line per runner or check, unfinished jobs (click to open the run), the issues, and shortcuts to GitHub Actions, a live `infra-status -w` in Terminal, `ssh` to the server and its `rc-doctor` in Terminal, and a manual refresh (which also clears the cached Studio check)

Set it up:

```sh
brew install --cask swiftbar      # first launch asks you to pick a plugin folder
ln -s "$PWD/infra-status/menubar/infra-status.30s.sh" "<your SwiftBar plugin folder>/"
```

The plugin finds `infra-status` by following its own symlink back to the checkout (set `INFRA_STATUS_BIN` to override), and adds `/opt/homebrew/bin`, `/usr/local/bin` and `~/.local/bin` to `PATH`, since menu-bar apps start with a minimal one. It should also work in [xbar](https://xbarapp.com), apart from the SF Symbol icons.

## Tests

`tests/model-test.sh` runs made-up GitHub and runner states through `lib/runners.jq`, and made-up sections through `lib/combine.jq`; `tests/studio-test.sh` runs made-up Studio states (locked, logged out, Tailscale off, backup in progress, a missed or failed job, just rebooted, and more) through `lib/studio.jq`. Both check the states and texts that come out. No network needed.

## Related

- [gha-wsl-runner](https://github.com/alphonso77/gha-wsl-runner): setting up the runners this watches.
- [claude-remote-studio](https://github.com/alphonso77/claude-remote-studio): the Mac setup the Studio section watches, through its `rc-doctor`.

## License

MIT
