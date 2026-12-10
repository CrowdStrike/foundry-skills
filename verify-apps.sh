#!/usr/bin/env bash
#
# verify-apps.sh — Verify that Foundry apps created by test-skill.sh actually work.
#
# Phase 1 (unattended): Discovery, spec analysis, release
# Phase 2 (interactive): Browser-based install → verify UI → workflow → uninstall
#
# Prerequisites:
#   - test-skill.sh has run successfully (apps exist in /tmp/foundry-skill-test/)
#   - Foundry CLI authenticated (`foundry login`)
#   - For Phase 2: Chrome open to Falcon console, Okta credentials set
#
# Environment variables:
#   OKTA_DOMAIN    — Okta domain (e.g. integrator-6849440.okta.com)
#   OKTA_API_KEY   — Okta API key
#   OKTA_INSTANCE  — Instance name (default: Okta)
#   FALCON_URL     — Falcon console URL (default: https://falcon.us-2.crowdstrike.com)
#   SKIP_RELEASE   — Set to 1 to skip release step
#   SKIP_BROWSER   — Set to 1 to run only Phase 1
#   VERIFY_MODEL   — Model driving Phase 2 browser verification (default: opus, the latest Opus alias; set to sonnet to test with a weaker model)
#
set -euo pipefail

# ── Colors ──────────────────────────────────────────────────────
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
CYAN='\033[0;36m'
BOLD='\033[1m'
RESET='\033[0m'

# ── Defaults ────────────────────────────────────────────────────
BASE_DIR="/tmp/foundry-skill-test"
OKTA_INSTANCE="${OKTA_INSTANCE:-Okta}"
FALCON_URL="${FALCON_URL:-https://falcon.us-2.crowdstrike.com}"
SKIP_RELEASE="${SKIP_RELEASE:-0}"
SKIP_BROWSER="${SKIP_BROWSER:-0}"

# ── Argument parsing ──────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir)
      BASE_DIR="$2"
      shift 2
      ;;
    --green)
      BASE_DIR="/tmp/foundry-skill-ab/green-runs"
      shift
      ;;
    *)
      echo "Usage: $0 [--dir <path>] [--green]"
      echo "  --dir <path>  Verify apps in a specific directory (default: /tmp/foundry-skill-test)"
      echo "  --green       Shorthand for --dir /tmp/foundry-skill-ab/green-runs"
      exit 1
      ;;
  esac
done

REPORT_FILE="$BASE_DIR/verify-apps.json"

# ── Preflight ───────────────────────────────────────────────────
if [ ! -d "$BASE_DIR" ]; then
  printf "${RED}ERROR: %s does not exist. Run test-skill.sh first, or pass --green to verify the A/B test's GREEN runs in /tmp/foundry-skill-ab/green-runs.${RESET}\n" "$BASE_DIR" >&2
  exit 1
fi

# Check for run directories
RUN_DIRS=()
for d in "$BASE_DIR"/run-*/; do
  [ -d "$d" ] && RUN_DIRS+=("$d")
done

