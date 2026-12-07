#!/usr/bin/env bash
#
# test-skill-scoring.sh — Unit tests for the token, cost, and reference-doc
# scoring in test-skill.sh
#
# Loads the functions straight from test-skill.sh, so these tests can't drift
# from the code they cover. Fast, no API calls needed.
#
# Usage: ./test-skill-scoring.sh
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
eval "$(sed -n -e '/^get_tokens() {/,/^}/p' -e '/^get_cost() {/,/^}/p' \
  -e '/^list_reference_docs() {/,/^}/p' -e '/^list_hook_blocks() {/,/^}/p' "$SCRIPT_DIR/test-skill.sh")"

PASS=0
FAIL=0
TOTAL=0

GREEN='\033[0;32m'
RED='\033[0;31m'
BOLD='\033[1m'
RESET='\033[0m'

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

assert_eq() {
  local test_name="$1" expected="$2" actual="$3"
  TOTAL=$((TOTAL + 1))
  if [ "$expected" = "$actual" ]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    printf "${RED}  FAIL: %s${RESET}\n" "$test_name"
    printf "    expected: '%s'\n" "$expected"
    printf "    actual:   '%s'\n" "$actual"
  fi
}

# ══════════════════════════════════════════════════════════════
# get_tokens / get_cost
# ══════════════════════════════════════════════════════════════
printf "${BOLD}Token and cost extraction${RESET}\n"

# Two assistant events for ONE message (two content blocks) repeat its usage,
# and the result event has the session's true totals. The result wins.
RESULT_LOG="$TMP_DIR/result.log"
{
  printf '%s\n' '{"type":"assistant","message":{"id":"m1","usage":{"input_tokens":5,"cache_read_input_tokens":100,"output_tokens":2}}}'
  printf '%s\n' '{"type":"assistant","message":{"id":"m1","usage":{"input_tokens":5,"cache_read_input_tokens":100,"output_tokens":2}}}'
  printf '%s\n' '{"type":"result","total_cost_usd":0.42,"usage":{"input_tokens":10,"cache_creation_input_tokens":20,"cache_read_input_tokens":300,"output_tokens":900}}'
} > "$RESULT_LOG"
assert_eq "tokens come from the result event" "330 900" "$(get_tokens "$RESULT_LOG")"
assert_eq "cost comes from the result event" "0.42" "$(get_cost "$RESULT_LOG")"

# A killed run has no result event: count each message's usage once.
NO_RESULT_LOG="$TMP_DIR/noresult.log"
{
  printf '%s\n' '{"type":"assistant","message":{"id":"m1","usage":{"input_tokens":5,"cache_read_input_tokens":100,"output_tokens":2}}}'
  printf '%s\n' '{"type":"assistant","message":{"id":"m1","usage":{"input_tokens":5,"cache_read_input_tokens":100,"output_tokens":2}}}'
  printf '%s\n' '{"type":"assistant","message":{"id":"m2","usage":{"input_tokens":1,"cache_read_input_tokens":200,"output_tokens":3}}}'
} > "$NO_RESULT_LOG"
assert_eq "without a result event, each message counts once" "306 5" "$(get_tokens "$NO_RESULT_LOG")"
assert_eq "without a result event, cost is null" "null" "$(get_cost "$NO_RESULT_LOG")"

# The log captures stderr too (> log 2>&1), so non-JSON lines must not break parsing.
NOISY_LOG="$TMP_DIR/noisy.log"
{
  printf '%s\n' 'Warning: something printed to stderr'
  cat "$RESULT_LOG"
} > "$NOISY_LOG"
assert_eq "stderr lines in the log are skipped" "330 900" "$(get_tokens "$NOISY_LOG")"
assert_eq "stderr lines don't hide the cost" "0.42" "$(get_cost "$NOISY_LOG")"

# An API-down run writes a stub instead of a session.
STUB_LOG="$TMP_DIR/stub.log"
printf '%s\n' '{"error":"API ConnectionRefused"}' > "$STUB_LOG"
assert_eq "API-down stub scores 0 0" "0 0" "$(get_tokens "$STUB_LOG")"
assert_eq "API-down stub has null cost" "null" "$(get_cost "$STUB_LOG")"

assert_eq "missing log scores 0 0" "0 0" "$(get_tokens "$TMP_DIR/nope.log")"
assert_eq "missing log has null cost" "null" "$(get_cost "$TMP_DIR/nope.log")"

# ══════════════════════════════════════════════════════════════
# list_reference_docs
# ══════════════════════════════════════════════════════════════
printf "${BOLD}Reference doc reads${RESET}\n"

