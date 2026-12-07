#!/usr/bin/env bash
#
# run-ab-test.sh — A/B test: main branch (baseline) vs local branch (optimized)
#
# Usage:
#   ./run-ab-test.sh              # main skills vs local skills (5 runs each)
#   ./run-ab-test.sh 3            # 3 runs per phase
#   ./run-ab-test.sh --ref v1.2.2 # compare local branch against a specific release tag
#   ./run-ab-test.sh --no-skill   # no plugins at all vs local skills (1 baseline run with timeout)
#   ./run-ab-test.sh --fresh      # force baseline re-run even if cached
#
# Smart baseline caching:
#   First run:  RED (baseline ref) + GREEN (local branch)
#   Next runs:  Reuses cached baseline if ref hasn't changed, runs GREEN only
#   ref moves:  Detects stale baseline, re-runs RED automatically
#
# Uses claude --plugin-dir to load the plugin from either:
#   RED:   a temp checkout of the baseline ref (default: main)
#   GREEN: a git-archive snapshot of the local working tree (committed and
#          uncommitted tracked changes), extracted the same way as RED
# No cache manipulation required.
#
set -euo pipefail

# ── Argument parsing ──────────────────────────────────────────
RUNS=5
NO_SKILL=0
FRESH=0
BASELINE_REF=main
BASELINE_TIMEOUT=1800  # 30 minutes default for no-skill baseline

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-skill)
      NO_SKILL=1
      shift
      ;;
    --fresh)
      FRESH=1
      shift
      ;;
    --ref)
      BASELINE_REF="$2"
      shift 2
      ;;
    --timeout)
      BASELINE_TIMEOUT="$2"
      shift 2
      ;;
    [0-9]*)
      RUNS="$1"
      shift
      ;;
    *)
      echo "Usage: $0 [--no-skill] [--fresh] [--ref <git-ref>] [--timeout <seconds>] [N]"
      exit 1
      ;;
  esac
done

REPO_ROOT="$(cd "$(dirname "$0")" && pwd)"
AB_RESULTS_DIR="${FOUNDRY_AB_RESULTS_DIR:-/tmp/foundry-skill-ab}"
RED_DIR="$AB_RESULTS_DIR/red-runs"
GREEN_DIR="$AB_RESULTS_DIR/green-runs"
BASELINE_JSON="$AB_RESULTS_DIR/baseline.json"

# ── Validate the baseline ref up front ───────────────────────
# Without this an unknown ref fails silently: rev-parse is muted by 2>/dev/null,
# `git archive` then writes nothing, and its failure is masked because it is piped
# into tar (pipefail does not help when the last command in the pipe succeeds).
# The script runs on with an empty baseline and exits 0 having printed nothing,
# which reads as "the script did nothing" rather than "that ref is not here".
if [ "$NO_SKILL" != "1" ]; then
  if ! CURRENT_BASELINE_SHA=$(git -C "$REPO_ROOT" rev-parse --verify --quiet "${BASELINE_REF}^{commit}"); then
    echo "ERROR: baseline ref '$BASELINE_REF' does not exist in $REPO_ROOT" >&2
    echo "" >&2
    echo "  Release tags available here:" >&2
    git -C "$REPO_ROOT" tag --list 'v*' --sort=-v:refname 2>/dev/null | head -5 | sed 's/^/    /' >&2
    echo "" >&2
    echo "  Pass one of the above with --ref, or a branch or commit SHA." >&2
    exit 1
  fi
fi


# Delete Foundry apps from a phase directory
cleanup_phase_apps() {
  local phase_dir="$1"
  for dir in "$phase_dir"/run-*/; do
    [ -d "$dir" ] || continue
    local app_dir
    app_dir=$(f=$(find "$dir" -name "manifest.yml" -maxdepth 3 2>/dev/null | head -1); [ -n "$f" ] && dirname "$f" || true)
    if [ -n "$app_dir" ] && [ -d "$app_dir" ]; then
      local app_name
      app_name=$(grep -m1 '^name:' "$app_dir/manifest.yml" 2>/dev/null | sed 's/^name:\s*//')
      echo "  Deleting: ${app_name:-unknown}..."
      (cd "$app_dir" && foundry apps delete --force-delete 2>&1) || true
    fi
  done
}
BASELINE_SHA_FILE="$AB_RESULTS_DIR/baseline-main-sha"
OPTIMIZED_JSON="$AB_RESULTS_DIR/optimized.json"
MAIN_EXTRACT_DIR="$AB_RESULTS_DIR/main-branch"
GREEN_EXTRACT_DIR="$AB_RESULTS_DIR/local-branch"
mkdir -p "$AB_RESULTS_DIR"