if [ ${#RUN_DIRS[@]} -eq 0 ]; then
  printf "${RED}ERROR: No run-N directories found in %s${RESET}\n" "$BASE_DIR" >&2
  exit 1
fi

printf "${BLUE}==========================================${RESET}\n"
printf "${BLUE}  VERIFY-APPS — Phase 1: Discovery${RESET}\n"
printf "${BLUE}==========================================${RESET}\n"
printf "  Base directory: %s\n" "$BASE_DIR"
printf "  Runs found: %d\n\n" "${#RUN_DIRS[@]}"

# ── Phase 1: Discovery, spec analysis, release ─────────────────

# JSON array accumulator
APPS_JSON="[]"

for run_dir in "${RUN_DIRS[@]}"; do
  RUN_NUM=$(basename "$run_dir" | sed 's/run-//')

  # Find manifest.yml
  MANIFEST=$(find "$run_dir" -name "manifest.yml" -maxdepth 3 2>/dev/null | head -1)
  if [ -z "$MANIFEST" ]; then
    printf "${YELLOW}  Run %s: No manifest.yml found, skipping${RESET}\n" "$RUN_NUM"
    continue
  fi

  APP_DIR=$(dirname "$MANIFEST")
  APP_NAME=$(grep '^name:' "$MANIFEST" | head -1 | sed 's/^name:[[:space:]]*//')

  printf "${CYAN}── Run %s: %s ──${RESET}\n" "$RUN_NUM" "$APP_NAME"

  # Extract deployment info
  # Header line: "Deployments for App: name (app_id)"
  # Table row:   "│ deployment_id │ version │ state │" (box-drawing since CLI 2.1.2;
  #              older CLIs drew "|"). The header row has no 32-hex ID, so it's skipped.
  DEPLOY_OUT=$(cd "$APP_DIR" && foundry apps list-deployments 2>&1) || true
  APP_ID=$(echo "$DEPLOY_OUT" | grep -oE '\([0-9a-f]{32}\)' | tr -d '()' | head -1 || echo "")
  DEPLOYMENT_ID=$(echo "$DEPLOY_OUT" | grep -E '^[|│]' | grep -oE '[0-9a-f]{32}' | head -1 || echo "")
  DEPLOY_STATE=$(echo "$DEPLOY_OUT" | grep -oE 'Successful|Failed|In Progress' | head -1 || echo "Unknown")

  # A deleted app still answers list-deployments, but with a blank name and no rows.
  APP_MISSING=false
  if echo "$DEPLOY_OUT" | grep -qE 'Deployments for App:[[:space:]]+\(' && [ -z "$DEPLOYMENT_ID" ]; then
    APP_MISSING=true
    printf "  ${RED}App not found in this CID. It was deleted or never created; rerun the A/B phase before verifying.${RESET}\n"
  fi
  printf "  App ID:        %s\n" "${APP_ID:-NOT FOUND}"
  printf "  Deployment ID: %s\n" "${DEPLOYMENT_ID:-NOT FOUND}"
  printf "  Deploy state:  %s\n" "$DEPLOY_STATE"

  # ── Spec analysis ──
  DOMAIN_FIELD_TYPE="unknown"
  PREDICTED_INSTALL_SUCCESS=true

  SPEC_FILES=$(find "$APP_DIR/api-integrations" -name "*.yaml" -o -name "*.yml" -o -name "*.json" 2>/dev/null || true)
  if [ -n "$SPEC_FILES" ]; then
    for spec in $SPEC_FILES; do
      SERVERS_BLOCK=$(sed -n '/^servers:/,/^[a-z]/p' "$spec" | head -20)
      HAS_VARS=$(echo "$SERVERS_BLOCK" | grep -c 'variables:' || true)
      HAS_DEFAULT=$(echo "$SERVERS_BLOCK" | grep -c 'default:' || true)
      HAS_ENUM=$(echo "$SERVERS_BLOCK" | grep -c 'enum:' || true)

      if [ "$HAS_VARS" -gt 0 ]; then
        if [ "$HAS_ENUM" -gt 0 ]; then
          DOMAIN_FIELD_TYPE="combobox"
          PREDICTED_INSTALL_SUCCESS=false
          printf "  Spec analysis: ${YELLOW}combobox (enum present — can't enter custom domain)${RESET}\n"
        elif [ "$HAS_DEFAULT" -gt 0 ]; then
          DOMAIN_FIELD_TYPE="combobox"
          PREDICTED_INSTALL_SUCCESS=false
          printf "  Spec analysis: ${YELLOW}combobox (default without enum — unusable dropdown)${RESET}\n"
        else
          DOMAIN_FIELD_TYPE="textbox"
          printf "  Spec analysis: ${GREEN}textbox (description only — user can type domain)${RESET}\n"
        fi
      else
        DOMAIN_FIELD_TYPE="none"
        printf "  Spec analysis: no server variables\n"
      fi
    done
  else
    printf "  Spec analysis: ${YELLOW}no spec files found${RESET}\n"
  fi

  # ── Release ──
  RELEASED=false
  if [ "$SKIP_RELEASE" = "1" ]; then
    printf "  Release:       ${YELLOW}skipped (SKIP_RELEASE=1)${RESET}\n"
  elif [ "$APP_MISSING" = true ]; then
    printf "  Release:       ${RED}skipped (app not found in CID)${RESET}\n"
  elif [ -z "$DEPLOYMENT_ID" ]; then
    printf "  Release:       ${RED}skipped (no deployment)${RESET}\n"
  else
    printf "  Releasing...   "
    RELEASE_OUT=$(cd "$APP_DIR" && foundry apps release --change-type Patch --deployment-id "$DEPLOYMENT_ID" --notes "Automated release from verify-apps.sh" 2>&1) || true
    if echo "$RELEASE_OUT" | grep -qi "success\|release.*in progress\|released\|complete\|already.*released"; then
      RELEASED=true
      printf "${GREEN}done${RESET}\n"
    elif echo "$RELEASE_OUT" | grep -qi "already"; then
      RELEASED=true
      printf "${GREEN}already released${RESET}\n"
    else
      printf "${RED}failed${RESET}\n"
      # Show first meaningful error line
      echo "$RELEASE_OUT" | grep -iE "error|fail|cannot" | head -1 | sed 's/^/  /' || true
    fi
  fi

  # ── Manifest analysis: UI type and workflows ──
  HAS_PAGES=false
  HAS_EXTENSIONS=false
  EXTENSION_SOCKETS=""
  EXTENSION_NAME=""
  HAS_WORKFLOWS=false

  # Check for non-empty pages (pages: {} is empty, pages:\n  something: is non-empty)
  if grep -qE '^\s+pages:' "$MANIFEST"; then
    PAGES_CONTENT=$(sed -n '/^[[:space:]]*pages:/,/^[[:space:]]*[a-z_]*:/p' "$MANIFEST" | grep -v '^\s*pages:' | grep -v '^\s*{}' | grep -v '^[[:space:]]*[a-z_]*:$' | head -5)
    if [ -n "$PAGES_CONTENT" ] && ! echo "$PAGES_CONTENT" | grep -q '^[[:space:]]*{}$'; then
      # Check it's not just "pages: {}"
      PAGE_NAMES=$(grep -E '^\s{8,12}[a-z]' <<< "$PAGES_CONTENT" 2>/dev/null || true)
      [ -n "$PAGE_NAMES" ] && HAS_PAGES=true
    fi
  fi

  # Check for non-empty extensions
  if grep -qE '^\s+extensions:' "$MANIFEST"; then
    EXT_BLOCK=$(sed -n '/^[[:space:]]*extensions:/,/^[[:space:]]*[a-z]/p' "$MANIFEST")
    if ! echo "$EXT_BLOCK" | grep -q '\[\]'; then
      EXT_NAMES=$(echo "$EXT_BLOCK" | grep -E '^\s+- id:|name:' | head -5)
      if [ -n "$EXT_NAMES" ]; then
        HAS_EXTENSIONS=true
        EXTENSION_SOCKETS=$(grep -A1 'sockets:' "$MANIFEST" | grep -E '^\s+- ' | sed 's/.*- //' | head -1)
        EXTENSION_NAME=$(echo "$EXT_BLOCK" | grep -E '^[[:space:]]+name:' | head -1 | sed 's/^[[:space:]]*name:[[:space:]]*//')
      fi
    fi
  fi

  # Check for workflows
  if grep -qE '^workflows:' "$MANIFEST"; then
    WF_ENTRIES=$(sed -n '/^workflows:/,/^[a-z]/p' "$MANIFEST" | grep -E '^\s+- id:' | head -5)
    [ -n "$WF_ENTRIES" ] && HAS_WORKFLOWS=true
  fi

  UI_TYPE="none"
  if [ "$HAS_EXTENSIONS" = true ]; then
    UI_TYPE="extension"
    printf "  UI type:       extension (socket: %s)\n" "${EXTENSION_SOCKETS:-unknown}"
  elif [ "$HAS_PAGES" = true ]; then
    UI_TYPE="page"
    printf "  UI type:       page (with navigation)\n"
  else
    printf "  UI type:       none\n"
  fi
  [ "$HAS_WORKFLOWS" = true ] && printf "  Workflows:     yes\n" || printf "  Workflows:     none\n"

  # ── Build JSON entry ──
  APP_ENTRY=$(jq -n \
    --argjson run "$RUN_NUM" \
    --arg name "$APP_NAME" \
    --arg app_id "$APP_ID" \
    --arg app_dir "$APP_DIR" \
    --arg deployment_id "$DEPLOYMENT_ID" \
    --argjson released "$RELEASED" \
    --arg domain_field_type "$DOMAIN_FIELD_TYPE" \
    --argjson predicted_install_success "$PREDICTED_INSTALL_SUCCESS" \
    --arg ui_type "$UI_TYPE" \
    --arg extension_sockets "${EXTENSION_SOCKETS:-}" \
    --arg extension_name "${EXTENSION_NAME:-}" \
    --argjson has_workflows "$HAS_WORKFLOWS" \
    --argjson app_missing "$APP_MISSING" \
    '{
      run: $run,
      name: $name,
      app_id: $app_id,
      app_dir: $app_dir,
      deployment_id: $deployment_id,
      released: $released,
      domain_field_type: $domain_field_type,
      predicted_install_success: $predicted_install_success,
      ui_type: $ui_type,
      extension_sockets: $extension_sockets,
      extension_name: $extension_name,
      has_workflows: $has_workflows,
      app_missing: $app_missing
    }')

  APPS_JSON=$(echo "$APPS_JSON" | jq --argjson entry "$APP_ENTRY" '. + [$entry]')

  printf "\n"
done

# ── Write JSON report ──
jq -n \
  --argjson apps "$APPS_JSON" \
  '{
    apps: $apps,
    phase1_completed: true,
    phase2_completed: false
  }' > "$REPORT_FILE"

printf "${GREEN}JSON report written: %s${RESET}\n\n" "$REPORT_FILE"

# Set APP_COUNT for use in functions and Phase 2
APP_COUNT=$(echo "$APPS_JSON" | jq 'length')

# No apps discovered means the run directories held no manifest.yml — usually the
# wrong --dir, or a stale directory from an earlier harness. Reporting "0/0 verified"
# reads as a pass, so fail loudly instead.
if [ "$APP_COUNT" -eq 0 ]; then
  printf "${RED}ERROR: No apps discovered in %s${RESET}\n" "$BASE_DIR" >&2
  printf "  %d run directory(ies) were found, but none contained a manifest.yml.\n\n" "${#RUN_DIRS[@]}" >&2
  printf "  Verifying A/B test runs? Use the matching flag:\n" >&2
  printf "    %s --green            # /tmp/foundry-skill-ab/green-runs\n" "$0" >&2
  printf "    %s --dir <path>       # any other directory\n\n" "$0" >&2
  exit 1
fi

# ── Phase 1 summary table ──
printf "${BLUE}==========================================${RESET}\n"
printf "${BLUE}  Phase 1 Summary${RESET}\n"
printf "${BLUE}==========================================${RESET}\n"

printf "  %-5s %-25s %-10s %-12s %-10s\n" "Run" "App Name" "Released" "Spec Type" "Predicted"
printf "  %-5s %-25s %-10s %-12s %-10s\n" "---" "--------" "--------" "---------" "---------"

echo "$APPS_JSON" | jq -r '.[] | "\(.run)|\(.name)|\(.released)|\(.domain_field_type)|\(.predicted_install_success)"' | \
while IFS='|' read -r run name released dtype predicted; do
  rel_icon="$( [ "$released" = "true" ] && echo "✅" || echo "❌" )"
  pred_icon="$( [ "$predicted" = "true" ] && echo "✅" || echo "⚠️" )"
  # printf pads by bytes, and each icon is several bytes but two columns wide, so pad icons by hand.
  printf "  %-5s %-25s %s         %-12s %s\n" "$run" "$name" "$rel_icon" "$dtype" "$pred_icon"
done

printf "\n"

# Deleted apps would show up as "never deployed" and fail every browser check, so stop here.
MISSING_APPS=$(echo "$APPS_JSON" | jq -r '[.[] | select(.app_missing) | .name] | join(", ")')
if [ -n "$MISSING_APPS" ]; then
  printf "${RED}ERROR: These apps aren't in the CID anymore: %s${RESET}\n" "$MISSING_APPS" >&2
  printf "  Rerun the A/B test phase that built them, and don't delete the apps before verify-apps.sh runs.\n\n" >&2
  exit 1
fi

# ── Skill enhancement advice function (Phase 1 findings) ───────
print_phase1_advice() {
  printf "${BLUE}==========================================${RESET}\n"
  printf "${BLUE}  SKILL ENHANCEMENT ADVICE${RESET}\n"
  printf "${BLUE}==========================================${RESET}\n\n"

  local advice_count=0

  # Analyze spec issues across all apps
  local combobox_count=0
  local textbox_count=0
  for ((idx=0; idx<APP_COUNT; idx++)); do
    local dtype
    dtype=$(echo "$APPS_JSON" | jq -r ".[$idx].domain_field_type")
    case "$dtype" in
      combobox) combobox_count=$((combobox_count + 1)) ;;
      textbox)  textbox_count=$((textbox_count + 1)) ;;
    esac
  done

  if [ "$combobox_count" -gt 0 ]; then
    advice_count=$((advice_count + 1))
    printf "  ${YELLOW}%d. Server variable 'default' causes unusable install UI${RESET}\n" "$advice_count"
    printf "     %d/%d apps have server variables with 'default' (renders as dropdown).\n" "$combobox_count" "$APP_COUNT"
    printf "     The install UI shows a combobox with one placeholder — users can't type a custom domain.\n"
    printf "     ${GREEN}Fix:${RESET} Remove 'default:' from server variables in the OpenAPI spec.\n"
    printf "     Keep only 'description:' under each variable name.\n"
    printf "     ${CYAN}Skill file:${RESET} api-integrations — add validation rule to server variable guidance.\n"
    printf "     ${CYAN}Hook file:${RESET} foundry-skill-router.sh already blocks this — ensure the skill teaches it too.\n\n"
  fi

  if [ "$textbox_count" -eq "$APP_COUNT" ] && [ "$APP_COUNT" -gt 0 ]; then
    printf "  ${GREEN}  Server variable spec pattern is correct across all %d apps.${RESET}\n\n" "$APP_COUNT"
  fi

  # Check if any apps failed to deploy
  local no_deploy_count=0
  for ((idx=0; idx<APP_COUNT; idx++)); do
    local did
    did=$(echo "$APPS_JSON" | jq -r ".[$idx].deployment_id")
    [ -z "$did" ] && no_deploy_count=$((no_deploy_count + 1))
  done

  if [ "$no_deploy_count" -gt 0 ]; then
    advice_count=$((advice_count + 1))
    printf "  ${YELLOW}%d. %d/%d apps have no deployment${RESET}\n" "$advice_count" "$no_deploy_count" "$APP_COUNT"
    printf "     Apps without deployments can't be released or installed.\n"
    printf "     ${GREEN}Fix:${RESET} Ensure the skill always runs 'foundry apps deploy' after scaffolding.\n"
    printf "     ${CYAN}Skill file:${RESET} development-workflow — verify deploy step is mandatory.\n\n"
  fi

  # Check if any releases failed
  local no_release_count=0
  for ((idx=0; idx<APP_COUNT; idx++)); do
    local rel
    rel=$(echo "$APPS_JSON" | jq -r ".[$idx].released")
    [ "$rel" != "true" ] && no_release_count=$((no_release_count + 1))
  done

  if [ "$no_release_count" -gt 0 ] && [ "$SKIP_RELEASE" != "1" ]; then
    advice_count=$((advice_count + 1))
    printf "  ${YELLOW}%d. %d/%d apps failed to release${RESET}\n" "$advice_count" "$no_release_count" "$APP_COUNT"
    printf "     Released apps are required for installation from the App Catalog.\n"
    printf "     ${GREEN}Fix:${RESET} Add 'foundry apps release --change-type Patch --deployment-id <id>' to the skill's deployment steps.\n"
    printf "     ${CYAN}Skill file:${RESET} development-workflow — add release as a post-deploy step.\n\n"
  fi

  if [ "$advice_count" -eq 0 ]; then
    printf "  ${GREEN}No issues detected from Phase 1 analysis.${RESET}\n\n"
  else
    printf "  ${BOLD}Total Phase 1 recommendations: %d${RESET}\n\n" "$advice_count"
  fi
}