REFS_LOG="$TMP_DIR/refs.log"
printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/p/skills/ui-development/references/foundry-js.md"}}]}}' > "$REFS_LOG"
REFS_TOOLS="$TMP_DIR/refs.tools"
cat > "$REFS_TOOLS" <<'EOF'
sed -n '/## Standard Trigger/,/^## /p' /p/skills/workflows-development/references/workflow-examples.md
grep -n '^#' /p/skills/workflows-development/references/workflow-examples.md
cd /p/skills/workflows-development/references && sed -n 1,93p cel-expressions.md
cd /p/skills/workflows-development && cat SKILL.md; ls references
EOF
assert_eq "Read, Bash paths, and cd-relative names, each once" \
  "foundry-js.md workflow-examples.md cel-expressions.md" \
  "$(list_reference_docs "$REFS_LOG" "$REFS_TOOLS" | tr '\n' ' ' | sed 's/ $//')"

NO_REFS_TOOLS="$TMP_DIR/norefs.tools"
printf '%s\n' 'cd /p/skills/workflows-development && cat SKILL.md' 'foundry apps deploy --no-prompt' > "$NO_REFS_TOOLS"
assert_eq "SKILL.md reads don't count as reference docs" "" "$(list_reference_docs "$TMP_DIR/nope.log" "$NO_REFS_TOOLS")"

# ══════════════════════════════════════════════════════════════
# list_hook_blocks
# ══════════════════════════════════════════════════════════════
printf "${BOLD}Hook blocks${RESET}\n"

# The shape a real run logs when the OpenAPI hook denies a command: an error
# tool_result whose string content carries the hook's reason.
BLOCK_LOG="$TMP_DIR/block.log"
{
  printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","is_error":true,"content":"PreToolUse:Bash hook error: BLOCKED: OpenAPI adaptation failed:\nERROR: PyYAML required for YAML files."}]}}'
  # A retry that hits the same block again
  printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","is_error":true,"content":"PreToolUse:Bash hook error: BLOCKED: OpenAPI adaptation failed:\nERROR: PyYAML required for YAML files."}]}}'
  # The array form of tool_result content, from a different hook
  printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","is_error":true,"content":[{"type":"text","text":"PreToolUse:Bash hook error: BLOCKED: spec has structural issues that require manual fixes:"}]}]}}'
} > "$BLOCK_LOG"
assert_eq "each block counts, with its reason's first line" \
  "OpenAPI adaptation failed:|OpenAPI adaptation failed:|spec has structural issues that require manual fixes:" \
  "$(list_hook_blocks "$BLOCK_LOG" | paste -sd'|' -)"

# Errors that aren't our hooks' denies, and a successful result that merely
# mentions BLOCKED, don't count.
NOT_BLOCK_LOG="$TMP_DIR/notblock.log"
{
  printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","is_error":true,"content":"Exit code 1\nError: flag --deployment-id is required"}]}}'
  # A hook that errored without denying (another plugin's, or a crash) isn't one of our blocks
  printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","is_error":true,"content":"PreToolUse:Bash hook error: jq: command not found"}]}}'
  printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","is_error":false,"content":"grep found: hook error: BLOCKED: in a log file"}]}}'
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"The hook error: BLOCKED: message means the spec failed."}]}}'
  printf '%s\n' 'stderr line that is not JSON'
} > "$NOT_BLOCK_LOG"
assert_eq "other errors, successes, and assistant text don't count" "" "$(list_hook_blocks "$NOT_BLOCK_LOG")"

assert_eq "a missing log has no blocks" "" "$(list_hook_blocks "$TMP_DIR/nope.log")"

