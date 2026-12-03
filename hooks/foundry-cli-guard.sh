#!/usr/bin/env bash
#
# foundry-cli-guard.sh
#
# PreToolUse hook that flags Foundry CLI commands missing --no-prompt,
# flags manual directory/file creation that should use the CLI, and
# reminds Claude to confirm resource names with the user before creating.
#
# Prevents common failures:
# 1. Running Foundry CLI commands without --no-prompt (causes Error: EOF)
# 2. Running foundry apps deploy without --change-type (causes 500 error)
# 3. Running ui extensions create without --sockets (interactive picker hangs)
# 4. Using mkdir/touch to create app structure (causes invalid manifests)
# 5. Creating resources without user confirmation of the name
# 6. Deleting an AI agent or knowledge base without user confirmation
#
# Receives JSON on stdin with hook_event_name and tool-specific fields.
# Outputs one JSON object with additionalContext (advisory nudge, not blocking)
# that joins every message the checks below collect.
#
# Environment variables:
#   FOUNDRY_SKIP_NAME_CONFIRM=1  Bypass name confirmation (for automated tests)
#
# Note: foundry-skill-router.sh also fires on `api-integrations create` for
# OpenAPI spec adaptation. Both hooks produce independent advisories.

set -euo pipefail

# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/host-output.sh"

INPUT=$(cat)

HOOK_EVENT=$(echo "$INPUT" | jq -r '.hook_event_name // empty')
case "$HOOK_EVENT" in
  preToolUse) HOOK_EVENT=PreToolUse ;;
esac

if [ "$HOOK_EVENT" != "PreToolUse" ]; then
  exit 0
fi

TOOL_NAME=$(echo "$INPUT" | jq -r '.tool_name // empty')

# Claude's shell tool is Bash. Cursor's is Shell.
if [ "$TOOL_NAME" != "Bash" ] && [ "$TOOL_NAME" != "Shell" ]; then
  exit 0
fi

COMMAND=$(echo "$INPUT" | jq -r '.tool_input.command // empty')

# Every check below needs one of these words, so skip the parsing for other commands.
case "$COMMAND" in
  *foundry*|*mkdir*|*manifest.yml*) ;;
  *) exit 0 ;;
esac

# The parts of COMMAND that actually invoke the Foundry CLI: heredoc bodies and
# quoted strings are blanked, the rest is split on ; & | ( ) ` and newlines, and
# only pieces whose first word is `foundry` are kept. Subcommand checks match
# against this, so `git commit -m "... foundry apps create ..."` doesn't trigger them.
FOUNDRY_CMDS=$(printf '%s' "$COMMAND" | jq -Rrs "$(cat <<'JQ'
gsub("<<-?[[:space:]]*[\"']?(?<w>[A-Za-z_][A-Za-z0-9_]*)[\"']?[^\n]*\n(?:[^\n]*\n)*?[[:space:]]*\\k<w>(?=[[:space:]]|\\)|$)"; "")
| gsub("\"(?:\\\\.|[^\"\\\\])*\""; "\"\"")
| gsub("'[^']*'"; "''")
| gsub("\\\\\n"; " ")
| [splits("[\n;&|()\\x60]+")
   | sub("^[[:space:]]*(?:[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*"; "")
   | select(test("^(?:[^[:space:]]*/)?foundry(?:[[:space:]]|$)"))]
| join("\n")
JQ
)")

# The same foundry pieces with their argument values intact, for reading --name,
# --sockets, and schema paths. Flag-presence checks use FOUNDRY_CMDS, so a quoted
# "--no-prompt" in a commit message can't satisfy a real foundry command.
FOUNDRY_RAW=$(printf '%s\n' "$COMMAND" | sed -e ':a' -e '/\\$/N; s/\\\n/ /; ta' |
  awk '{ gsub(/&&|\|\||;|\|/, "\n"); print }' |
  sed -E 's/^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*//' |
  grep -E '^([^[:space:]]*/)?foundry([[:space:]]|$)' || true)