# ── Skill enhancement advice function (Phase 2 findings) ───────
print_phase2_advice() {
  local report_block="$1"
  local advice_count=0

  printf "${BLUE}  Phase 2 Advice (Browser Results)${RESET}\n"
  printf "${BLUE}  ──────────────────────────────────${RESET}\n\n"

  # Count failures for a given status type
  count_failures() {
    local status_type="$1"
    local count=0
    for ((idx=0; idx<APP_COUNT; idx++)); do
      local app_run app_name status
      app_run=$(echo "$APPS_JSON" | jq -r ".[$idx].run")
      app_name=$(echo "$APPS_JSON" | jq -r ".[$idx].name")
      status=$(parse_app_status "$app_run" "$status_type" "$report_block" "$app_name")
      echo "$status" | grep -qi "FAIL" && count=$((count + 1))
    done
    echo "$count"
  }

  # Check install failures
  local install_fail_count
  install_fail_count=$(count_failures "install")

  if [ "$install_fail_count" -gt 0 ]; then
    advice_count=$((advice_count + 1))
    printf "  ${YELLOW}%d. %d/%d apps failed to install${RESET}\n" "$advice_count" "$install_fail_count" "$APP_COUNT"
    printf "     Install failures typically stem from spec issues (combobox fields, invalid auth config).\n"
    printf "     ${GREEN}Fix:${RESET} Cross-reference with spec analysis above. Combobox fields are the #1 cause.\n"
    printf "     ${CYAN}Skill file:${RESET} api-integrations — strengthen server variable validation.\n\n"
  fi

  # Check UI failures
  local ui_fail_count
  ui_fail_count=$(count_failures "ui")

  if [ "$ui_fail_count" -gt 0 ]; then
    advice_count=$((advice_count + 1))
    printf "  ${YELLOW}%d. %d/%d apps show UI errors or empty state${RESET}\n" "$advice_count" "$ui_fail_count" "$APP_COUNT"
    printf "     UI failures may indicate: missing API credentials, incorrect API call patterns,\n"
    printf "     or UI component errors (e.g., wrong data binding).\n"
    printf "     ${GREEN}Fix:${RESET} Check if the UI extension correctly calls the API integration endpoint.\n"
    printf "     ${CYAN}Skill file:${RESET} ui-development — verify API call patterns in extensions.\n\n"
  fi

  # Check workflow failures
  local wf_fail_count
  wf_fail_count=$(count_failures "workflow")

  if [ "$wf_fail_count" -gt 0 ]; then
    advice_count=$((advice_count + 1))
    printf "  ${YELLOW}%d. %d/%d workflow executions failed${RESET}\n" "$advice_count" "$wf_fail_count" "$APP_COUNT"
    printf "     Workflow failures may indicate: incorrect action references, missing trigger config,\n"
    printf "     or YAML syntax issues (mustache vs \$ variable syntax).\n"
    printf "     ${GREEN}Fix:${RESET} Verify workflow YAML uses \$ prefix for variables, not {{mustache}}.\n"
    printf "     ${CYAN}Skill file:${RESET} workflows-development — strengthen variable syntax guidance.\n\n"
  fi

  if [ "$advice_count" -eq 0 ]; then
    printf "  ${GREEN}No additional issues from browser verification.${RESET}\n\n"
  else
    printf "  ${BOLD}Total Phase 2 recommendations: %d${RESET}\n\n" "$advice_count"
  fi
}
if [ "$SKIP_BROWSER" = "1" ]; then
  print_phase1_advice
  printf "${YELLOW}Phase 2 skipped (SKIP_BROWSER=1).${RESET}\n"
  printf "To run browser verification:\n"
  printf "  OKTA_DOMAIN=... OKTA_API_KEY=... ./verify-apps.sh\n"
  exit 0