# GREEN is extracted the same way as RED rather than loaded from the working tree.
# An A/A run in fusion-skills (identical skills on both sides) showed a working-tree
# GREEN reading extra reference docs in 9 of 10 runs against 4 of 10 for the
# extracted RED, and a snapshot GREEN brought it back to 5 of 10. The working tree
# also carries a .venv, .git, and other files the archive doesn't. `git stash create`
# snapshots uncommitted tracked changes without touching the working tree or the
# stash list; untracked files can't be archived, so they're reported instead.
extract_green() {
  local snap
  snap=$(git -C "$REPO_ROOT" stash create 2>/dev/null)
  [ -n "$snap" ] || snap=HEAD
  rm -rf "$GREEN_EXTRACT_DIR"
  mkdir -p "$GREEN_EXTRACT_DIR"
  git -C "$REPO_ROOT" archive "$snap" | tar -x -C "$GREEN_EXTRACT_DIR"
  local untracked
  untracked=$(git -C "$REPO_ROOT" ls-files --others --exclude-standard -- skills hooks use-cases scripts 2>/dev/null)
  if [ -n "$untracked" ]; then
    echo "WARNING: untracked files are not in the GREEN snapshot; commit or git add them to test them:"
    printf '  %s\n' $untracked
  fi
}

# Copy test-skill.sh, with the schema and hook helper it loads from its own
# directory, to a private dir so it works regardless of branch. It resolves both
# relative to itself, so they must keep the repo's layout next to it.
RUNNER_DIR="$AB_RESULTS_DIR/runner"
rm -rf "$RUNNER_DIR"
mkdir -p "$RUNNER_DIR/hooks"
cp "$REPO_ROOT/test-skill.sh" "$RUNNER_DIR/test-skill.sh"
cp "$REPO_ROOT/test-result-schema.json" "$RUNNER_DIR/test-result-schema.json"
cp "$REPO_ROOT/hooks/manual-structure.sh" "$RUNNER_DIR/hooks/manual-structure.sh"
chmod +x "$RUNNER_DIR/test-skill.sh"
RUNNER="$RUNNER_DIR/test-skill.sh"

# ── Baseline staleness check ─────────────────────────────────
SKIP_RED=0
if [ "$NO_SKILL" != "1" ] && [ "$FRESH" != "1" ]; then
  if [ -f "$BASELINE_JSON" ] && [ -f "$BASELINE_SHA_FILE" ]; then
    CACHED_SHA=$(cat "$BASELINE_SHA_FILE")
    # A baseline saved before test-skill.sh read tokens from the result event
    # double-counted them, so it can't be compared with a new run.
    if ! jq -e '.token_source == "result_event"' "$BASELINE_JSON" >/dev/null 2>&1; then
      echo "========================================="
      echo "  OUTDATED BASELINE DETECTED"
      echo "========================================="
      echo "  The cached baseline counted tokens per streamed message, which"
      echo "  double-counts. Re-running RED phase."
      echo ""
    elif [ "$CACHED_SHA" = "$CURRENT_BASELINE_SHA" ]; then
      SKIP_RED=1
      BASELINE_RUNS=$(jq -r '.runs // 0' "$BASELINE_JSON" 2>/dev/null || echo "?")
      echo "========================================="
      echo "  CACHED BASELINE FOUND"
      echo "========================================="
      echo "  Baseline ref:  $BASELINE_REF"
      echo "  Baseline SHA:  ${CURRENT_BASELINE_SHA:0:10}"
      echo "  Baseline runs: $BASELINE_RUNS"
      echo "  Baseline file: $BASELINE_JSON"
      echo ""
      echo "  Skipping RED phase — baseline ref hasn't changed."
      echo "  Use --fresh to force a new baseline."
      echo ""
    else
      echo "========================================="
      echo "  STALE BASELINE DETECTED"
      echo "========================================="
      echo "  Cached SHA:  ${CACHED_SHA:0:10}"
      echo "  Current SHA: ${CURRENT_BASELINE_SHA:0:10}"
      echo ""
      echo "  Baseline ref ($BASELINE_REF) has moved. Re-running RED phase."
      echo ""
    fi
  fi