# A --help or -h call only prints usage, so it never needs --no-prompt, --sockets,
# or any other flag the checks below look for.
HELP_RE='(^|[[:space:]])(-h|--help)([[:space:]]|$)'
FOUNDRY_CMDS=$(printf '%s\n' "$FOUNDRY_CMDS" | grep -vE "$HELP_RE" || true)
FOUNDRY_RAW=$(printf '%s\n' "$FOUNDRY_RAW" | grep -vE "$HELP_RE" || true)

# True when a Foundry invocation matching $1 lacks flag $2. Each line of
# FOUNDRY_CMDS is one invocation, so a flag on one command in a chain can't
# satisfy another.
missing_flag() {
  printf '%s\n' "$FOUNDRY_CMDS" | grep -E "$1" | grep -vqF -- "$2"
}

# The value of flag $2 on the first Foundry invocation matching $1, read from
# that invocation only, so a chained `profile activate --name prod` can't
# supply the name for a later `apps create`.
flag_value() {
  printf '%s\n' "$FOUNDRY_RAW" | grep -E "$1" | head -1 |
    grep -oE -- "$2(=|[[:space:]]+)(\"[^\"]*\"|'[^']*'|[^[:space:]]+)" | head -1 |
    sed -E "s/^$2(=|[[:space:]]+)//" | tr -d "\"'" || true
}

# Each check adds its message here; the end of the script emits them as one
# advisory, since hosts read a single JSON object per hook call.
ADVISORIES=()
add_advisory() {
  ADVISORIES+=("$1")
}

# Every Foundry CLI command needs --no-prompt except the five whose --help
# doesn't list it (CLI 2.1.3): apps list, apps list-deployments,
# ui extensions list-sockets, login, and version. Without it, a command that
# finds a value missing prompts and fails with Error: EOF.
NO_PROMPT_EXEMPT='foundry\s+(apps\s+(list|list-deployments)|ui\s+extensions\s+list-sockets|login|version)(\s|$)'
if printf '%s\n' "$FOUNDRY_CMDS" | grep -E 'foundry\s+[a-z]' | grep -vE "$NO_PROMPT_EXEMPT" | grep -vqF -- '--no-prompt'; then
  add_advisory "The command is missing --no-prompt. Foundry CLI commands run non-interactively in coding assistants, and one that needs a value it wasn't given will prompt and fail with Error: EOF. Add --no-prompt to every Foundry command except apps list, apps list-deployments, ui extensions list-sockets, login, and version. Example: foundry apps create --name \"app-name\" --no-prompt"
fi

# Check for foundry apps deploy without --change-type
# Omitting --change-type causes a 500 error (server-side panic) because the
# Foundry API requires a change_type field in deploy requests.
for DEPLOY_FLAG in --change-type --change-log; do
  if missing_flag 'foundry\s+apps\s+deploy\b' "$DEPLOY_FLAG"; then
    add_advisory "The command is missing ${DEPLOY_FLAG}. Foundry apps deploy requires --change-type and --change-log; without --change-type the API answers 500. Example: foundry apps deploy --change-type Patch --change-log \"description of changes\" --no-prompt"
    break
  fi
done

# Check for foundry knowledge-bases create without --files
# A knowledge base must ship at least one file. With --no-prompt the CLI rejects
# the command outright: "flag --files is required when --no-prompt flag is used".
if missing_flag 'foundry\s+(knowledge-bases|kb)\b.*\bcreate\b' '--files'; then
  add_advisory "The command is missing --files. A knowledge base must contain at least one file, and the CLI rejects knowledge-bases create with --no-prompt and no --files. Pass local paths or HTTP(S) URLs, comma-separated. Example: foundry knowledge-bases create --name \"Runbook Docs\" --description \"desc\" --files ./runbook.md,./iocs.csv --no-prompt"
fi

