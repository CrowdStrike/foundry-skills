# CLI Diagnostics

When a Foundry CLI command fails with a short or unclear message, get more detail from the CLI before changing anything.

## `--verbose`

`--verbose` is the CLI's one global flag, and it adds detailed output to any command:

```bash
foundry apps deploy --change-type Patch --change-log "Fix the handler" --no-prompt --verbose
foundry rtr-scripts run --script-name check_host --hostname <host> --no-prompt --verbose
```

`foundry functions run` also has its own `--debug` flag for detailed function logs. The docs don't say whether it relates to `--verbose`.

## The CLI log file

The CLI also writes a log of each command to a file. `foundry logging configure` sets it up:

| Flag | Sets |
|------|------|
| `--enabled` | Turn file logging on |
| `--level` | `debug`, `info`, `warn`, or `error` |
| `--file-path` | Where the log is written |
| `--max-size-mb` | Largest log file, 1-1000 MB |
| `--max-age-days` | How long logs are kept, 1-365 days |
| `--debug` | Also print debug output to stdout and stderr |

```bash
foundry logging configure --enabled --level debug --no-prompt
```

The settings are saved under `logging:` in `~/.config/foundry/configuration.yml`. A CLI 2.1.3 configuration showed file logging enabled at `info`, written to `~/.config/foundry/logs/foundry.log`, with 10 MB files kept for 7 days. Check that section before assuming the defaults.

Each log line is a JSON record that includes the active profile, the cloud region, the CID, and the profile's API client ID. Remove those before you share a log outside your team, such as in a support case.