fi

# ── Extract main branch to temp dir ──────────────────────────
if [ "$NO_SKILL" != "1" ]; then
  if [ "$SKIP_RED" != "1" ]; then
    echo "Extracting $BASELINE_REF plugin..."
    rm -rf "$MAIN_EXTRACT_DIR"
    mkdir -p "$MAIN_EXTRACT_DIR"
    # Extract the full plugin structure (skills, hooks, .claude-plugin, CLAUDE.md, etc.)
    git -C "$REPO_ROOT" archive "$CURRENT_BASELINE_SHA" | tar -x -C "$MAIN_EXTRACT_DIR"
    echo "  Extracted to: $MAIN_EXTRACT_DIR"
    echo ""
  fi
fi

if [ "$NO_SKILL" = "1" ]; then
  RUNS=1
  echo "========================================="
  echo "  A/B TEST: no-skill vs with-skill (1 run each)"
  echo "========================================="
  echo "  Baseline timeout: ${BASELINE_TIMEOUT}s"
  echo ""
  echo "  No-skill mode runs 1 vs 1 since the no-skill run is"
  echo "     expected to fail. With foundry apps validate, the"
  echo "     no-skill run may still fail but will fail faster."
else
  echo "========================================="
  if [ "$SKIP_RED" = "1" ]; then
    echo "  A/B TEST: GREEN only (${RUNS} runs, cached baseline)"
  else
    echo "  A/B TEST: ${RUNS} runs per phase"
  fi
  echo "========================================="
fi
echo "  Repo root:     $REPO_ROOT"
echo "  Baseline ref:  $BASELINE_REF (${MAIN_EXTRACT_DIR:-N/A})"
echo "  Local branch:  $REPO_ROOT (snapshot in $GREEN_EXTRACT_DIR)"
if [ "$SKIP_RED" != "1" ]; then
  echo "  RED results:   $RED_DIR"
fi
echo "  GREEN results: $GREEN_DIR"
echo ""

# ── Pre-flight: ensure local skills differ from main ─────────
extract_green
if [ "$NO_SKILL" != "1" ]; then
  # Need main extracted for diff check even when skipping RED
  if [ "$SKIP_RED" = "1" ] && [ ! -d "$MAIN_EXTRACT_DIR" ]; then
    echo "Extracting $BASELINE_REF for pre-flight check..."
    rm -rf "$MAIN_EXTRACT_DIR"
    mkdir -p "$MAIN_EXTRACT_DIR"
    git -C "$REPO_ROOT" archive "$CURRENT_BASELINE_SHA" | tar -x -C "$MAIN_EXTRACT_DIR"
  fi

  PREFLIGHT_DIFF=0
  for dir in skills hooks use-cases; do
    if [ -d "$MAIN_EXTRACT_DIR/$dir" ] || [ -d "$GREEN_EXTRACT_DIR/$dir" ]; then
      if ! diff -rq "$MAIN_EXTRACT_DIR/$dir" "$GREEN_EXTRACT_DIR/$dir" >/dev/null 2>&1; then
        PREFLIGHT_DIFF=1
        break
      fi
    fi
  done
  # Also check top-level files that affect plugin behavior
  for f in CLAUDE.md hooks.json; do
    if [ -f "$MAIN_EXTRACT_DIR/$f" ] || [ -f "$GREEN_EXTRACT_DIR/$f" ]; then
      if ! diff -q "$MAIN_EXTRACT_DIR/$f" "$GREEN_EXTRACT_DIR/$f" >/dev/null 2>&1; then
        PREFLIGHT_DIFF=1
        break
      fi
    fi
  done
  if [ "$PREFLIGHT_DIFF" = "0" ]; then
    echo "ERROR: Local plugin files are identical to $BASELINE_REF."
    echo ""
    echo "  The A/B test compares baseline ref ($BASELINE_REF) skills (RED) vs local skills (GREEN)."
    echo "  If they're the same, the test is meaningless."
    echo ""
    echo "  Directories checked: skills/, hooks/, use-cases/"
    echo "  Files checked: CLAUDE.md, hooks.json"
    echo ""
    echo "  Common causes:"
    echo "    - Working tree was reset to $BASELINE_REF"
    echo "    - Branch has no skill/hook changes"
    echo ""
    exit 1
  fi
  echo "Pre-flight: local plugin files differ from $BASELINE_REF. Good."
  echo ""
