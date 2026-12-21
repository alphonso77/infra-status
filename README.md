# infra-status

One status screen and one menu-bar icon for the machines you look after at home: self-hosted GitHub Actions runners, a Mac that serves things to the rest of your network (Ollama, Time Machine backups, scheduled jobs), and whatever else you write a check for. Read-only everywhere; nothing is installed on the machines it watches.

<img src="docs/menu.svg" alt="The infra-status menu, drawn from the plugin for made-up machines: two runners with one job running, a Mac server with a failed nightly job, and shortcuts" width="600">

## Quickstart

On a Mac with [Homebrew](https://brew.sh). About ten minutes.

**1. Install what it needs.** `gh` is only for the runner check; sign it in with an account that can see your repo.

```sh
brew install jq gh
gh auth login
```

**2. Get the code**, somewhere it can stay: the menu bar plugin runs from this folder.

```sh
mkdir -p ~/code && cd ~/code
git clone https://github.com/alphonso77/infra-status
mkdir -p ~/.local/bin
ln -sf ~/code/infra-status/infra-status ~/.local/bin/infra-status
```

If `~/.local/bin` isn't on your `PATH` yet, add it: `echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc`, then open a new terminal.

**3. Make sure SSH works without a prompt** to each machine you'll watch. infra-status uses your SSH keys and `~/.ssh/config`, and never asks for a password. This should print nothing and ask nothing:

```sh
ssh -o BatchMode=yes runner-1.local true
```

If that fails with "Permission denied (publickey)", set up a key: `ssh-keygen -t ed25519` (once, on this Mac), then `ssh-copy-id runner-1.local`. If it fails with "Host key verification failed", run a plain `ssh runner-1.local` once and accept the host key.

**4. Write a config.** This one watches one self-hosted runner. The runner check expects the standard `actions-runner` install on Linux, natively or in WSL2, running as a systemd service:

```sh
mkdir -p ~/.config/infra-status
cat > ~/.config/infra-status/config.json <<'EOF'
{
  "hosts": { "runner-1": { "ssh": "runner-1.local" } },
  "sections": [
    { "id": "runners", "title": "Runners",
      "checks": [ { "type": "gha-runners", "repo": "your-account/your-repo",
                    "runners": [ { "name": "runner-1", "host": "runner-1" } ] } ] }
  ]
}
EOF
```

Replace `runner-1.local` with what you'd type after `ssh`, `your-account/your-repo` with your repo, and the runner's `name` with its name in the repo's Settings → Actions → Runners.

No runners? Start with Ollama instead; a section without a `host` checks from this Mac:

```json
{ "sections": [ { "id": "ollama", "title": "Ollama",
                  "checks": [ { "type": "ollama", "url": "http://localhost:11434" } ] } ] }
```

**5. Run it:**

```sh
infra-status
```

**6. Put it in the menu bar** with [SwiftBar](https://swiftbar.app). On first launch, SwiftBar asks for a plugin folder; pick or make one, then link the plugin into it:

```sh
brew install --cask swiftbar
open -a SwiftBar
```

Once you've picked the folder in SwiftBar's window, link the plugin into it:

```sh
ln -sf ~/code/infra-status/menubar/infra-status.30s.sh "$(defaults read com.ameba.SwiftBar PluginDirectory)/"
```

The icon appears within 30 seconds.

**Next:**
- [Checks](#checks) lists every check and its settings (Ollama, Time Machine, launchd and systemd jobs, a doctor command), and [config.example.json](config.example.json) has a fuller config.
- To update, `git -C ~/code/infra-status pull`.

## What it shows

The menu at the top of this page is the menu bar view. In the terminal, `infra-status` prints the same information. This example shows the issue it was built to explain: GitHub says a job is queued, but a runner already finished it.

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

The output is made of **sections**, each a list of **checks** on one **host**. The config says which. Each row has a state (ok, warn or down); the worst one sets the section's state, and the worst section sets the overall state.

## Checks

| Check | What it watches |
|---|---|
| [`gha-runners`](#gha-runners) | self-hosted GitHub Actions runners: GitHub's view next to each runner's own log |
| [`ollama`](#ollama) | Ollama: answering, its models, what's loaded, and what should stay loaded |
| [`time-machine`](#time-machine) | this Mac's backups to a Time Machine destination, and the volume on the server that holds it |
| [`scheduled-job`](#scheduled-job) | a launchd job (macOS) or systemd timer (Linux) on the host: did it run when it was due, and did its last run go well |
| [`doctor`](#doctor) | any health-check command that prints `[{group, level, text}]`, such as `rc-doctor --json` |

Add your own in `~/.config/infra-status/checks/`; see [checks/README.md](checks/README.md). A check is a folder with an executable that reads JSON and prints rows.

Every section with an SSH host also gets a **Reachable** row. When SSH fails, it works out why instead of just saying "down": this Mac's Tailscale is off (warn); the host booted but its own Tailscale is down, it's locked at the FileVault prompt after a restart (needs `unlock_ssh`, a second route that works then, such as through a subnet router), or it's unreachable (down). A Mac at the login window is down too. While the host isn't up, the checks that need it leave their rows out, rather than reporting one cause many times.

A connection that fails to connect is tried once more (after 2 seconds) before the host counts as down, since the first connection to an idle peer on a new network can take longer than the 8-second connect timeout while Tailscale finds a path. The unlock path is tried once, a refused key is never retried, and nothing is retried while this Mac's Tailscale is off. A host that stays in the same state logs once, not on every refresh, and its recovery is logged too.

Every change to a non-ok reach state, and every host that only answered on the retry, adds a line to `~/Library/Caches/infra-status/host-events.log` (time, host, state, this Mac's Tailscale state, the error), so a red row that cleared before you looked still leaves a trace. The log keeps its last 500 lines once it passes 100 KB. `INFRA_STATUS_LOG` moves it, and `INFRA_STATUS_RETRY_PAUSE` changes the pause before the retry.

### gha-runners

GitHub's view of each self-hosted runner next to the runner's own log, read over SSH, and the issues raised when they disagree.

That `Issues` line in the example is why this exists. GitHub's UI and API can show a job as queued for minutes after a runner has picked it up, or even finished it. From GitHub alone, that looks like a dead runner. From the runner's log, it's plainly fine.

From GitHub (`gh api`): each runner's online/offline and busy/idle state, and every unfinished job in queued or in-progress runs. From each runner, over SSH: the runner's systemd service state, the job it's running or the last one it finished, error bursts in its log in the last 15 minutes, and clock skew against this Mac.

It raises an issue when a runner is offline or missing in GitHub, unreachable over SSH, or its service isn't active; when GitHub and the runner disagree about busy/idle for more than 20 seconds; when GitHub shows a job queued, or in progress, that a runner is running or has already finished; when a job has been queued over a minute and no runner has it; and when a runner's clock is more than 5 seconds off.

Settings: `repo` (`owner/name`; repo-level runners only for now) and `runners`, a list of `{name, host, dir}`: `name` as GitHub shows it, `host` from `hosts`, and `dir` the runner folder (default: the first of `/home/*/actions-runner` and `/opt/actions-runner`). Runners are expected to be the standard `actions-runner` install on Linux, running as a systemd service, natively or inside WSL2. Needs `gh`, logged in with access to the repo.

### ollama

Asks Ollama, from this Mac, for its models (`/api/tags`) and what's loaded (`/api/ps`), which also proves this Mac can reach it. Down when it doesn't answer.

If Ollama listens only on its own host's localhost (the default, and the safer choice), set `on_host: true` and `url` to the address as that host sees it (`http://localhost:11434`): the check then asks from the section's host over SSH, which needs `bash`, `curl` and `base64` there.

Settings: `url`; optionally `on_host` (above) and `keep_loaded`, models that should always be loaded (warn when one isn't; a name without a tag means `:latest`). Ollama keeps a model loaded only after something has used it, so after a restart nothing is; [claude-remote-studio](https://github.com/alphonso77/claude-remote-studio)'s `ollama-warm` loads them at login.

### time-machine

This Mac's latest completed backup to one destination, read from the Time Machine settings (which list completed backups only): ok under `warn_hours` (24), warn after that, down after `down_hours` (72). A backup in progress is never stale. With `volume`, it also warns if that volume isn't mounted under `/Volumes` on the section's host. This row stays while the host is down, since the backups' age is this Mac's to report.

Settings: `destination_id` (from `tmutil destinationinfo`), `volume`, `warn_hours`, `down_hours`, `ack_hours`.

macOS lets only apps with Full Disk Access read the Time Machine settings. For the menu bar, give **SwiftBar** Full Disk Access (System Settings → Privacy & Security → Full Disk Access); for the command line, your terminal app. Without it, the row warns that it can't read them.

Its warning can be acknowledged for `ack_hours` (24), say while you're away from the network the destination is on: `infra-status --ack "Time Machine"`, or "Acknowledge for 24 hours" under the row in the menu. A new backup ends it sooner; once the backup is past `down_hours` it shows regardless. The "can't read" warning above can't be acknowledged.

### scheduled-job

One row per job, never worse than warn: warn when it missed its run (and whether the host was off then), exited non-zero or was killed, logged an error line in its last run, or isn't loaded at all (moved elsewhere? remove it from the config).

- **launchd** (macOS, the default): `label` (the launchd label) and `log` (its log file, or a glob: the newest match is read; may start with `~`). After a reboot, launchd reports exit 0 for a job that hasn't run yet, so a job's exit status only counts when its log shows a run since boot.
- **systemd** (Linux, `"scheduler": "systemd"`): `unit` (the service a timer starts, e.g. `backup@daily.service`) and optionally `timer` (default: the service's name with `.timer`). The last run, its end time, exit status and output come from the journal, so they hold across reboots; `log` reads a file instead for the output. System units are read without sudo, but the journal needs the `systemd-journal` or `adm` group. It also warns when the timer isn't active.

Both take optionally `at` (when it runs each day, `HH:MM`), `tz` (the zone `at` is in, e.g. `America/New_York`; default the host's), `name`, `run_marker` (a regex for the first line of each run in a log that runs append to), `error_pattern` (default `failed:|failed \(|[Ee]rror:`), `summary_pattern` (a regex for the line the row shows, the last one matching; without it, or when nothing matches, the run's last line; on a log that runs append to, set `run_marker` too, or a failed run can show an earlier run's summary) and `grace_minutes` (30: how long after `at` a missing run still counts as on its way).

```json
{ "type": "scheduled-job", "name": "nightly report", "scheduler": "systemd",
  "unit": "report@daily.service", "timer": "report-daily.timer", "at": "04:30", "tz": "America/New_York" }
```

A job's warning describes its last run, so it can stand for a day after the cause is fixed. Acknowledge it (`infra-status --ack "<row name>"`, or "Acknowledge until its next run" under the row in the menu) and the row shows as `ack` and stops counting toward the state. It comes back when the job runs again, or misses its next run, if that run warns too; `--unack "<row name>"` shows it again sooner. Acknowledgments are kept in `~/Library/Caches/infra-status/acks.json`.

### doctor

Runs a command on the host and turns its checks into rows. The command prints a JSON array of `{group, level, text}` (level `ok`, `fail` or `note`); a non-zero exit is fine. Each entry in `rows` is one row, made of the checks in its `groups`: ok when none fails ("N checks ok", plus the first note), down when one does, or warn if its group is in `warn_groups`. Groups no row lists are ignored, and a row whose groups had no checks is left out.

Settings: `command` (run by bash on the host; `~` is the home folder there), `rows` (`[{name, groups, warn_groups}]`), and `name` (the row that reports the command itself failing). For claude-remote-studio's rc-doctor:

```json
{ "type": "doctor", "name": "Remote Control", "command": "~/.local/bin/rc-doctor --json --no-fetch",
  "rows": [ { "name": "Tunnel", "groups": ["tunnel"] },
            { "name": "Remote Control", "groups": ["remote-control", "install"], "warn_groups": ["install"] } ] }
```

## Setup

The [Quickstart](#quickstart) covers installing. It needs `jq` and `ssh`, key-based SSH to each host, and whatever the checks you use need (`gh` for `gha-runners`). Nothing is installed on the hosts; probes are sent over SSH each time. All of a host's probes share one SSH connection (ControlMaster, with sockets in `/tmp/infra-status-<uid>/`), which stays open for 60 seconds after the last one so the next refresh reuses it.

### The config

See [config.example.json](config.example.json).

- `hosts`: each one is `{ssh}`, plus `wsl` (Windows hosts: the WSL distro to run in; probes go through `wsl.exe`, base64-encoded so cmd.exe can't mangle them) and `unlock_ssh` (see Reachable above); or `{local: true}` for this Mac. `ssh` is anything `ssh` accepts: a `~/.ssh/config` alias, `user@host`, an IP.
- `sections`: each one has an `id` (lowercase, for `--only`), a `title`, an optional `host`, an optional `cache_ttl` (seconds to reuse its last check under `--cached`, which `-w` and the menu bar use; 0 by default), and `checks`, each with a `type` and that check's settings. A check can name its own `host`; if that host isn't up, the section gets a "Reachable (host)" row for it. A check with `"cache": false` runs on every refresh even when the rest of its section is reused (`time-machine` does by default).
- `menu`: extra menu bar items, `{title, href}` or `{title, run: [program, args...], terminal}`. SwiftBar hands Terminal one command line, so a `~` in an argument would expand on this Mac; for a path on an SSH host, give it relative to the home folder there, as in `["/usr/bin/ssh", "-t", "my-mac", ".local/bin/rc-doctor"]`.
- `tailscale_cli`: this Mac's Tailscale CLI, for the Reachable row (default: the app's).

Files in `conf.d/*.json` next to the config are merged in after it, in name order: hosts by name, sections by `id` (their checks added to the section's), menu items appended. Keep a group of checks that may move together, say the jobs that will move to another host, in one file, and moving them is one edit.

Set `INFRA_STATUS_CONFIG` to use a config file somewhere else.

Coming from version 1 (top-level `runners` and `studio`)? `infra-status --migrate-config` prints it in this shape; check it, then replace the old file.

## Usage

```sh
infra-status                       # print once
infra-status -w                    # refresh every 10 seconds (-w 5 for every 5)
infra-status --oneline             # OK 2/2 online, 1 busy
infra-status --json                # the full status model
infra-status --only mac            # one section only
infra-status --cached              # reuse sections' last checks while fresh
infra-status --ack "nightly job"   # acknowledge a job's warning until its next run
```

Exit status is `0` ok, `1` warn, `2` down, `64` for a usage or setup error.

`--json` prints `{checked_at, state, summary, sections[], issues[], menu[]}`. Each section has `id`, `title`, `state`, `summary`, `rows[]` (`name`, `state`, `text`, and for rows that can be acknowledged `ack_id`, `ack_key` and `acknowledged`) and `issues[]` (`level`, `text`), plus what its checks add (`gha-runners` adds `repo`, `busy`, `runners[]` and `jobs[]`). The top-level `issues[]` collects every section's issues, each tagged with its `section`.

## Menu bar (macOS)

`menubar/infra-status.30s.sh` is a [SwiftBar](https://swiftbar.app) plugin. It refreshes every 30 seconds (the `.30s` in the name) and shows:

- in the menu bar: a check mark when all is well (plus "1 busy" while a job runs), an orange triangle with the issue count on a warning, a red stop sign when something is down
- in the menu: a block per section with one line per row (acknowledge a job's warning from the submenu under it), unfinished runner jobs (click to open the run), the issues, and shortcuts: GitHub Actions, a live `infra-status -w` in Terminal, `ssh` to each section's host, your `menu` items, "Refresh now" (which also clears the cached checks), and a link to this repo

Set it up as in step 6 of the [Quickstart](#quickstart). SwiftBar's "About" item for the plugin shows its description, author and a link to this repo.

The plugin finds `infra-status` by following its own symlink back to the checkout (set `INFRA_STATUS_BIN` to override), and adds `/opt/homebrew/bin`, `/usr/local/bin` and `~/.local/bin` to `PATH`, since menu-bar apps start with a minimal one. It should also work in [xbar](https://xbarapp.com), apart from the SF Symbol icons.

## Tests

`tests/model-test.sh` runs made-up GitHub and runner states through `checks/gha-runners/rows.jq`, and made-up sections through `lib/combine.jq`. `tests/checks-test.sh` runs made-up states through the other checks (a missed or failed job, just rebooted, a backup in progress, a model that should be loaded, a failing doctor group, and more), through `lib/section.jq` (locked, logged out, Tailscale off, acknowledgments) and through the config merge and migration. Both check the states and texts that come out. No network needed.

## Related

- [gha-wsl-runner](https://github.com/alphonso77/gha-wsl-runner): setting up the runners this watches.
- [claude-remote-studio](https://github.com/alphonso77/claude-remote-studio): a Mac server setup whose `rc-doctor --json` the `doctor` check reads, and whose `ollama-warm` keeps models loaded.

## License

MIT