# Check for foundry agents create referencing knowledge bases — order matters.
# The agent create command validates KB references against the manifest and fails
# the whole command if the KB does not exist yet.
if echo "$FOUNDRY_CMDS" | grep -qE 'foundry\s+agents\b.*\bcreate\b'; then
  # --expose-agent-as-tool requires --input-schema: a calling agent needs the
  # callee's signature. Rejected before any files are written.
  if missing_flag 'foundry\s+agents\b.*\bcreate\b.*--expose-agent-as-tool' '--input-schema'; then
    add_advisory "--expose-agent-as-tool requires --input-schema. An agent callable by other agents must declare its input signature, and the CLI rejects the command outright: --input-schema is required when --expose-agent-as-tool is set. Add --input-format json --input-schema /path/to/input_schema.json, or drop the exposure flag."
  fi
  # Reminders, not rejections — the command still runs.
  AGENT_CMDS=$(printf '%s\n' "$FOUNDRY_CMDS" | grep -E 'foundry\s+agents\b.*\bcreate\b' || true)
  if printf '%s\n' "$AGENT_CMDS" | grep -qF -- '--knowledge-bases'; then
    add_advisory "Build order reminder: every name passed to --knowledge-bases must ALREADY exist in manifest.yml under ai.knowledge_bases, and must be the knowledge base name (not its id or path). Otherwise this fails with: agent \"X\" references knowledge base \"K\" which is not defined in the manifest. Run foundry knowledge-bases create first."
  fi
  if printf '%s\n' "$AGENT_CMDS" | grep -qF -- '--system-prompt'; then
    add_advisory "--system-prompt falls back to treating its value as inline prompt text when the path cannot be read, so verify agents/<path>/system_prompt.txt after creating."
  fi
  # The deploy backend reads only input_schema.json / output_schema.json from the
  # agent directory. CLIs newer than 2.1.1 rename the file on create; 2.1.1 and
  # earlier keep the source basename, which validates and then fails deploy.
  # Same advice for both.
  # Read flags from the agents create segment only, so a chained
  # `foundry functions create --input-schema ...` isn't mistaken for the agent's.
  AGENT_CMD=$(echo "$FOUNDRY_RAW" | grep -E 'foundry\s+agents\b.*\bcreate\b' | head -1 || true)
  for SCHEMA_FLAG in input output; do
    SCHEMA_VAL=$(echo "$AGENT_CMD" | grep -oE -- "--${SCHEMA_FLAG}-schema[= ]+(\"[^\"]*\"|'[^']*'|[^ ]+)" | head -1 | sed -E "s/^--${SCHEMA_FLAG}-schema[= ]+//" | tr -d "\"'" || true)
    # Empty or another flag means the value was left off; the CLI reports that itself.
    case "$SCHEMA_VAL" in ''|-*) continue ;; esac
    WANT="${SCHEMA_FLAG}_schema.json"
    case "$SCHEMA_VAL" in
      '{'*|'['*) GOT="an inline schema" ;;
      */) GOT="a directory" ;;
      *)
        SCHEMA_FILE="${SCHEMA_VAL%%[?#]*}"
        SCHEMA_FILE="${SCHEMA_FILE##*/}"
        [ "$SCHEMA_FILE" = "$WANT" ] && continue
        GOT="$SCHEMA_FILE"
        ;;
    esac
    add_advisory "--${SCHEMA_FLAG}-schema points at ${GOT}, but the deploy backend only reads agents/<path>/${WANT}. Save the schema as a local file named ${WANT} (download it first if it is a URL) and pass that path, so the agent deploys with any CLI version."
  done
fi

# Check for foundry ui extensions create without --sockets
# Omitting --sockets launches an interactive picker that hangs with Error: EOF.
if missing_flag 'foundry\s+ui\s+extensions\b.*\bcreate\b' '--sockets'; then
  add_advisory "The command is missing --sockets. Without it, the CLI launches an interactive socket picker that will hang with Error: EOF. Run \`foundry ui extensions list-sockets\` to see available sockets. Example: foundry ui extensions create --name \"my-ext\" --from-template React --sockets \"activity.detections.details\" --no-prompt"