fi

# Credential prompts (interactive) or validation
if [ -z "${OKTA_DOMAIN:-}" ]; then
  printf "${YELLOW}Okta domain not set.${RESET}\n"
  read -rp "  Enter Okta domain (e.g. your-org.okta.com): " OKTA_DOMAIN
  if [ -z "$OKTA_DOMAIN" ]; then
    printf "${RED}No domain provided. Exiting.${RESET}\n" >&2
    exit 1
  fi
fi

if [ -z "${OKTA_API_KEY:-}" ]; then
  printf "${YELLOW}Okta API key not set.${RESET}\n"
  read -rsp "  Enter Okta API key: " OKTA_API_KEY
  printf "\n"
  if [ -z "$OKTA_API_KEY" ]; then
    printf "${RED}No API key provided. Exiting.${RESET}\n" >&2
    exit 1
  fi
fi

printf "${BLUE}==========================================${RESET}\n"
printf "${BLUE}  VERIFY-APPS — Phase 2: Browser${RESET}\n"
printf "${BLUE}==========================================${RESET}\n"
printf "  Falcon URL:    %s\n" "$FALCON_URL"
printf "  Okta domain:   %s\n" "$OKTA_DOMAIN"
printf "  Okta instance: %s\n" "$OKTA_INSTANCE"
printf "\n"

