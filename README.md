# infra-status

One status screen and one menu-bar icon for the machines you look after at home: self-hosted GitHub Actions runners and, next, a Mac Studio that serves things to the rest of your network. Read-only everywhere; nothing is installed on the machines it watches.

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

| Section | Status |
|---|---|
| Runners | done |
| Studio: whether it's reachable, logged in or locked; Ollama and its tunnel; a Remote Control server; Time Machine backups to it; its scheduled jobs | in progress |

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

## Setup

Needs `jq` and `ssh`. The runners section also needs `gh` (logged in, with access to the repo) and key-based SSH login to each runner host. Runners are expected to be the standard `actions-runner` install on Linux, running as a systemd service, either native or inside WSL2 on Windows.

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
infra-status --only runners   # one section only
```

Exit status is `0` ok, `1` warn, `2` down, `64` for a usage or setup error.

`--json` prints `{checked_at, state, summary, sections[], issues[]}`. Each section has `id`, `title`, `state`, `summary`, `rows[]` (`name`, `state`, `text`) and `issues[]` (`level`, `text`); the runners section also has `repo`, `busy`, `runners[]` and `jobs[]`. The top-level `issues[]` collects every section's issues, each tagged with its `section`.

## Menu bar (macOS)

`menubar/infra-status.30s.sh` is a [SwiftBar](https://swiftbar.app) plugin. It refreshes every 30 seconds (the `.30s` in the name) and shows:

- in the menu bar: a check mark when all is well (plus "1 busy" while a job runs), an orange triangle with the issue count on a warning, a red stop sign when something is down
- in the menu: a block per section with one line per runner or check, unfinished jobs (click to open the run), the issues, and shortcuts to GitHub Actions, a live `infra-status -w` in Terminal, and a manual refresh

Set it up:

```sh
brew install --cask swiftbar      # first launch asks you to pick a plugin folder
ln -s "$PWD/infra-status/menubar/infra-status.30s.sh" "<your SwiftBar plugin folder>/"
```

The plugin finds `infra-status` by following its own symlink back to the checkout (set `INFRA_STATUS_BIN` to override), and adds `/opt/homebrew/bin`, `/usr/local/bin` and `~/.local/bin` to `PATH`, since menu-bar apps start with a minimal one. It should also work in [xbar](https://xbarapp.com), apart from the SF Symbol icons.

## Tests

`tests/model-test.sh` runs made-up GitHub and runner states through `lib/runners.jq`, and made-up sections through `lib/combine.jq`, and checks the issues and states that come out. No network needed.

## Related

- [gha-wsl-runner](https://github.com/alphonso77/gha-wsl-runner): setting up the runners this watches.
- [claude-remote-studio](https://github.com/alphonso77/claude-remote-studio): the Mac Studio setup the Studio section will watch, through its `rc-doctor`.

## License

MIT
