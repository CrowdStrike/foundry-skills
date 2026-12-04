# CLAUDE.md

@AGENTS.md

The rest of this file covers what only applies to Claude Code.

## Plugin hooks

The plugin's hooks run automatically:

- **SessionStart**: `foundry-session-start.sh` checks the Foundry CLI version, and `foundry-bootstrap.sh` builds the plugin's Python venv at `~/.cache/claude-code-foundry/venv`
- **UserPromptSubmit**: `foundry-skill-router.sh` routes the prompt to the matching skill
- **PreToolUse**: `foundry-skill-router.sh` adapts the OpenAPI spec passed to `foundry api-integrations create --spec`, and blocks a spec it can't fix
- **PreToolUse (Bash)**: `foundry-cli-guard.sh` adds advisory context when a Foundry CLI command is missing a required flag such as `--no-prompt`, or when app structure is being created by hand
- **PreToolUse (Skill)**: `superpowers-foundry-bridge.sh` advises switching from `superpowers:brainstorming` to the Foundry development workflow skill when the task is Foundry app work

The CLI guard is advisory: it adds context to the tool call but doesn't block or rewrite the command, so the command still runs as written. Get the flags right before running.