# Ensure user is ready to log into Falcon console when browser opens
printf "${YELLOW}Phase 2 will open a browser and navigate to the Falcon console.${RESET}\n"
printf "  You'll need to log in manually when the SSO page appears.\n"
read -rp "  Ready to proceed? (Y/n): " ready
if [[ "$ready" =~ ^[Nn]$ ]]; then
  printf "\n  Re-run when ready.\n"
  exit 0
fi
printf "\n"

# ── Build Phase 2 prompt ────────────────────────────────────────
# The browser steps live in scripts/verify-phases.js, a tested script that waits on the console's own
# responses instead of fixed sleeps. The agent signs in, loads it once, and makes one call per app.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
VERIFY_SCHEMA=$(cat "$SCRIPT_DIR/verify-result-schema.json")
# The Playwright MCP server loads files from the session's working directory, so run the agent from the
# repo root and copy the script into its (gitignored) .playwright-mcp folder.
mkdir -p "$SCRIPT_DIR/.playwright-mcp"
cp "$SCRIPT_DIR/scripts/verify-phases.js" "$SCRIPT_DIR/.playwright-mcp/verify-phases.js"
PHASES_FILE="$SCRIPT_DIR/.playwright-mcp/verify-phases.js"

APP_CALLS=""
for ((idx=0; idx<APP_COUNT; idx++)); do
  CALL_ARGS=$(echo "$APPS_JSON" | jq -c --arg name "$OKTA_INSTANCE" --arg domain "$OKTA_DOMAIN" --arg apiKey "$OKTA_API_KEY" ".[$idx] | {
    phase: \"app\", app: .name, run: .run, appId: .app_id,
    extension: (if .ui_type == \"extension\" then .extension_name else \"\" end),
    socket: .extension_sockets, hasWorkflow: .has_workflows,
    config: { name: \$name, domain: \$domain, apiKey: \$apiKey }
  }")
  APP_CALLS="${APP_CALLS}
${idx}. async (page) => page.__verify.run(${CALL_ARGS})"
done

BROWSER_PROMPT="You are verifying Falcon Foundry apps in the CrowdStrike Falcon console with a tested script. Don't improvise clicks.

## 1. Sign in
- Navigate to ${FALCON_URL}.
- If you see a login page or SSO redirect, the user will sign in manually in the browser window. Check every 15 seconds (up to 3 minutes) for the console's 'Menu' button, and continue once it's there.

## 2. Load the script once
Call browser_run_code_unsafe with filename: ${PHASES_FILE}
It returns 'installed page.__verify.run; ...'. Load it once; it stays on the page.

## 3. Verify each app with one call
Run each of these with browser_run_code_unsafe (as code), one at a time, in order. Each call installs the app, checks its UI extension and workflow, and uninstalls it, and returns the result:
${APP_CALLS}

Don't retry a failed step by hand, and don't change a result. If a call errors before returning (the browser closed, the page crashed), load the script again and rerun only that app's call, once.

## 4. Report
Respond with valid JSON matching this schema, copying app_name, run, install, ui, workflow, uninstall, and notes from each call's result:
${VERIFY_SCHEMA}"

LOG_FILE="$BASE_DIR/verify-browser.log"
printf "  Launching browser verification...\n"
printf "  Log: %s\n\n" "$LOG_FILE"

env -u CLAUDECODE claude --no-session-persistence -p "$BROWSER_PROMPT" \
  --dangerously-skip-permissions \
  --model "${VERIFY_MODEL:-opus}" \
  --verbose \
  --output-format stream-json \
  > "$LOG_FILE" 2>&1 || true

# ── Phase 2 output parsing ──────────────────────────────────────
printf "\n${BLUE}==========================================${RESET}\n"
printf "${BLUE}  Phase 2 Results${RESET}\n"
printf "${BLUE}==========================================${RESET}\n\n"

# Extract text from stream-json (same pattern as test-skill.sh)
TEXT_FILE="$BASE_DIR/verify-browser.text"
grep -o '{"type":"assistant".*' "$LOG_FILE" 2>/dev/null | \
  jq -r 'select(.type=="assistant") | .message.content[]? | select(.type=="text") | .text' 2>/dev/null > "$TEXT_FILE" || true

# Extract JSON verification report from browser agent output
REPORT_JSON=""
if [ -s "$TEXT_FILE" ]; then
  REPORT_JSON=$(python3 -c "
import sys, json

text = open(sys.argv[1]).read()

def find_apps(obj):
    \"\"\"Recursively find an 'apps' or 'results' list in a parsed JSON object.\"\"\"
    if isinstance(obj, dict):
        for key in ('apps', 'results'):
            if key in obj and isinstance(obj[key], list) and len(obj[key]) > 0:
                first = obj[key][0]
                if isinstance(first, dict) and ('install' in first or 'ui' in first or 'ui_extension' in first):
                    return obj[key]
        for v in obj.values():
            result = find_apps(v)
            if result is not None:
                return result
    return None

def normalize(apps):
    \"\"\"Normalize field names to match verify-result-schema.json.\"\"\"
    out = []
    for a in apps:
        entry = {}
        entry['app_name'] = a.get('app_name') or a.get('name', '')
        entry['run'] = a.get('run', 0)
        entry['install'] = a.get('install', 'N/A')
        entry['ui'] = a.get('ui') or a.get('ui_extension', 'N/A')
        entry['workflow'] = a.get('workflow', 'N/A')
        entry['uninstall'] = a.get('uninstall', 'N/A')
        if 'notes' in a:
            entry['notes'] = a['notes']
        out.append(entry)
    return out

# Try parsing JSON from every '{' — handles nested structures and pretty-printed output
for i, ch in enumerate(text):
    if ch != '{':
        continue
    # Use raw_decode to parse exactly one JSON value starting at position i
    try:
        obj, end = json.JSONDecoder().raw_decode(text, i)
    except (json.JSONDecodeError, ValueError):
        continue
    if not isinstance(obj, dict):
        continue
    apps = find_apps(obj)
    if apps:
        summary = ''
        if isinstance(obj.get('summary'), str):
            summary = obj['summary']
        elif isinstance(obj.get('summary'), dict):
            summary = obj['summary'].get('known_issues', str(obj['summary']))
        print(json.dumps({'apps': normalize(apps), 'summary': summary}))
        break
" "$TEXT_FILE" 2>/dev/null || true)
fi

if [ -n "$REPORT_JSON" ]; then
  echo "$REPORT_JSON" | jq . 2>/dev/null
else
  # Fall back to old marker-based extraction for backwards compatibility
  REPORT_BLOCK=""
  if grep -q "VERIFY_REPORT_START" "$TEXT_FILE" 2>/dev/null; then
    REPORT_BLOCK=$(sed -n '/VERIFY_REPORT_START/,/VERIFY_REPORT_END/p' "$TEXT_FILE" | grep -v "VERIFY_REPORT")
  fi
  if [ -n "$REPORT_BLOCK" ]; then
    echo "$REPORT_BLOCK"
  else
    printf "${YELLOW}  No verification results found in output.${RESET}\n"
    printf "  Check log: %s\n" "$LOG_FILE"
    tail -20 "$TEXT_FILE" 2>/dev/null | head -10 || true
  fi
fi

# ── Parse per-app results ──
# JSON path: .apps[] | select(.app_name == "name") | .install/.ui/.workflow/.uninstall
# Falls back to old text-based parsing if no JSON found
parse_app_status() {
  local run="$1" field="$2" json="$3" name="${4:-}"
  local result=""
  # Try JSON extraction first
  if echo "$json" | jq -e '.apps' > /dev/null 2>&1; then
    result=$(echo "$json" | jq -r --arg name "$name" --arg field "$field" \
      '.apps[] | select(.app_name == $name) | .[$field] // empty' 2>/dev/null)
  fi
  echo "${result:-N/A}"
}

# ── Combined scorecard ──────────────────────────────────────────
printf "\n${BLUE}==========================================${RESET}\n"
printf "${BLUE}  VERIFY-APPS SCORECARD${RESET}\n"
printf "${BLUE}==========================================${RESET}\n"

FULLY_VERIFIED=0
TOTAL_APPS=$APP_COUNT

for ((idx=0; idx<APP_COUNT; idx++)); do
  APP=$(echo "$APPS_JSON" | jq ".[$idx]")
  APP_NAME=$(echo "$APP" | jq -r '.name')
  APP_RUN=$(echo "$APP" | jq -r '.run')
  RELEASED=$(echo "$APP" | jq -r '.released')
  DTYPE=$(echo "$APP" | jq -r '.domain_field_type')

  REL_ICON="$( [ "$RELEASED" = "true" ] && echo "✅" || echo "❌" )"
  SPEC_LABEL="$DTYPE"
  [ "$DTYPE" = "textbox" ] && SPEC_LABEL="${DTYPE} (good)"
  [ "$DTYPE" = "combobox" ] && SPEC_LABEL="${DTYPE} (⚠️  enum/default)"

  # Parse browser results from JSON or fallback
  INSTALL_STATUS="N/A"
  UI_STATUS="N/A"
  WF_STATUS="N/A"
  UNINST_STATUS="N/A"

  PARSE_DATA="${REPORT_JSON:-}"
  if [ -n "$PARSE_DATA" ]; then
    INSTALL_STATUS=$(parse_app_status "$APP_RUN" "install" "$PARSE_DATA" "$APP_NAME")
    UI_STATUS=$(parse_app_status "$APP_RUN" "ui" "$PARSE_DATA" "$APP_NAME")
    WF_STATUS=$(parse_app_status "$APP_RUN" "workflow" "$PARSE_DATA" "$APP_NAME")
    UNINST_STATUS=$(parse_app_status "$APP_RUN" "uninstall" "$PARSE_DATA" "$APP_NAME")
  fi

  # Status to icon
  status_icon() {
    local s="$1"
    if echo "$s" | grep -qi "PASS"; then echo "✅"
    elif echo "$s" | grep -qi "SKIP"; then echo "⏭️ "
    elif echo "$s" | grep -qi "N/A"; then echo "—"
    else echo "❌"
    fi
  }

  inst_icon=$(status_icon "$INSTALL_STATUS")
  ui_icon=$(status_icon "$UI_STATUS")
  wf_icon=$(status_icon "$WF_STATUS")
  uninst_icon=$(status_icon "$UNINST_STATUS")

  [ "$SKIP_BROWSER" = "1" ] && inst_icon="—" && ui_icon="—" && wf_icon="—" && uninst_icon="—"

  printf "\n  ${BOLD}Run %s (%s):${RESET}\n" "$APP_RUN" "$APP_NAME"
  printf "    Release:   %s     Spec: %s\n" "$REL_ICON" "$SPEC_LABEL"
  printf "    Install:   %s     UI: %s\n" "$inst_icon" "$ui_icon"
  printf "    Workflow:  %s     Uninstall: %s\n" "$wf_icon" "$uninst_icon"

  # Fully verified: install, UI and uninstall passed, and the workflow passed or was skipped (none to run)
  if echo "$INSTALL_STATUS" | grep -qi "PASS" && \
     echo "$UI_STATUS" | grep -qi "PASS" && \
     echo "$WF_STATUS" | grep -qiE "PASS|SKIP" && \
     echo "$UNINST_STATUS" | grep -qi "PASS"; then
    FULLY_VERIFIED=$((FULLY_VERIFIED + 1))
  fi
done

printf "\n  ${BOLD}Overall: %d/%d fully verified${RESET}\n" "$FULLY_VERIFIED" "$TOTAL_APPS"
printf "${BLUE}==========================================${RESET}\n"
printf "\n  Phase 1 report: %s\n" "$REPORT_FILE"
[ "$SKIP_BROWSER" != "1" ] && printf "  Browser log:    %s\n" "$LOG_FILE"
printf "\n"

# Update JSON report with phase2 status
if [ "$SKIP_BROWSER" != "1" ]; then
  jq --argjson p2 true '.phase2_completed = $p2' "$REPORT_FILE" > "${REPORT_FILE}.tmp"
  mv "${REPORT_FILE}.tmp" "$REPORT_FILE"
fi

# ── Print advice ──
ADVICE_LOG="$BASE_DIR/verify-advice.log"
{
  print_phase1_advice
  if [ -n "${REPORT_JSON:-}" ]; then
    print_phase2_advice "$REPORT_JSON"
  fi
} 2>&1 | tee "$ADVICE_LOG"
printf "  Advice log: %s\n" "$ADVICE_LOG"