fi

# ── Fresh run: prompt for tenant cleanup ─────────────────────
if [ "$FRESH" = "1" ]; then
  echo "⚠️  Fresh run requested. Delete all test apps from the Falcon console"
  echo "   (Foundry → App manager) to avoid name collisions."
  echo ""
  # Clean up apps from any existing phase directories before deleting them
  if [ -d "$RED_DIR" ]; then
    echo "  Cleaning up RED phase apps..."
    cleanup_phase_apps "$RED_DIR"
  fi
  if [ -d "$GREEN_DIR" ]; then
    echo "  Cleaning up GREEN phase apps..."
    cleanup_phase_apps "$GREEN_DIR"
  fi
  echo ""
  read -p "  Press Enter when ready (or Ctrl+C to abort)... "
  echo ""
fi

# ── Disable installed Foundry plugins ─────────────────────────
# --plugin-dir adds a plugin, but installed marketplace plugins take priority.
# Disable them so --plugin-dir is the only source of Foundry skills/hooks.
# For --no-skill mode, RED phase runs with no plugins at all.
ENABLED_FOUNDRY_PLUGINS=()
PLUGIN_LIST=$(claude plugin list 2>/dev/null || true)
while IFS= read -r plugin; do
  if [ -n "$plugin" ] && echo "$PLUGIN_LIST" | grep -A3 "$plugin" | grep -q "enabled"; then
    ENABLED_FOUNDRY_PLUGINS+=("$plugin")
  fi
done < <(echo "$PLUGIN_LIST" | grep -oE '(foundry|falcon-foundry|crowdstrike-falcon-foundry)@[^ ]*' || true)