# ══════════════════════════════════════════════════════════════
# run-ab-test.sh runs a copy of test-skill.sh outside the repo
# ══════════════════════════════════════════════════════════════
# test-skill.sh loads files from its own directory ($SCRIPT_DIR/...), so the
# copy run-ab-test.sh makes needs each of them beside it. A copy without
# hooks/manual-structure.sh died before its first trial and left the baseline
# unrun (#219). Build the runner dir with run-ab-test.sh's own copy block.
# shellcheck disable=SC2034  # read by the eval'd copy block
AB_RESULTS_DIR="$TMP_DIR/ab"
# shellcheck disable=SC2034
REPO_ROOT="$SCRIPT_DIR"
RUNNER=""
eval "$(sed -n '/^RUNNER_DIR=/,/^RUNNER=/p' "$SCRIPT_DIR/run-ab-test.sh")"
assert_eq "run-ab-test.sh copies the runner into its own dir" "$TMP_DIR/ab/runner/test-skill.sh" "$RUNNER"
runner_dir=$(dirname "${RUNNER:-$TMP_DIR/none/x}")
# Every file test-skill.sh reads relative to itself, taken from test-skill.sh.
needed=$(grep -oE '"\$SCRIPT_DIR/[A-Za-z0-9_./-]+"' "$SCRIPT_DIR/test-skill.sh" | tr -d '"' | sed 's#^\$SCRIPT_DIR/##' | sort -u)
assert_eq "test-skill.sh still loads its hook helper and schema" "hooks/manual-structure.sh test-result-schema.json" "$(echo $needed)"
missing=""
for f in $needed; do [ -f "$runner_dir/$f" ] || missing="$missing $f"; done
assert_eq "the copied runner has every file test-skill.sh loads" "" "${missing# }"

# Exercise the whole A/B driver with local stubs, not real Claude or Foundry.
AB_FIXTURE="$TMP_DIR/ab-fixture"
mkdir -p "$AB_FIXTURE/repo/hooks" "$AB_FIXTURE/bin" "$AB_FIXTURE/results"
cp "$SCRIPT_DIR/run-ab-test.sh" "$AB_FIXTURE/repo/"
touch "$AB_FIXTURE/repo/test-result-schema.json" "$AB_FIXTURE/repo/hooks/manual-structure.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$AB_FIXTURE/bin/claude"
cat > "$AB_FIXTURE/repo/test-skill.sh" <<'STUB'
#!/usr/bin/env bash
if [[ " $* " == *" --baseline "* ]]; then
  echo GREEN >> "$AB_CALLS"
else
  echo RED >> "$AB_CALLS"
  echo '{"token_source":"result_event"}' > "$2"
  exit "$STUB_RED_EXIT"
fi
STUB
chmod +x "$AB_FIXTURE/bin/claude"
(
  set -e
  cd "$AB_FIXTURE/repo"
  git init -q -b main
  git add .
  git -c user.name=test -c user.email=test@example.com commit -qm baseline
  echo '# local branch change' >> hooks/manual-structure.sh
) || exit 1
export AB_CALLS="$AB_FIXTURE/calls" FOUNDRY_AB_RESULTS_DIR="$AB_FIXTURE/results"
run_ab() {
  PATH="$AB_FIXTURE/bin:$PATH" STUB_RED_EXIT="$1" bash "$AB_FIXTURE/repo/run-ab-test.sh" \
    1 > "$AB_FIXTURE/out" 2>&1
}
ab_rc=0
run_ab 2 || ab_rc=$?
assert_eq "API failure retains exit 2" 2 "$ab_rc"
assert_eq "failed RED phase runs alone" RED "$(cat "$AB_CALLS")"
cache_state=absent
[ ! -e "$FOUNDRY_AB_RESULTS_DIR/baseline-main-sha" ] || cache_state=present
assert_eq "failed RED phase never stamps the cache" absent "$cache_state"
: > "$AB_CALLS"
ab_rc=0
run_ab 0 || ab_rc=$?
assert_eq "retry succeeds" 0 "$ab_rc"
assert_eq "retry reruns RED before GREEN" $'RED\nGREEN' "$(cat "$AB_CALLS")"
: > "$AB_CALLS"
ab_rc=0
PATH="$AB_FIXTURE/bin:$PATH" STUB_RED_EXIT=0 bash "$AB_FIXTURE/repo/run-ab-test.sh" \
  --no-skill --timeout 10 > "$AB_FIXTURE/out" 2>&1 || ab_rc=$?
assert_eq "successful no-skill RED can run GREEN" 0 "$ab_rc"
cache_state=absent
[ ! -e "$FOUNDRY_AB_RESULTS_DIR/baseline-main-sha" ] || cache_state=present
assert_eq "no-skill RED invalidates the normal cache" absent "$cache_state"

# ══════════════════════════════════════════════════════════════
# Summary
# ══════════════════════════════════════════════════════════════
echo ""
printf "${BOLD}=========================================${RESET}\n"
if [ "$FAIL" -eq 0 ]; then
  printf "${GREEN}  ALL %d TESTS PASSED${RESET}\n" "$TOTAL"
else
  printf "${RED}  %d/%d FAILED${RESET}\n" "$FAIL" "$TOTAL"
fi
printf "${BOLD}=========================================${RESET}\n"

exit "$FAIL"
