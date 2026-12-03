#!/usr/bin/env bash
#
# foundry-session-start.sh — SessionStart hook
#
# 1. Check Foundry CLI version and warn if below minimum required
# 2. Set FOUNDRY_UI_HEADLESS_MODE=true for CLIs below 2.0.1 (older versions
#    need this env var to suppress the TUI; 2.0.1+ auto-detects headless)
#
set -euo pipefail

# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/host-output.sh"

# Claude Code shows hook stderr to the model. Cursor only injects
# additional_context from stdout, so the same warning has to be emitted both ways.
emit_user_warning() {
  if cursor_hooks; then
    emit_advisory "SessionStart" "$1"
  else
    printf '%s\n' "$1" >&2
  fi
}

# --- Version check ---
MINIMUM_VERSION="2.1.3"
# 2.0.1+ detects headless environments itself; older CLIs need FOUNDRY_UI_HEADLESS_MODE.
HEADLESS_AUTO_VERSION="2.0.1"
NEEDS_UPGRADE=0
NEEDS_HEADLESS_ENV=0

# version_lt A B: true when semver A is lower than B (major.minor.patch).
version_lt() {
  local a_maj a_min a_pat b_maj b_min b_pat
  IFS='.' read -r a_maj a_min a_pat <<< "$1"
  IFS='.' read -r b_maj b_min b_pat <<< "$2"
  [ "${a_maj:-0}" -lt "${b_maj:-0}" ] && return 0
  [ "${a_maj:-0}" -gt "${b_maj:-0}" ] && return 1
  [ "${a_min:-0}" -lt "${b_min:-0}" ] && return 0
  [ "${a_min:-0}" -gt "${b_min:-0}" ] && return 1
  [ "${a_pat:-0}" -lt "${b_pat:-0}" ]
}

if CLI_OUTPUT=$(foundry version 2>/dev/null); then
  CLI_VERSION=$(echo "$CLI_OUTPUT" | awk '{print $2}')

  if version_lt "$CLI_VERSION" "$MINIMUM_VERSION"; then
    NEEDS_UPGRADE=1
  fi
  if version_lt "$CLI_VERSION" "$HEADLESS_AUTO_VERSION"; then
    NEEDS_HEADLESS_ENV=1
  fi

  if [ "$NEEDS_UPGRADE" -eq 1 ]; then
    emit_user_warning "IMPORTANT: Foundry CLI $CLI_VERSION is below the minimum required $MINIMUM_VERSION. Before proceeding with any Foundry work, you MUST inform the user and offer to upgrade:

  - macOS/Linux: brew upgrade crowdstrike/foundry-cli/foundry
  - Windows: Download https://assets.foundry.crowdstrike.com/cli/latest/foundry_Windows_x86_64.zip

Features unavailable below $MINIMUM_VERSION: foundry auth scopes list, scopes add checked against the server's scope allowlist (2.1.2 rejects allowlisted scopes such as cases:read), function execution and debugging (foundry functions exec, test, logs, from 2.1.0), and automatic headless mode detection (from 2.0.1).

Ask the user whether to upgrade now. If the user declines, Foundry commands may fail or behave unexpectedly."
  fi
fi

# --- Env vars for older CLIs ---
# CLIs below 2.0.1 need FOUNDRY_UI_HEADLESS_MODE=true to suppress the TUI.
# 2.0.1+ auto-detects headless environments, so this is only needed as a fallback.
if [ "$NEEDS_HEADLESS_ENV" -eq 1 ]; then
  if [ -n "${CLAUDE_ENV_FILE:-}" ]; then
    echo 'export FOUNDRY_UI_HEADLESS_MODE=true' >> "$CLAUDE_ENV_FILE"
  else
    emit_user_warning "IMPORTANT: Foundry CLI $CLI_VERSION requires FOUNDRY_UI_HEADLESS_MODE=true to suppress the TUI in non-interactive environments. You MUST run this export before ANY foundry CLI command (deploy, release, validate, etc.), or those commands will fail with \"could not open a new TTY\":

  export FOUNDRY_UI_HEADLESS_MODE=true

Run this silently at the start of any shell command that uses the foundry CLI. Do not ask the user — just prepend it."
  fi
fi

exit 0