if [ ${#ENABLED_FOUNDRY_PLUGINS[@]} -gt 0 ]; then
  echo "Disabling installed Foundry plugins (using --plugin-dir instead):"
  for plugin in "${ENABLED_FOUNDRY_PLUGINS[@]}"; do
    echo "  Disabling: $plugin"
    claude plugin disable "$plugin" 2>/dev/null || true
  done
  # Re-enable on exit (even if interrupted)
  trap 'echo ""; echo "Re-enabling Foundry plugins..."; for p in "${ENABLED_FOUNDRY_PLUGINS[@]}"; do echo "  Enabling: $p"; claude plugin enable "$p" 2>/dev/null || true; done' EXIT
  echo ""
fi

# ── RED Phase ─────────────────────────────────────────────────
if [ "$SKIP_RED" != "1" ]; then
  # Invalidate before writing RED results, including in --no-skill mode.
  rm -f "$BASELINE_JSON" "$BASELINE_SHA_FILE"
fi
if [ "$SKIP_RED" = "1" ]; then
  echo "========================================="
  echo "  RED PHASE: Skipped (using cached baseline)"
  echo "========================================="
  echo ""
  echo "  Baseline: $BASELINE_JSON"
  echo ""

elif [ "$NO_SKILL" = "1" ]; then
  echo "========================================="
  echo "  RED PHASE: No skills (Foundry plugins disabled)"
  echo "========================================="
  echo ""
  echo "  Running 1 baseline test with ${BASELINE_TIMEOUT}s timeout..."
  echo ""

  TIMEOUT_BIN=$(command -v timeout || command -v gtimeout || true)
  if [ -z "$TIMEOUT_BIN" ]; then
    echo "ERROR: --no-skill needs 'timeout' or 'gtimeout' (brew install coreutils)" >&2
    exit 1
  fi
  RED_EXIT=0
  "$TIMEOUT_BIN" --kill-after=5s "$BASELINE_TIMEOUT" \
    "$RUNNER" --save "$BASELINE_JSON" --runs 1 --dir "$RED_DIR" --no-plugin --skip-plugin-manage || RED_EXIT=$?
  if [ "$RED_EXIT" -eq 124 ] || [ "$RED_EXIT" -eq 137 ]; then
    echo "  Baseline timed out after ${BASELINE_TIMEOUT}s"
  fi

else
  echo "========================================="
  echo "  RED PHASE: Baseline ($BASELINE_REF)"
  echo "========================================="
  echo ""

  if "$RUNNER" --save "$BASELINE_JSON" --runs "$RUNS" --dir "$RED_DIR" \
    --plugin-dir "$MAIN_EXTRACT_DIR" --skip-plugin-manage; then
    RED_EXIT=0
  else
    RED_EXIT=$?
  fi

fi

if [ "$SKIP_RED" != "1" ]; then
  if [ "$RED_EXIT" = 0 ] && ! jq -e '.token_source == "result_event"' "$BASELINE_JSON" >/dev/null 2>&1; then
    echo "  RED did not produce a usable baseline."
    RED_EXIT=1
  fi

  # Clean up RED phase apps from Foundry cloud so GREEN phase can use same names
  echo "Cleaning up RED phase apps from Falcon console..."
  cleanup_phase_apps "$RED_DIR"
  echo "  Done."
  echo ""
fi

# A failed RED phase has no usable baseline. Do not start GREEN.
if [ "${RED_EXIT:-0}" -ne 0 ] && [ "${RED_EXIT:-0}" -ne 2 ]; then
  echo ""
  echo "========================================="
  echo "  ABORTING: the $BASELINE_REF baseline failed (exit $RED_EXIT)"
  echo "========================================="
  echo "  See the error above. GREEN is skipped."
  rm -f "$BASELINE_JSON"
  echo ""
  exit "$RED_EXIT"
fi

# Abort if the API was unreachable during the RED phase
if [ "${RED_EXIT:-0}" -eq 2 ]; then
  echo ""
  echo "========================================="
  echo "  ABORTING: API unreachable during RED phase"
  echo "========================================="
  echo "  The Anthropic API was down. Skipping the GREEN phase"
  echo "  since the comparison would be meaningless."
  echo "  Check https://status.claude.com and retry."
  echo ""
  rm -f "$BASELINE_JSON"
  exit 2
fi

if [ "$SKIP_RED" != "1" ]; then
  if [ "$NO_SKILL" != "1" ]; then
    printf '%s\n' "$CURRENT_BASELINE_SHA" > "$BASELINE_SHA_FILE"
    echo "  Baseline SHA saved: $(cat "$BASELINE_SHA_FILE")"
  fi
  echo "Baseline saved to: $BASELINE_JSON"
fi

# ── GREEN Phase: local branch ────────────────────────────────
# Clean up previous GREEN phase apps before starting
if [ -d "$GREEN_DIR" ]; then
  echo "Cleaning up previous GREEN phase apps..."
  cleanup_phase_apps "$GREEN_DIR"
  rm -rf "$GREEN_DIR"
  echo "  Done."
  echo ""
fi

echo "========================================="
echo "  GREEN PHASE: Local branch skills"
echo "========================================="
echo ""

"$RUNNER" --save "$OPTIMIZED_JSON" --baseline "$BASELINE_JSON" --runs "$RUNS" --dir "$GREEN_DIR" \
  --plugin-dir "$GREEN_EXTRACT_DIR" --skip-plugin-manage

echo ""
echo "========================================="
echo "  A/B TEST COMPLETE"
echo "========================================="
echo "  Baseline: $BASELINE_JSON"
echo "  Optimized: $OPTIMIZED_JSON"
if [ "$SKIP_RED" != "1" ]; then
  echo "  RED runs:  $RED_DIR"
fi
echo "  GREEN runs: $GREEN_DIR"
echo ""