fi
# Validate --sockets value against known valid socket IDs
SOCKET_VAL=$(flag_value 'foundry\s+ui\s+extensions\b.*\bcreate\b' '--sockets')
if [ -n "$SOCKET_VAL" ]; then
  VALID_SOCKETS="activity.detections.details identity.detections.details automated-leads.leads.details hosts.host.panel xdr.cases.panel xdr.cases.details ngsiem.workbench.details workflows.executions.execution.details"
  IFS=',' read -ra SOCKET_IDS <<< "$SOCKET_VAL"
  for socket in "${SOCKET_IDS[@]}"; do
    case " $VALID_SOCKETS " in
      *" $socket "*) ;;
      *) add_advisory "Invalid socket ID: \"${socket}\". Run \`foundry ui extensions list-sockets\` for available sockets. Known IDs: ${VALID_SOCKETS// /, }."
         break ;;
    esac
  done
fi

# Check for forbidden manual directory/file creation
FORBIDDEN_PATTERNS=(
  'mkdir[^;&|]*\b(api-integrations|workflows|functions|collections|ui|agents|knowledge-bases|knowledge_bases)\b'
  'touch.*manifest\.yml'
  'mkdir.*\bapp\b.*&&.*touch.*manifest'
  'echo.*>.*manifest\.yml'
  'cat.*>.*manifest\.yml'
)

for pattern in "${FORBIDDEN_PATTERNS[@]}"; do
  if echo "$COMMAND" | grep -qE "$pattern"; then
    add_advisory "Manual creation of Foundry app structure detected. Use the Foundry CLI instead — it generates manifest.yml with correct schema version, app ID, and auth context. Run: foundry apps create --name \"app-name\" --no-prompt"
    break
  fi
done

# Check for Foundry resource commands — remind Claude to confirm the target with the user.
# Covers creation (wrong name means a wasted deploy) and AI artifact deletion (removes
# the manifest entry and the directory, with no undo and no `edit` to fall back on).
# Only matches resource types (not profile create, which is local config).
# Handles: --name "val", --name 'val', --name val, --name=val, --name="val", --name='val'
# Skips when FOUNDRY_SKIP_NAME_CONFIRM=1 (automated testing).
if [ "${FOUNDRY_SKIP_NAME_CONFIRM:-}" != "1" ]; then
  RESOURCE_CREATE_RE='foundry\s+(apps|functions|collections|workflows|api-integrations|rtr-scripts|agents|knowledge-bases|kb)\b.*\bcreate\b|foundry\s+ui\s+(pages|extensions)\b.*\bcreate\b'
  RESOURCE_DELETE_RE='foundry\s+(agents|knowledge-bases|kb)\b.*\bdelete\b'
  if echo "$FOUNDRY_CMDS" | grep -qE "$RESOURCE_CREATE_RE|$RESOURCE_DELETE_RE"; then
    # Extract resource name from --name flag (multiple syntax forms)
    RESOURCE_NAME=$(flag_value "$RESOURCE_CREATE_RE|$RESOURCE_DELETE_RE" '--name')
    # Only fire if we extracted a real name (not empty, not a flag)
    if [ -n "$RESOURCE_NAME" ] && ! echo "$RESOURCE_NAME" | grep -qE '^-'; then
      if echo "$FOUNDRY_CMDS" | grep -qE "$RESOURCE_DELETE_RE"; then
        CONFIRM_MSG="STOP — Confirm the deletion with the user before running this. You are about to delete the Foundry AI artifact \"${RESOURCE_NAME}\", which removes its manifest entry AND its entire directory from disk. There is no undo and no \`edit\` command to fall back on. Ask the user to confirm first, unless they already explicitly asked to delete this exact artifact."
      else
        CONFIRM_MSG="STOP — Confirm the resource name with the user before creating. You are about to create a Foundry resource named \"${RESOURCE_NAME}\". Ask the user to confirm the name and description BEFORE running this command. If the user already explicitly confirmed this exact name in this conversation, proceed."
      fi
      add_advisory "$CONFIRM_MSG"
    fi
  fi
fi

# Emit everything collected as one advisory; the name confirmation comes last
# so its STOP is the final instruction.
if [ "${#ADVISORIES[@]}" -gt 0 ]; then
  JOINED=$(printf '%s\n\n' "${ADVISORIES[@]}")
  emit_advisory "PreToolUse" "${JOINED%$'\n\n'}"
fi
exit 0
