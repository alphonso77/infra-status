# Checks

A check is a folder holding an executable called `check`. infra-status looks
for `<type>/check` in `~/.config/infra-status/checks/` (next to your config)
first, then here, so you can add your own types, or replace a built-in one,
without changing this repo.

## What a check gets

On stdin, one JSON object:

```json
{
  "config":  { "type": "my-check", "...": "the check's entry from the config, as written" },
  "host":    { "name": "my-mac", "ssh": "my-mac", "up": true,
               "reach": { "state": "ok", "detail": null },
               "facts": { "now": 1800000000, "boot": 1799740800, "os": "Darwin", "console_user": "me" } },
  "section": "mac"
}
```

`host` is the check's `host` setting, else its section's, or `null` when
neither has one. `host.up` is false when the host couldn't be reached, or a Mac
is at the login window. The section's "Reachable" row already reports that, so
most checks that need the host print `{"rows": []}` then.

In the environment: `INFRA_STATUS_LIB` (this repo's `lib/`) and
`INFRA_STATUS_HOSTS` (the config's hosts). Source `$INFRA_STATUS_LIB/host.sh`
for `on_host <host> <script file> [NAME=value ...]`, which runs a bash script on
a host (over SSH, inside WSL, or locally) with those variables set, and prints
what it prints. Keep scripts that run on hosts to plain bash 3.2 and standard
tools: macOS's bash is 3.2, and a host needn't have jq. Print `key=value` lines
and parse them on this Mac (`include "common"; kv` in jq, with `-L "$INFRA_STATUS_LIB"`).

## What a check prints

On stdout, one JSON object:

```json
{
  "rows":    [ { "name": "Ollama", "state": "ok", "text": "2 models, none loaded" } ],
  "summary": "Ollama 2 models",
  "issues":  [ { "level": "warn", "text": "..." } ],
  "extra":   { }
}
```

- `rows` (required): one line each on the screen and in the menu. `state` is
  `ok`, `warn` or `down`. A row with an `ack_key` (a string naming the result
  it shows, such as the run it describes) can be acknowledged while it warns:
  it then shows as ok until a later refresh gives a different `ack_key`. Add
  `ack_ttl` (seconds) to make an acknowledgment lapse after that long as well.
- `summary` (optional): a few words for the section's header line.
- `issues` (optional): what goes in the Issues list. Without it, each row
  that isn't ok becomes an issue.
- `extra` (optional): fields added to the section in `--json`, for views that
  need more than rows (gha-runners puts its runners and jobs there).

If the check exits without printing that object, its row becomes `down` with
the first line of its stderr, so a broken check is never silent. So does a row
whose state isn't ok, warn or down.

A section with a `cache_ttl` reuses its checks' last output for that long. A
check that is cheap and local, and should run on every refresh anyway, ships an
empty-or-not file called `no-cache` next to `check` (a user can also set
`"cache": false` or `true` on the entry). Exit 64 with
a message on stderr for a setting that's missing or wrong.

The built-in checks are examples to start from. `ollama` is the simplest:
it doesn't use the host at all.
