#!/usr/bin/env bash
#
# test-hooks.sh — Unit tests for hook scripts
#
# Tests foundry-skill-router.sh (UserPromptSubmit + PreToolUse),
# superpowers-foundry-bridge.sh (Skill interception),
# foundry-cli-guard.sh (--no-prompt enforcement), and
# foundry-session-start.sh (SessionStart version check).
#
# Usage: ./test-hooks.sh
#
set -euo pipefail

PASS=0
FAIL=0
TOTAL=0

HOOK="./hooks/foundry-skill-router.sh"
BRIDGE="./hooks/superpowers-foundry-bridge.sh"
GUARD="./hooks/foundry-cli-guard.sh"
MARKER="/tmp/.foundry-skill-router-active"
TEST_TMP_DIR=$(mktemp -d)
TEST_SPEC_PREFIX="$TEST_TMP_DIR/test-spec"
trap 'rm -rf "$TEST_TMP_DIR"' EXIT

GREEN='\033[0;32m'
RED='\033[0;31m'
BOLD='\033[1m'
RESET='\033[0m'

# ---------- Helpers ----------

cleanup() {
  rm -f "$MARKER"
  rm -f "${TEST_SPEC_PREFIX}"-*.yaml "${TEST_SPEC_PREFIX}"-*.json
  unset FOUNDRY_SKIP_NAME_CONFIRM 2>/dev/null || true
}

assert_contains() {
  local output="$1" expected="$2" name="$3"
  TOTAL=$((TOTAL + 1))
  if echo "$output" | grep -qF "$expected"; then
    PASS=$((PASS + 1))
    printf "${GREEN}  PASS${RESET} %s\n" "$name"
  else
    FAIL=$((FAIL + 1))
    printf "${RED}  FAIL${RESET} %s\n" "$name"
    printf "       expected to contain: %s\n" "$expected"
    printf "       got: %.200s\n" "$output"
  fi
}

assert_not_contains() {
  local output="$1" unexpected="$2" name="$3"
  TOTAL=$((TOTAL + 1))
  if echo "$output" | grep -qF "$unexpected"; then
    FAIL=$((FAIL + 1))
    printf "${RED}  FAIL${RESET} %s\n" "$name"
    printf "       should NOT contain: %s\n" "$unexpected"
  else
    PASS=$((PASS + 1))
    printf "${GREEN}  PASS${RESET} %s\n" "$name"
  fi
}

assert_empty() {
  local output="$1" name="$2"
  TOTAL=$((TOTAL + 1))
  if [ -z "$output" ]; then
    PASS=$((PASS + 1))
    printf "${GREEN}  PASS${RESET} %s\n" "$name"
  else
    FAIL=$((FAIL + 1))
    printf "${RED}  FAIL${RESET} %s\n" "$name"
    printf "       expected empty output, got: %.200s\n" "$output"
  fi
}

assert_equal() {
  local actual="$1" expected="$2" name="$3"
  TOTAL=$((TOTAL + 1))
  if [ "$actual" = "$expected" ]; then
    PASS=$((PASS + 1))
    printf "${GREEN}  PASS${RESET} %s\n" "$name"
  else
    FAIL=$((FAIL + 1))
    printf "${RED}  FAIL${RESET} %s (expected %s, got %s)\n" "$name" "$expected" "$actual"
  fi
}

assert_json_field() {
  local output="$1" jq_expr="$2" expected="$3" name="$4"
  TOTAL=$((TOTAL + 1))
  local actual
  actual=$(echo "$output" | jq -r "$jq_expr" 2>/dev/null || echo "__JQ_ERROR__")
  if [ "$actual" = "$expected" ]; then
    PASS=$((PASS + 1))
    printf "${GREEN}  PASS${RESET} %s\n" "$name"
  else
    FAIL=$((FAIL + 1))
    printf "${RED}  FAIL${RESET} %s\n" "$name"
    printf "       jq '%s' expected: %s\n" "$jq_expr" "$expected"
    printf "       got: %s\n" "$actual"
  fi
}

assert_marker_exists() {
  local name="$1"
  TOTAL=$((TOTAL + 1))
  if [ -f "$MARKER" ]; then
    PASS=$((PASS + 1))
    printf "${GREEN}  PASS${RESET} %s\n" "$name"
  else
    FAIL=$((FAIL + 1))
    printf "${RED}  FAIL${RESET} %s\n" "$name"
    printf "       marker file not found at %s\n" "$MARKER"
  fi
}

assert_marker_not_exists() {
  local name="$1"
  TOTAL=$((TOTAL + 1))
  if [ ! -f "$MARKER" ]; then
    PASS=$((PASS + 1))
    printf "${GREEN}  PASS${RESET} %s\n" "$name"
  else
    FAIL=$((FAIL + 1))
    printf "${RED}  FAIL${RESET} %s\n" "$name"
    printf "       marker file should not exist at %s\n" "$MARKER"
  fi
}

run_hook() {
  local hook="$1" json="$2"
  echo "$json" | "$hook" 2>/dev/null || true
}

# Run the spec-adaptation hook for a given spec file path.
# Usage: OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-1.yaml")
run_spec_hook() {
  local spec_path="$1"
  local json
  json=$(jq -n --arg cmd "foundry api-integrations create --name X --spec $spec_path" \
    '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $cmd}}')
  run_hook "$HOOK" "$json"
}

# ---------- Section 1: UserPromptSubmit — Should Match ----------

printf "\n${BOLD}Section 1: UserPromptSubmit — Should Match${RESET}\n\n"

MATCH_PROMPTS=(
  "create a foundry app for Okta"
  "Build a Falcon Foundry integration"
  "I need to deploy the foundry app"
  "foundry app needs a fix"
  "Can you run foundry apps deploy?"
  "foundry login"
  "use foundry skill"
  "CREATE A FOUNDRY APP"
  "add a foundry workflow and ui page"
  "debug the foundry function error"
  "Can you make me a Foundry app that integrates with ServiceNow?"
  "I need a Foundry app with a Python function"
  "connect the OpenRouter API to a Foundry app"
  "Can you set up a Foundry app with a data store for investigation notes?"
  "audit my foundry app for anti-patterns"
  "review this Falcon Foundry app before I deploy it"
  "add a Foundry RTR script that checks a registry key"
  "why does foundry saved-searches create hang?"
  "run foundry functions exec on my handler"
  "foundry workflows create keeps failing"
)

MATCH_NAMES=(
  "1.1  verb + noun basic case"
  "1.2  different verb + 'falcon foundry'"
  "1.3  verb after non-verb words"
  "1.4  noun-first, verb-second"
  "1.5  explicit CLI command (foundry apps deploy)"
  "1.6  explicit CLI command (foundry login)"
  "1.7  explicit skill request"
  "1.8  uppercase input"
  "1.9  multiple nouns"
  "1.10 debug verb"
  "1.11 make verb (make me a foundry app)"
  "1.12 need verb (I need a foundry app)"
  "1.13 verb five words from noun (connect ... foundry app)"
  "1.14 two-word verb (set up a foundry app)"
  "1.17 audit verb (audit my foundry app)"
  "1.18 review verb (review this falcon foundry app)"
  "1.19 foundry rtr script noun"
  "1.20 explicit CLI command (foundry saved-searches create)"
  "1.21 explicit CLI command (foundry functions exec)"
  "1.22 explicit CLI command (foundry workflows create)"
)

for i in "${!MATCH_PROMPTS[@]}"; do
  cleanup
  PROMPT="${MATCH_PROMPTS[$i]}"
  JSON=$(jq -n --arg p "$PROMPT" '{hook_event_name: "UserPromptSubmit", prompt: $p}')
  OUTPUT=$(run_hook "$HOOK" "$JSON")

  assert_contains "$OUTPUT" "FOUNDRY PLUGIN DETECTED" "${MATCH_NAMES[$i]}: injects context"
  assert_marker_exists "${MATCH_NAMES[$i]}: creates marker"
done

# Codex sends the same event fields plus turn_id and permission_mode. The hook
# output should route by skill name without telling Codex to use Claude's Skill tool.
cleanup
JSON=$(jq -n '{
  hook_event_name: "UserPromptSubmit",
  session_id: "codex-session",
  turn_id: "codex-turn",
  permission_mode: "default",
  prompt: "I need a Falcon Foundry app"
}')
OUTPUT=$(PLUGIN_ROOT="$(pwd)" CLAUDE_PLUGIN_ROOT="$(pwd)" run_hook "$HOOK" "$JSON")
assert_contains "$OUTPUT" "load and follow the crowdstrike-falcon-foundry:development-workflow skill" "1.14 Codex event → assistant-neutral skill routing"
assert_not_contains "$OUTPUT" "Skill tool" "1.14 Codex event → no Claude-only Skill tool wording"
rm -f "$MARKER-codex-session"

# Cursor names the prompt hook beforeSubmitPrompt, sends conversation_id, and
# only injects top-level additional_context.
cleanup
JSON=$(jq -n '{
  hook_event_name: "beforeSubmitPrompt",
  conversation_id: "cursor-conv",
  prompt: "I need a Falcon Foundry app"
}')
OUTPUT=$(CURSOR_PLUGIN_ROOT="$(pwd)" run_hook "$HOOK" "$JSON")
assert_contains "$OUTPUT" "\"additional_context\"" "1.15 Cursor event → additional_context"
assert_not_contains "$OUTPUT" "hookSpecificOutput" "1.15 Cursor event → no Claude hookSpecificOutput"
assert_contains "$OUTPUT" "load and follow the crowdstrike-falcon-foundry:development-workflow skill" "1.15 Cursor event → skill routing"
rm -f "$MARKER-cursor-conv"

# ---------- Section 2: UserPromptSubmit — Should NOT Match ----------

printf "\n${BOLD}Section 2: UserPromptSubmit — Should NOT Match${RESET}\n\n"

NO_MATCH_PROMPTS=(
  "the foundry function runs daily"
  "tell me about foundry"
  "what is a foundry app?"
  "create a react application"
  "the building has a foundry"
  "I'm running the tests"
  "foundry is interesting"
  "fix the orchestrator so it stops loading the skill for every falcon foundry mention"
  "the orchestrator we build in step 3 hands off to the foundry app later"
  "I want the router to stay quiet when a prompt only mentions falcon foundry"
  "foundry apps are cool"
)

NO_MATCH_NAMES=(
  "2.1  'runs' not a matching verb"
  "2.2  no action verb (tell me about)"
  "2.3  question, no action verb"
  "2.4  verb but no foundry noun"
  "2.5  'building' as noun, not verb"
  "2.6  no foundry noun"
  "2.7  no action verb (is interesting)"
  "2.8  verb far from noun (fix ... falcon foundry)"
  "2.9  verb far from noun (build ... foundry app)"
  "2.10 intent verb far from noun (want ... falcon foundry)"
  "2.11 CLI noun without a subcommand (foundry apps are cool)"
)

for i in "${!NO_MATCH_PROMPTS[@]}"; do
  cleanup
  PROMPT="${NO_MATCH_PROMPTS[$i]}"
  JSON=$(jq -n --arg p "$PROMPT" '{hook_event_name: "UserPromptSubmit", prompt: $p}')
  OUTPUT=$(run_hook "$HOOK" "$JSON")

  assert_empty "$OUTPUT" "${NO_MATCH_NAMES[$i]}: no output"
  assert_marker_not_exists "${NO_MATCH_NAMES[$i]}: no marker"
done

# ---------- Section 3: PreToolUse — OpenAPI Spec Auto-Adaptation ----------

printf "\n${BOLD}Section 3: PreToolUse — OpenAPI Spec Auto-Adaptation${RESET}\n\n"

# 3.1 — default without enum → auto-fixed by adapt script
cleanup
cat > "${TEST_SPEC_PREFIX}-3-1.yaml" <<'EOF'
openapi: "3.0.0"
info:
  title: Test
  version: "1.0"
servers:
  - url: "{domain}"
    variables:
      domain:
        default: "example.com"
        description: "API domain"
paths: {}
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-1.yaml")
assert_contains "$OUTPUT" "automatically fixed" "3.1  default without enum → auto-fixed"
assert_contains "$OUTPUT" "Removed default" "3.1  reports default removal"

# 3.2 — default WITH enum → ALLOW (no changes needed)
cleanup
cat > "${TEST_SPEC_PREFIX}-3-2.yaml" <<'EOF'
openapi: "3.0.0"
info:
  title: Test
  version: "1.0"
servers:
  - url: "{domain}"
    variables:
      domain:
        default: "example.com"
        enum:
          - "example.com"
          - "api.example.com"
        description: "API domain"
paths: {}
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-2.yaml")
assert_empty "$OUTPUT" "3.2  default WITH enum → ALLOW (no changes)"

# 3.3 — description only (no default) → ALLOW
cleanup
cat > "${TEST_SPEC_PREFIX}-3-3.yaml" <<'EOF'
openapi: "3.0.0"
info:
  title: Test
  version: "1.0"
servers:
  - url: "{domain}"
    variables:
      domain:
        description: "API domain"
paths: {}
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-3.yaml")
assert_empty "$OUTPUT" "3.3  description only (no default) → ALLOW"

# 3.4 — https:// with variables → auto-fixed by adapt script
cleanup
cat > "${TEST_SPEC_PREFIX}-3-4.yaml" <<'EOF'
openapi: "3.0.0"
info:
  title: Test
  version: "1.0"
servers:
  - url: "https://{domain}/api"
    variables:
      domain:
        description: "API domain"
paths: {}
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-4.yaml")
assert_contains "$OUTPUT" "automatically fixed" "3.4  https:// with variables → auto-fixed"
assert_contains "$OUTPUT" "Stripped protocol" "3.4  reports protocol stripping"

# 3.5 — no protocol with variables → ALLOW
cleanup
cat > "${TEST_SPEC_PREFIX}-3-5.yaml" <<'EOF'
openapi: "3.0.0"
info:
  title: Test
  version: "1.0"
servers:
  - url: "{domain}/api"
    variables:
      domain:
        description: "API domain"
paths: {}
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-5.yaml")
assert_empty "$OUTPUT" "3.5  no protocol with variables → ALLOW"

# 3.6 — enum in parameter schema but NOT in servers → auto-fixed (default removed)
cleanup
cat > "${TEST_SPEC_PREFIX}-3-6.yaml" <<'EOF'
openapi: "3.0.0"
info:
  title: Test
  version: "1.0"
servers:
  - url: "{domain}"
    variables:
      domain:
        default: "example.com"
        description: "API domain"
paths:
  /users:
    get:
      parameters:
        - name: status
          in: query
          schema:
            type: string
            enum:
              - active
              - inactive
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-6.yaml")
assert_contains "$OUTPUT" "automatically fixed" "3.6  enum in params but not servers → auto-fixed"

# 3.7 — non-existent spec file → ALLOW (passthrough)
cleanup
OUTPUT=$(run_spec_hook "/tmp/nonexistent-spec.yaml")
assert_empty "$OUTPUT" "3.7  non-existent spec file → ALLOW (passthrough)"

# 3.7a — a quoted path with spaces must still be checked for Swagger 2.0
cleanup
cat > "${TEST_SPEC_PREFIX}-3-7 spaced.yaml" <<'EOF'
swagger: "2.0"
info:
  title: Test
  version: "1.0"
paths: {}
EOF
JSON=$(jq -n --arg cmd "foundry api-integrations create --name X --spec \"${TEST_SPEC_PREFIX}-3-7 spaced.yaml\" --no-prompt" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_json_field "$OUTPUT" '.hookSpecificOutput.permissionDecision' "deny" "3.7a quoted spec path with spaces → BLOCK Swagger 2.0"

# 3.7b — the CLI also accepts --spec=path
JSON=$(jq -n --arg cmd "foundry api-integrations create --name X --spec=${TEST_SPEC_PREFIX}-3-7\\ spaced.yaml --no-prompt" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_json_field "$OUTPUT" '.hookSpecificOutput.permissionDecision' "deny" "3.7b equals-form spec path with escaped space → BLOCK Swagger 2.0"

# 3.7c — single-quoted paths also preserve spaces
JSON=$(jq -n --arg cmd "foundry api-integrations create --name X --spec '${TEST_SPEC_PREFIX}-3-7 spaced.yaml' --no-prompt" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_json_field "$OUTPUT" '.hookSpecificOutput.permissionDecision' "deny" "3.7c single-quoted spec path → BLOCK Swagger 2.0"

# 3.7d — quoted OpenAPI 3.0 paths also reach the adapter
cat > "${TEST_SPEC_PREFIX}-3-7d.yaml" <<'EOF'
openapi: "3.0.0"
info:
  title: Test
  version: "1.0"
servers:
  - url: "{domain}"
    variables:
      domain:
        default: "example.com"
paths: {}
EOF
JSON=$(jq -n --arg cmd "foundry api-integrations create --name X --spec \"${TEST_SPEC_PREFIX}-3-7d.yaml\" --no-prompt" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_contains "$OUTPUT" "automatically fixed" "3.7d quoted OpenAPI 3.0 path → auto-adapted"
assert_not_contains "$(cat "${TEST_SPEC_PREFIX}-3-7d.yaml")" "default: example.com" "3.7d quoted spec was actually modified"

# 3.7i-k — relative --spec paths resolve against the shell's cwd, and a cd in the
# same command means the hook can't tell which file foundry will import.
CWD_SPEC_DIR="$TEST_TMP_DIR/cwd-spec"
mkdir -p "$CWD_SPEC_DIR/app"
write_fixable_spec() {
  cat > "$1" <<'EOF'
openapi: "3.0.0"
info:
  title: Test
  version: "1.0"
servers:
  - url: "{domain}"
    variables:
      domain:
        default: "example.com"
paths: {}
EOF
}
write_fixable_spec "$CWD_SPEC_DIR/api.yaml"
JSON=$(jq -n --arg cmd "foundry api-integrations create --name X --spec api.yaml --no-prompt" --arg cwd "$CWD_SPEC_DIR" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", cwd: $cwd, tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_contains "$OUTPUT" "automatically fixed" "3.7i relative spec resolves against the input cwd → auto-adapted"
assert_not_contains "$(cat "$CWD_SPEC_DIR/api.yaml")" "default: example.com" "3.7i spec in the input cwd was modified"

write_fixable_spec "$CWD_SPEC_DIR/api.yaml"
JSON=$(jq -n --arg cmd 'foundry api-integrations create --description "The cd command API" --spec api.yaml; cd app' --arg cwd "$CWD_SPEC_DIR" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", cwd: $cwd, tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_contains "$OUTPUT" "automatically fixed" "3.7i quoted cd and a later cd don't affect the relative spec"

write_fixable_spec "$CWD_SPEC_DIR/api.yaml"
write_fixable_spec "$CWD_SPEC_DIR/app/api.yaml"
BEFORE_OUTER=$(cat "$CWD_SPEC_DIR/api.yaml")
BEFORE_INNER=$(cat "$CWD_SPEC_DIR/app/api.yaml")
JSON=$(jq -n --arg cmd "cd app && foundry api-integrations create --name X --spec api.yaml --no-prompt" --arg cwd "$CWD_SPEC_DIR" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", cwd: $cwd, tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_contains "$OUTPUT" "wasn't adapted automatically" "3.7j cd before create with a relative spec → advise, don't rewrite"
assert_equal "$(cat "$CWD_SPEC_DIR/api.yaml")" "$BEFORE_OUTER" "3.7j same-named spec in the starting directory is untouched"
assert_equal "$(cat "$CWD_SPEC_DIR/app/api.yaml")" "$BEFORE_INNER" "3.7j spec in the target directory is untouched"

JSON=$(jq -n --arg cmd "if cd app; then foundry api-integrations create --spec api.yaml; fi" --arg cwd "$CWD_SPEC_DIR" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", cwd: $cwd, tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_contains "$OUTPUT" "wasn't adapted automatically" "3.7j cd in a conditional still suppresses relative rewrites"

for cmd in "(cd app && foundry api-integrations create --spec api.yaml)" "{ cd app; foundry api-integrations create --spec api.yaml; }"; do
  JSON=$(jq -n --arg cmd "$cmd" --arg cwd "$CWD_SPEC_DIR" \
    '{hook_event_name: "PreToolUse", tool_name: "Bash", cwd: $cwd, tool_input: {command: $cmd}}')
  OUTPUT=$(run_hook "$HOOK" "$JSON")
  assert_contains "$OUTPUT" "wasn't adapted automatically" "3.7j cd at the start of ${cmd:0:1}...${cmd: -1} suppresses relative rewrites"
  assert_equal "$(cat "$CWD_SPEC_DIR/api.yaml")" "$BEFORE_OUTER" "3.7j ${cmd:0:1}...${cmd: -1} leaves the starting directory's spec alone"
done

JSON=$(jq -n --arg cmd "cd app && foundry api-integrations create --name X --spec $CWD_SPEC_DIR/app/api.yaml --no-prompt" --arg cwd "$CWD_SPEC_DIR" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", cwd: $cwd, tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_contains "$OUTPUT" "automatically fixed" "3.7k cd before create with an absolute spec → still auto-adapted"
assert_equal "$(cat "$CWD_SPEC_DIR/api.yaml")" "$BEFORE_OUTER" "3.7k only the named absolute spec is modified"

# A quoted example is not an invocation; the hook must not rewrite its spec.
cat > "${TEST_SPEC_PREFIX}-3-7e.json" <<'EOF'
{"openapi":"3.0.0","info":{"title":"Test","version":"1"},"servers":[{"url":"https://{host}","variables":{"host":{"default":"example.com"}}}],"paths":{}}
EOF
BEFORE=$(cat "${TEST_SPEC_PREFIX}-3-7e.json")
JSON=$(jq -n --arg cmd "git commit -m 'Document foundry api-integrations create --spec ${TEST_SPEC_PREFIX}-3-7e.json'" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_empty "$OUTPUT" "3.7e quoted Foundry example in a commit → no adaptation"
assert_equal "$(cat "${TEST_SPEC_PREFIX}-3-7e.json")" "$BEFORE" "3.7e quoted example leaves the spec unchanged"

# Even with a real invocation later, an earlier quoted spec must not be selected.
JSON=$(jq -n --arg cmd "git commit -m 'Document foundry api-integrations create --spec ${TEST_SPEC_PREFIX}-3-7e.json'; foundry api-integrations create --name X --spec \"${TEST_SPEC_PREFIX}-3-7 spaced.yaml\" --no-prompt" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_json_field "$OUTPUT" '.hookSpecificOutput.permissionDecision' "deny" "3.7f real command uses its own spec"
assert_equal "$(cat "${TEST_SPEC_PREFIX}-3-7e.json")" "$BEFORE" "3.7f earlier quoted spec stays unchanged"

JSON=$(jq -n --arg cmd "foundry api-integrations create \\
  --name X \\
  --spec \"${TEST_SPEC_PREFIX}-3-7 spaced.yaml\" --no-prompt" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_json_field "$OUTPUT" '.hookSpecificOutput.permissionDecision' "deny" "3.7g multiline create still checks the spec"

# A multi-line heredoc (a typical commit message) is not an invocation either.
JSON=$(jq -n --arg cmd "git commit -F - <<'EOF'
Add an API integration

foundry api-integrations create --spec ${TEST_SPEC_PREFIX}-3-7e.json
EOF" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_empty "$OUTPUT" "3.7h multi-line heredoc example → no adaptation"
assert_equal "$(cat "${TEST_SPEC_PREFIX}-3-7e.json")" "$BEFORE" "3.7h heredoc example leaves the spec unchanged"

# 3.8 — flat expose_to_workflow with variables → BLOCK via fallback (adapt doesn't fix x-cs-operation-config)
cleanup
cat > "${TEST_SPEC_PREFIX}-3-8.yaml" <<'EOF'
openapi: "3.0.0"
info:
  title: Test
  version: "1.0"
servers:
  - url: "{domain}/api"
    variables:
      domain:
        description: "API domain"
paths:
  /users:
    get:
      operationId: listUsers
      x-cs-operation-config:
        expose_to_workflow: true
      responses:
        '200':
          description: OK
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-8.yaml")
assert_json_field "$OUTPUT" '.hookSpecificOutput.permissionDecision' "deny" "3.8  flat expose_to_workflow with vars → BLOCK (fallback)"

# 3.8b — flat expose_to_workflow WITHOUT variables (static URL) → BLOCK via fallback
cleanup
cat > "${TEST_SPEC_PREFIX}-3-8b.json" <<'EOF'
{
  "openapi": "3.0.0",
  "info": {"title": "Test", "version": "1.0"},
  "servers": [{"url": "https://api.example.com"}],
  "paths": {
    "/users": {
      "get": {
        "operationId": "listUsers",
        "x-cs-operation-config": {
          "expose_to_workflow": true
        },
        "responses": {"200": {"description": "OK"}}
      }
    }
  }
}
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-8b.json")
assert_json_field "$OUTPUT" '.hookSpecificOutput.permissionDecision' "deny" "3.8b flat expose_to_workflow (static URL) → BLOCK (fallback)"
assert_contains "$OUTPUT" "Must be nested under a" "3.8b error message explains fix"

# 3.9 — nested workflow: key → ALLOW
cleanup
cat > "${TEST_SPEC_PREFIX}-3-9.yaml" <<'EOF'
openapi: "3.0.0"
info:
  title: Test
  version: "1.0"
servers:
  - url: "{domain}/api"
    variables:
      domain:
        description: "API domain"
paths:
  /users:
    get:
      operationId: listUsers
      x-cs-operation-config:
        workflow:
          name: listUsers
          description: List all users
          expose_to_workflow: true
          system: false
      responses:
        '200':
          description: OK
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-9.yaml")
assert_empty "$OUTPUT" "3.9  nested workflow: key → ALLOW"

# 3.10 — no expose_to_workflow at all → ALLOW
cleanup
cat > "${TEST_SPEC_PREFIX}-3-10.yaml" <<'EOF'
openapi: "3.0.0"
info:
  title: Test
  version: "1.0"
servers:
  - url: "{domain}/api"
    variables:
      domain:
        description: "API domain"
paths:
  /users:
    get:
      operationId: listUsers
      responses:
        '200':
          description: OK
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-10.yaml")
assert_empty "$OUTPUT" "3.10 no expose_to_workflow → ALLOW"

# 3.10b — adapter crashes on a missing module → BLOCK with setup instructions
cleanup
cat > "${TEST_SPEC_PREFIX}-3-10b.json" <<'EOF'
{"openapi":"3.0.0","info":{"title":"Test","version":"1.0"},"paths":{}}
EOF
FAKE_HOME_3_10B="$TEST_TMP_DIR/3-10b-home"
FAKE_BIN_3_10B="$TEST_TMP_DIR/3-10b-bin"
mkdir "$FAKE_HOME_3_10B" "$FAKE_BIN_3_10B"
cat > "$FAKE_BIN_3_10B/python3" <<'EOF'
#!/usr/bin/env bash
echo "ModuleNotFoundError: No module named 'yaml'" >&2
exit 1
EOF
chmod +x "$FAKE_BIN_3_10B/python3"
# An empty HOME keeps the hook from finding a real managed venv under
# ~/.cache/claude-code-foundry, which it prefers over python3 on PATH.
OUTPUT=$(HOME="$FAKE_HOME_3_10B" PATH="$FAKE_BIN_3_10B:$PATH" run_spec_hook "${TEST_SPEC_PREFIX}-3-10b.json")
assert_json_field "$OUTPUT" '.hookSpecificOutput.permissionDecision' "deny" "3.10b adapter dependency failure → BLOCK"
assert_contains "$OUTPUT" "ModuleNotFoundError: No module named 'yaml'" "3.10b reports the injected adapter error"
assert_contains "$OUTPUT" "setup-python-venv.sh" "3.10b dependency failure points to the venv setup script"

# 3.10c — Swagger 2.0 JSON → BLOCK and point at the adapter, original spec untouched
cleanup
cat > "${TEST_SPEC_PREFIX}-3-10c.json" <<'EOF'
{"swagger": "2.0", "info": {"title": "Test", "version": "1.0"}, "paths": {}}
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-10c.json")
assert_json_field "$OUTPUT" '.hookSpecificOutput.permissionDecision' "deny" "3.10c Swagger 2.0 JSON → BLOCK"

# The version field is not necessarily in the first 500 bytes or at the start.
JSON=$(jq -n '{info: {title: "Test", description: ("x" * 600)}, swagger: "2.0", paths: {}}')
printf '%s\n' "$JSON" > "${TEST_SPEC_PREFIX}-3-10c-late.json"
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-10c-late.json")
assert_json_field "$OUTPUT" '.hookSpecificOutput.permissionDecision' "deny" "3.10c Swagger 2.0 after long info → BLOCK"
assert_contains "$OUTPUT" ".openapi3 file" "3.10c Swagger block names the converted file to import"
assert_empty "$(ls "${TEST_SPEC_PREFIX}"-3-10c.openapi3.* 2>/dev/null)" "3.10c hook does not run the conversion itself"

# 3.10d — Swagger 2.0 YAML → BLOCK
cleanup
cat > "${TEST_SPEC_PREFIX}-3-10d.yaml" <<'EOF'

swagger: "2.0"
info:
  title: Test
  version: "1.0"
paths: {}
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-10d.yaml")
assert_json_field "$OUTPUT" '.hookSpecificOutput.permissionDecision' "deny" "3.10d Swagger 2.0 YAML → BLOCK"

# 3.10e — operation overrides a path-level param → auto-fixed by moving it down
cleanup
cat > "${TEST_SPEC_PREFIX}-3-10e.json" <<'EOF'
{"openapi": "3.0.0", "info": {"title": "Test", "version": "1.0"}, "paths": {"/users": {
  "parameters": [{"name": "limit", "in": "query", "schema": {"type": "integer", "default": 10}}],
  "get": {"operationId": "listUsers", "parameters": [{"name": "limit", "in": "query", "schema": {"type": "integer", "default": 100}}],
          "responses": {"200": {"description": "OK"}}}}}}
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-10e.json")
assert_contains "$OUTPUT" "Moved path param 'limit'" "3.10e param override → auto-fixed advisory"

# 3.11 — JSON spec: default without enum → auto-fixed
cleanup
cat > "${TEST_SPEC_PREFIX}-3-11.json" <<'EOF'
{
  "openapi": "3.0.0",
  "info": {"title": "Test", "version": "1.0"},
  "servers": [{"url": "{domain}", "variables": {"domain": {"default": "example.com", "description": "API domain"}}}],
  "paths": {}
}
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-11.json")
assert_contains "$OUTPUT" "automatically fixed" "3.11 JSON: default without enum → auto-fixed"

# 3.12 — JSON spec: https:// with variables → auto-fixed
cleanup
cat > "${TEST_SPEC_PREFIX}-3-12.json" <<'EOF'
{
  "openapi": "3.0.0",
  "info": {"title": "Test", "version": "1.0"},
  "servers": [{"url": "https://{domain}/api", "variables": {"domain": {"description": "API domain"}}}],
  "paths": {}
}
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-12.json")
assert_contains "$OUTPUT" "automatically fixed" "3.12 JSON: https:// with variables → auto-fixed"

# 3.13 — JSON spec: flat expose_to_workflow (static URL) → BLOCK via fallback
cleanup
cat > "${TEST_SPEC_PREFIX}-3-13.json" <<'EOF'
{
  "openapi": "3.0.0",
  "info": {"title": "Test", "version": "1.0"},
  "servers": [{"url": "https://api.example.com"}],
  "paths": {
    "/users": {
      "get": {
        "operationId": "listUsers",
        "x-cs-operation-config": {
          "expose_to_workflow": true
        },
        "responses": {"200": {"description": "OK"}}
      }
    }
  }
}
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-13.json")
assert_json_field "$OUTPUT" '.hookSpecificOutput.permissionDecision' "deny" "3.13 JSON: flat expose_to_workflow (static URL) → BLOCK"

# 3.14 — JSON spec: nested workflow key (static URL) → ALLOW
cleanup
cat > "${TEST_SPEC_PREFIX}-3-14.json" <<'EOF'
{
  "openapi": "3.0.0",
  "info": {"title": "Test", "version": "1.0"},
  "servers": [{"url": "https://api.example.com"}],
  "paths": {
    "/users": {
      "get": {
        "operationId": "listUsers",
        "x-cs-operation-config": {
          "workflow": {
            "name": "listUsers",
            "description": "List all users",
            "expose_to_workflow": true,
            "system": false
          }
        },
        "responses": {"200": {"description": "OK"}}
      }
    }
  }
}
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-14.json")
assert_empty "$OUTPUT" "3.14 JSON: nested workflow key (static URL) → ALLOW"

# 3.15 — oauth2 authorizationCode flow → auto-fixed
cleanup
cat > "${TEST_SPEC_PREFIX}-3-15.json" <<'EOF'
{
  "openapi": "3.0.0",
  "info": {"title": "Test", "version": "1.0"},
  "servers": [{"url": "https://api.example.com"}],
  "components": {
    "securitySchemes": {
      "oauth2": {
        "type": "oauth2",
        "flows": {
          "authorizationCode": {
            "authorizationUrl": "/oauth/authorize",
            "tokenUrl": "/oauth/token",
            "scopes": {"read": "Read access"}
          }
        }
      }
    }
  },
  "security": [{"oauth2": []}],
  "paths": {}
}
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-15.json")
assert_contains "$OUTPUT" "automatically fixed" "3.15 oauth2 authorizationCode → auto-fixed"
assert_contains "$OUTPUT" "Removed" "3.15 reports oauth2 removal"

# 3.16 — apiKey in Authorization header with SSWS description → bearerFormat added
cleanup
cat > "${TEST_SPEC_PREFIX}-3-16.json" <<'EOF'
{
  "openapi": "3.0.0",
  "info": {"title": "Test", "version": "1.0"},
  "servers": [{"url": "https://api.example.com"}],
  "components": {
    "securitySchemes": {
      "apiToken": {
        "type": "apiKey",
        "in": "header",
        "name": "Authorization",
        "description": "SSWS {API Token}"
      }
    }
  },
  "security": [{"apiToken": []}],
  "paths": {}
}
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-16.json")
assert_contains "$OUTPUT" "automatically fixed" "3.16 apiKey with SSWS description → bearerFormat added"
assert_contains "$OUTPUT" "Added bearerFormat" "3.16 reports bearerFormat inference"

# 3.17 — Okta-style combined issues (apiKey + oauth2 authCode + https + default) → all auto-fixed
cleanup
cat > "${TEST_SPEC_PREFIX}-3-17.yaml" <<'EOF'
openapi: "3.0.0"
info:
  title: Okta Management API
  version: "5.0.0"
servers:
  - url: "https://{yourOktaDomain}"
    variables:
      yourOktaDomain:
        default: "subdomain.okta.com"
components:
  securitySchemes:
    apiToken:
      type: apiKey
      in: header
      name: Authorization
      description: "SSWS {API Token}"
    oauth2:
      type: oauth2
      flows:
        authorizationCode:
          authorizationUrl: /oauth2/v1/authorize
          tokenUrl: /oauth2/v1/token
          scopes:
            okta.users.read: Read users
security:
  - apiToken: []
  - oauth2: []
paths:
  /api/v1/users:
    get:
      operationId: listUsers
      summary: List users
      responses:
        '200':
          description: OK
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-17.yaml")
assert_contains "$OUTPUT" "automatically fixed" "3.17 Okta-style combined issues → auto-fixed"
assert_contains "$OUTPUT" "Stripped protocol" "3.17 reports protocol stripping"
assert_contains "$OUTPUT" "Removed default" "3.17 reports default removal"
assert_contains "$OUTPUT" "Added bearerFormat" "3.17 reports bearerFormat inference"

# 3.18 — Clean spec (no issues) → ALLOW
cleanup
cat > "${TEST_SPEC_PREFIX}-3-18.json" <<'EOF'
{
  "openapi": "3.0.0",
  "info": {"title": "Test", "version": "1.0"},
  "servers": [{"url": "https://api.example.com"}],
  "components": {
    "securitySchemes": {
      "bearer": {
        "type": "http",
        "scheme": "bearer"
      }
    }
  },
  "security": [{"bearer": []}],
  "paths": {
    "/status": {
      "get": {
        "operationId": "getStatus",
        "responses": {"200": {"description": "OK"}}
      }
    }
  }
}
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-18.json")
assert_empty "$OUTPUT" "3.18 Clean spec (no issues) → ALLOW"

# 3.19 — Duplicate parameters (path-level + operation-level) → auto-fixed
cleanup
cat > "${TEST_SPEC_PREFIX}-3-19.yaml" <<'EOF'
openapi: "3.0.0"
info:
  title: Test
  version: "1.0"
servers:
  - url: "https://api.example.com"
components:
  parameters:
    pathUserId:
      name: userId
      in: path
      required: true
      schema:
        type: string
paths:
  /users/{userId}/subscriptions:
    parameters:
      - $ref: '#/components/parameters/pathUserId'
    get:
      operationId: listSubscriptionsUser
      parameters:
        - name: userId
          in: path
          required: true
          schema:
            type: string
      responses:
        '200':
          description: OK
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-19.yaml")
assert_contains "$OUTPUT" "automatically fixed" "3.19 duplicate params (path + op level) → auto-fixed"
assert_contains "$OUTPUT" "Removed duplicate param" "3.19 reports param dedup"

# 3.20 — Duplicate $ref parameters (same ref at both levels) → auto-fixed
cleanup
cat > "${TEST_SPEC_PREFIX}-3-20.yaml" <<'EOF'
openapi: "3.0.0"
info:
  title: Test
  version: "1.0"
servers:
  - url: "https://api.example.com"
components:
  parameters:
    pathGroupId:
      name: groupId
      in: path
      required: true
      schema:
        type: string
paths:
  /groups/{groupId}/owners:
    parameters:
      - $ref: '#/components/parameters/pathGroupId'
    post:
      operationId: assignGroupOwner
      parameters:
        - $ref: '#/components/parameters/pathGroupId'
      responses:
        '200':
          description: OK
EOF
OUTPUT=$(run_spec_hook "${TEST_SPEC_PREFIX}-3-20.yaml")
assert_contains "$OUTPUT" "automatically fixed" "3.20 duplicate \$ref params → auto-fixed"
assert_contains "$OUTPUT" "Removed duplicate param" "3.20 reports \$ref dedup"

# ---------- Section 3a: PreToolUse — Spec adaptation without PyYAML ----------
#
# A fresh install's python3 has no PyYAML. From #86 (Aug 2026) the hook blocked
# every YAML spec on such machines. These tests run the hook with a fake HOME
# (no managed venv) and a python3 that can't import yaml, then with a fake
# managed venv, so the result doesn't depend on the machine running them.

printf "\n${BOLD}Section 3a: PreToolUse — Spec adaptation without PyYAML${RESET}\n\n"

NOYAML_HOME=$(mktemp -d)
NOYAML_BIN=$(mktemp -d)
REAL_PY=$(command -v python3)
# A python3 that behaves like one without PyYAML: importing yaml raises ImportError.
cat > "$NOYAML_BIN/python3" <<PYEOF
#!/usr/bin/env bash
exec "$REAL_PY" -c 'import sys, runpy; sys.modules["yaml"] = None; sys.argv = sys.argv[1:]; runpy.run_path(sys.argv[0], run_name="__main__")' "\$@"
PYEOF
chmod +x "$NOYAML_BIN/python3"

cat > "${TEST_SPEC_PREFIX}-3a.yaml" <<'EOF'
openapi: "3.0.0"
info:
  title: Test
  version: "1.0"
servers:
  - url: "{domain}"
    variables:
      domain:
        default: "example.com"
        description: "API domain"
paths: {}
EOF

# 3a.1 — no venv, python3 without PyYAML → advisory, not a block. The adapter can't
# read the spec at all, so its other checks (flat expose_to_workflow, 3.8) don't run
# either; the advisory says the spec went in unchecked. With the managed venv (3a.2)
# every check runs.
OUTPUT=$(HOME="$NOYAML_HOME" PATH="$NOYAML_BIN:$PATH" run_spec_hook "${TEST_SPEC_PREFIX}-3a.yaml")
assert_not_contains "$OUTPUT" "BLOCKED" "3a.1 missing PyYAML does not block the import"
assert_contains "$OUTPUT" "isn't installed" "3a.1 says the spec wasn't checked because PyYAML is missing"
assert_contains "$OUTPUT" "setup-python-venv.sh" "3a.1 points to the venv setup script"

# 3a.2 — managed venv present → the hook adapts the spec with the venv's Python.
# The stand-in venv's python3 points PYTHONPATH at the directory PyYAML is
# installed in for the test runner, so it can import yaml however the runner got
# it (a venv, --user, or system packages). The python3 first on PATH still can't.
YAML_DIR=$("$REAL_PY" -c 'import os, yaml; print(os.path.dirname(os.path.dirname(yaml.__file__)))')
mkdir -p "$NOYAML_HOME/.cache/claude-code-foundry/venv/bin"
cat > "$NOYAML_HOME/.cache/claude-code-foundry/venv/bin/python3" <<PYEOF
#!/usr/bin/env bash
PYTHONPATH="$YAML_DIR" exec "$REAL_PY" "\$@"
PYEOF
chmod +x "$NOYAML_HOME/.cache/claude-code-foundry/venv/bin/python3"
OUTPUT=$(HOME="$NOYAML_HOME" PATH="$NOYAML_BIN:$PATH" run_spec_hook "${TEST_SPEC_PREFIX}-3a.yaml")
assert_contains "$OUTPUT" "Removed default" "3a.2 uses the managed venv's Python even when python3 lacks PyYAML"

# 3a.3 — a real adaptation failure still blocks (not swallowed as a PyYAML problem)
rm -f "$NOYAML_HOME/.cache/claude-code-foundry/venv/bin/python3"
# A venv python that fails for another reason, to check that isn't treated as missing PyYAML.
printf '#!/usr/bin/env bash\necho "ERROR: could not parse spec" >&2\nexit 1\n' > "$NOYAML_HOME/.cache/claude-code-foundry/venv/bin/python3"
chmod +x "$NOYAML_HOME/.cache/claude-code-foundry/venv/bin/python3"
OUTPUT=$(HOME="$NOYAML_HOME" PATH="$NOYAML_BIN:$PATH" run_spec_hook "${TEST_SPEC_PREFIX}-3a.yaml")
assert_contains "$OUTPUT" "BLOCKED: OpenAPI adaptation failed" "3a.3 other adaptation failures still block"
assert_not_contains "$OUTPUT" "pip install -r" "3a.3 recovery no longer suggests a bare pip install (fails under PEP 668)"

rm -rf "$NOYAML_HOME" "$NOYAML_BIN" "${TEST_SPEC_PREFIX}-3a.yaml"

# ---------- Section 3b: PreToolUse — Hand-Written OpenAPI Spec Detection ----------

printf "\n${BOLD}Section 3b: PreToolUse — Hand-Written OpenAPI Spec Detection${RESET}\n\n"

# 3b.1 — Write tool with openapi: in YAML file → advisory nudge
cleanup
JSON=$(jq -n '{
  hook_event_name: "PreToolUse",
  tool_name: "Write",
  tool_input: {
    file_path: "/tmp/my-api.yaml",
    content: "openapi: 3.0.3\ninfo:\n  title: My API\npaths:\n  /users:\n    get:\n      summary: List users"
  }
}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_contains "$OUTPUT" "writing an OpenAPI spec from scratch" "3b.1 Write YAML with openapi: → advisory"
assert_contains "$OUTPUT" "Download the real spec" "3b.1 advises downloading vendor spec"

# 3b.2 — Write tool with "openapi" in JSON file → advisory nudge
cleanup
JSON=$(jq -n '{
  hook_event_name: "PreToolUse",
  tool_name: "Write",
  tool_input: {
    file_path: "/tmp/my-api.json",
    content: "{\"openapi\": \"3.0.3\", \"info\": {\"title\": \"My API\"}}"
  }
}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_contains "$OUTPUT" "writing an OpenAPI spec from scratch" "3b.2 Write JSON with openapi → advisory"

# 3b.3 — Write tool with non-spec YAML → no output
cleanup
JSON=$(jq -n '{
  hook_event_name: "PreToolUse",
  tool_name: "Write",
  tool_input: {
    file_path: "/tmp/workflow.yaml",
    content: "name: my-workflow\ndescription: On-demand workflow\ntrigger:\n  name: On demand"
  }
}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_empty "$OUTPUT" "3b.3 Write non-OpenAPI YAML → no output"

# 3b.4 — Write tool with non-YAML file → no output
cleanup
JSON=$(jq -n '{
  hook_event_name: "PreToolUse",
  tool_name: "Write",
  tool_input: {
    file_path: "/tmp/readme.md",
    content: "# My App\nopenapi specs are great"
  }
}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_empty "$OUTPUT" "3b.4 Write non-YAML/JSON file → no output"

# ---------- Section 3c: PreToolUse — Manifest Entrypoint Protection ----------

printf "\n${BOLD}Section 3c: PreToolUse — Manifest Entrypoint Protection${RESET}\n\n"

# 3c.1 — Edit entrypoint in manifest.yml → advisory
cleanup
JSON=$(jq -n '{
  hook_event_name: "PreToolUse",
  tool_name: "Edit",
  tool_input: {
    file_path: "/tmp/okta-users/manifest.yml",
    old_string: "entrypoint: ui/extensions/okta-users-ext/src/dist/index.html",
    new_string: "entrypoint: src/dist/index.html"
  }
}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_contains "$OUTPUT" "Do NOT edit path or entrypoint" "3c.1 Edit entrypoint in manifest.yml → advisory"

# 3c.2 — Edit path for ui/extensions in manifest.yml → advisory
cleanup
JSON=$(jq -n '{
  hook_event_name: "PreToolUse",
  tool_name: "Edit",
  tool_input: {
    file_path: "/tmp/okta-users/manifest.yml",
    old_string: "path: ui/extensions/okta-users-ext/src/dist",
    new_string: "path: ui/extensions/okta-users-ext/dist"
  }
}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_contains "$OUTPUT" "Do NOT edit path or entrypoint" "3c.2 Edit extension path in manifest.yml → advisory"

# 3c.3 — Edit unrelated field in manifest.yml → no output
cleanup
JSON=$(jq -n '{
  hook_event_name: "PreToolUse",
  tool_name: "Edit",
  tool_input: {
    file_path: "/tmp/okta-users/manifest.yml",
    old_string: "description: Old description",
    new_string: "description: New description"
  }
}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_empty "$OUTPUT" "3c.3 Edit description in manifest.yml → no output"

# 3c.4 — Edit entrypoint in non-manifest file → no output
cleanup
JSON=$(jq -n '{
  hook_event_name: "PreToolUse",
  tool_name: "Edit",
  tool_input: {
    file_path: "/tmp/okta-users/vite.config.js",
    old_string: "entrypoint: old",
    new_string: "entrypoint: new"
  }
}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_empty "$OUTPUT" "3c.4 Edit entrypoint in non-manifest file → no output"

# ---------- Section 4: PreToolUse — Marker File Advisory ----------

printf "\n${BOLD}Section 4: PreToolUse — Marker File Advisory${RESET}\n\n"

# 4.1 — Marker exists, tool is Skill → no output, marker deleted
cleanup
echo "$$" > "$MARKER"
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Skill", tool_input: {skill: "crowdstrike-falcon-foundry:development-workflow"}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_empty "$OUTPUT" "4.1  Skill tool → no output"
assert_marker_not_exists "4.1  Skill tool → marker deleted"

# 4.2 — Marker exists, tool is Bash (non-foundry) → advisory context
cleanup
echo "$$" > "$MARKER"
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "ls -la"}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_contains "$OUTPUT" "Foundry plugin reminder" "4.2  Bash (non-foundry) → advisory"

# 4.3 — Marker exists, tool is Read → advisory context
cleanup
echo "$$" > "$MARKER"
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Read", tool_input: {file_path: "/tmp/foo"}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_contains "$OUTPUT" "Foundry plugin reminder" "4.3  Read tool → advisory"

# 4.4 — No marker, tool is Bash → no output
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "ls -la"}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_empty "$OUTPUT" "4.4  No marker, Bash → no output"

# 4.5 — Reminder fires once per detected prompt, not on every tool call
cleanup
echo "$$" > "$MARKER"
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "ls"}}')
run_hook "$HOOK" "$JSON" >/dev/null
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_empty "$OUTPUT" "4.5  Second tool call → no repeated reminder"

# 4.6 — A new prompt that doesn't match clears a leftover marker
cleanup
echo "$$" > "$MARKER"
JSON=$(jq -n '{hook_event_name: "UserPromptSubmit", prompt: "what time is it"}')
run_hook "$HOOK" "$JSON" >/dev/null
assert_marker_not_exists "4.6  Non-matching prompt → leftover marker cleared"

# 4.7 — Another session's marker doesn't leak into this one
cleanup
rm -f "$MARKER-other-session" "$MARKER-this-session"
echo "$$" > "$MARKER-other-session"
JSON=$(jq -n '{hook_event_name: "PreToolUse", session_id: "this-session", tool_name: "Bash", tool_input: {command: "ls"}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_empty "$OUTPUT" "4.7  Marker from another session → no reminder"
assert_contains "$([ -f "$MARKER-other-session" ] && echo present)" "present" "4.7  Other session's marker left alone"
rm -f "$MARKER-other-session"

# 4.8 — Same-session round trip: the prompt writes the scoped marker and the
# next tool call in that session reads it
cleanup
rm -f "$MARKER-rt-session"
JSON=$(jq -n '{hook_event_name: "UserPromptSubmit", session_id: "rt-session", prompt: "Create a Foundry app with a UI extension that lists detections"}')
CLAUDE_PLUGIN_ROOT="$(pwd)" run_hook "$HOOK" "$JSON" >/dev/null
assert_contains "$([ -f "$MARKER-rt-session" ] && echo present)" "present" "4.8  Prompt with session_id → scoped marker written"
assert_marker_not_exists "4.8  Prompt with session_id → unscoped marker not written"
JSON=$(jq -n '{hook_event_name: "PreToolUse", session_id: "rt-session", tool_name: "Bash", tool_input: {command: "ls"}}')
OUTPUT=$(run_hook "$HOOK" "$JSON")
assert_contains "$OUTPUT" "Foundry plugin reminder" "4.8  Same session's tool call → reminder"
assert_contains "$([ -f "$MARKER-rt-session" ] || echo gone)" "gone" "4.8  Reminder consumes the scoped marker"
rm -f "$MARKER-rt-session"

# ---------- Section 5: Superpowers Bridge ----------

printf "\n${BOLD}Section 5: Superpowers Bridge${RESET}\n\n"

# 5.1 — superpowers:brainstorming → redirect
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Skill", tool_input: {skill: "superpowers:brainstorming"}}')
OUTPUT=$(run_hook "$BRIDGE" "$JSON")
assert_contains "$OUTPUT" "stop brainstorming and invoke crowdstrike-falcon-foundry:development-workflow" "5.1  superpowers:brainstorming → redirect"

# 5.2 — brainstorming (short form) → redirect
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Skill", tool_input: {skill: "brainstorming"}}')
OUTPUT=$(run_hook "$BRIDGE" "$JSON")
assert_contains "$OUTPUT" "stop brainstorming and invoke crowdstrike-falcon-foundry:development-workflow" "5.2  brainstorming (short form) → redirect"
assert_contains "$OUTPUT" "For any other task, continue with brainstorming" "5.2  brainstorming redirect is scoped to Foundry work"

# 5.3 — superpowers:writing-plans → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Skill", tool_input: {skill: "superpowers:writing-plans"}}')
OUTPUT=$(run_hook "$BRIDGE" "$JSON")
assert_contains "$OUTPUT" "FOUNDRY PLUGIN INSTALLED" "5.3  writing-plans → advisory"

# 5.4 — superpowers:executing-plans → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Skill", tool_input: {skill: "superpowers:executing-plans"}}')
OUTPUT=$(run_hook "$BRIDGE" "$JSON")
assert_contains "$OUTPUT" "FOUNDRY PLUGIN INSTALLED" "5.4  executing-plans → advisory"

# 5.5 — superpowers:test-driven-development → no output
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Skill", tool_input: {skill: "superpowers:test-driven-development"}}')
OUTPUT=$(run_hook "$BRIDGE" "$JSON")
assert_empty "$OUTPUT" "5.5  test-driven-development → no output"

# 5.6 — crowdstrike-falcon-foundry:development-workflow → no output
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Skill", tool_input: {skill: "crowdstrike-falcon-foundry:development-workflow"}}')
OUTPUT=$(run_hook "$BRIDGE" "$JSON")
assert_empty "$OUTPUT" "5.6  foundry skill → no output"

# ---------- Section 6: CLI Guard — --no-prompt Enforcement ----------

printf "\n${BOLD}Section 6: CLI Guard — --no-prompt Enforcement${RESET}\n\n"

# 6.1 — foundry apps create without --no-prompt → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps create --name test"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.1  apps create without --no-prompt → advisory"
assert_not_contains "$OUTPUT" "deny" "6.1  no deny (advisory only)"

# 6.2 — foundry apps create with --no-prompt → no output (name confirm disabled for isolation)
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps create --name test --no-prompt"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.2  apps create with --no-prompt → pass"

# 6.3 — foundry apps deploy takes --no-prompt like every other command
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps deploy --change-type Patch --change-log \"bugfix\""}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.3  apps deploy without --no-prompt → advisory"

JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps deploy --change-type Patch --change-log \"bugfix\" --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.3  apps deploy with every flag → pass"

# 6.3b — foundry apps deploy without --change-type → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps deploy --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --change-type" "6.3b apps deploy without --change-type → advisory"

# 6.3c — foundry apps deploy without --change-log → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps deploy --change-type Patch --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --change-log" "6.3c apps deploy without --change-log → advisory"

# 6.3d — apps deploy with only --no-prompt → --change-type advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps deploy --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --change-type" "6.3d apps deploy without --change-type → advisory"

# 6.3e — commands outside the old allow-list need --no-prompt too, and the
# five whose --help doesn't list it are exempt
for cmd in "foundry ui navigation add --name Home --path / --ref pages.home" \
           "foundry auth scopes add --scopes hosts:read" \
           "foundry workflows actions view --name \"Send email\"" \
           "foundry rtr-scripts run --script-name x --hostname h"; do
  cleanup
  JSON=$(jq -n --arg c "$cmd" '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
  OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
  assert_contains "$OUTPUT" "missing --no-prompt" "6.3e ${cmd%% --*} without --no-prompt → advisory"
done
for cmd in "foundry apps list" "foundry apps list-deployments" "foundry ui extensions list-sockets" \
           "foundry login" "foundry version" "foundry completion bash" "foundry help"; do
  cleanup
  JSON=$(jq -n --arg c "$cmd" '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
  OUTPUT=$(run_hook "$GUARD" "$JSON")
  assert_empty "$OUTPUT" "6.3e ${cmd} (no --no-prompt flag) → pass"
done

# 6.4 — foundry ui pages create without --no-prompt → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry ui pages create --name MyPage --from-template React"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.4  ui pages create without --no-prompt → advisory"

# 6.5 — foundry functions create with --no-prompt → no output (name confirm disabled for isolation)
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry functions create --name myfunc --language python --no-prompt"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.5  functions create with --no-prompt → pass"

# 6.6 — mkdir api-integrations → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "mkdir -p api-integrations"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Manual creation" "6.6  mkdir api-integrations → advisory"
assert_not_contains "$OUTPUT" "deny" "6.6  no deny (advisory only)"

# 6.6a — mkdir of an unrelated dir chained to a command that mentions api-integrations → no output
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "mkdir -p /tmp/okta-spec && python3 skills/api-integrations/scripts/adapt_spec_for_foundry.py /tmp/okta-spec/Okta.yaml"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.6a mkdir /tmp dir && script under api-integrations/ → pass"

# 6.6b — chained mkdir that does create app structure → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "cd my-app && mkdir -p workflows"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Manual creation" "6.6b cd && mkdir workflows → advisory"

# 6.7 — touch manifest.yml → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "touch manifest.yml"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Manual creation" "6.7  touch manifest.yml → advisory"

# 6.8 — echo > manifest.yml → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "echo \"name: test\" > manifest.yml"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Manual creation" "6.8  echo > manifest.yml → advisory"

# 6.8a — manifest.yml as a write target (cp, printf >, tee, nested path) → advisory
for cmd in "cp /tmp/x.yml manifest.yml" "printf 'name: x' > manifest.yml" "echo x | tee manifest.yml" \
           "mkdir my-app && touch my-app/manifest.yml" "mkdir -p ./workflows" \
           "mkdir -p \"functions\"" "mkdir -p 'workflows'" "echo x > \"manifest.yml\"" \
           $'cat <<\'EOF\' > manifest.yml\nname: x\nEOF'; do
  cleanup
  JSON=$(jq -n --arg c "$cmd" '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
  OUTPUT=$(run_hook "$GUARD" "$JSON")
  assert_contains "$OUTPUT" "Manual creation" "6.8a ${cmd} → advisory"
done

# 6.8b — reading manifest.yml, or names that only look like app structure → pass
for cmd in "cat manifest.yml > /tmp/manifest.yml.bak" "cp manifest.yml /tmp/backup.yml" \
           "mkdir -p .github/workflows" "mkdir -p src/components/ui" \
           "python3 -c 'import os; os.system(\"mkdir functions\")'" \
           "git commit -m \"touch manifest.yml later\"" \
           $'cat > notes.md <<\'EOF\'\nmkdir functions\nEOF'; do
  cleanup
  JSON=$(jq -n --arg c "$cmd" '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
  OUTPUT=$(run_hook "$GUARD" "$JSON")
  assert_empty "$OUTPUT" "6.8b ${cmd} → pass"
done

# 6.9 — normal bash command → no output
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "ls -la"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.9  normal command → pass"

# 6.10 — non-Bash tool → no output
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Read", tool_input: {file_path: "/tmp/foo"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.10 non-Bash tool → pass"

# 6.11 — foundry login (no --no-prompt needed) → no output
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry login"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.11 foundry login → pass (no --no-prompt needed)"

# 6.12 — foundry apps release with --no-prompt → no output
# release requires --no-prompt for non-interactive operation
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps release --deployment-id abc123 --change-type Patch --notes \"initial release\" --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.12 apps release with --no-prompt → pass"

# 6.13 — foundry rtr-scripts create without --no-prompt → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry rtr-scripts create --name myscript"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.13 rtr-scripts create without --no-prompt → advisory"

# 6.14 — foundry profile create without --no-prompt → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry profile create --name us-2"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.14 profile create without --no-prompt → advisory"

# 6.15 — foundry workflows create without --no-prompt → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry workflows create --name my-wf --spec /tmp/wf.yaml"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.15 workflows create without --no-prompt → advisory"

# 6.16 — foundry api-integrations create without --no-prompt → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry api-integrations create --name X --spec /tmp/spec.yaml"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.16 api-integrations create without --no-prompt → advisory"

# 6.17 — foundry ui extensions create without --sockets → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry ui extensions create --name my-ext --from-template React --no-prompt"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --sockets" "6.17 ui extensions create without --sockets → advisory"

# 6.18 — foundry ui extensions create with --sockets → pass (name confirm disabled for isolation)
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry ui extensions create --name my-ext --from-template React --sockets \"activity.detections.details\" --no-prompt"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.18 ui extensions create with --sockets → pass"

# 6.18k — every problem in one call comes back in one advisory, as one JSON object
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry ui extensions create --name my-ext --from-template React"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.18k missing --no-prompt and --sockets → names --no-prompt"
assert_contains "$OUTPUT" "missing --sockets" "6.18k missing --no-prompt and --sockets → names --sockets"
assert_equal "$(printf '%s' "$OUTPUT" | jq -s 'length')" "1" "6.18k two messages → one JSON object"
LAST=$(printf '%s' "$OUTPUT" | jq -r '.hookSpecificOutput.additionalContext' | awk 'NF{l=$0} END{print l}')
assert_contains "$LAST" "STOP — Confirm the resource name" "6.18k name confirmation comes last"

# 6.18l — agents create reminders: build order with --knowledge-bases, prompt fallback with --system-prompt
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry agents create --name \"Triage Agent\" --system-prompt /tmp/p.md --no-prompt"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "falls back to treating its value as inline prompt text" "6.18l --system-prompt alone → fallback note"
assert_not_contains "$OUTPUT" "Build order reminder" "6.18l no --knowledge-bases → no build order reminder"

JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry agents create --name \"Triage Agent\" --knowledge-bases \"Runbook Docs\" --no-prompt"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Build order reminder" "6.18l --knowledge-bases → build order reminder"

JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry agents create --name \"Tool Agent\" --expose-agent-as-tool --no-prompt"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "requires --input-schema" "6.18l --expose-agent-as-tool without --input-schema → advisory"

# 6.18a — foundry ui extensions create with invalid socket ID → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry ui extensions create --name my-ext --from-template React --sockets \"activity.hosts.details\" --no-prompt"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Invalid socket ID" "6.18a invalid socket ID → advisory"

JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry ui extensions create --name my-ext --from-template React --sockets=hosts.host.panel --no-prompt"}}')
SOCKET_STATUS=0
printf '%s\n' "$JSON" | FOUNDRY_SKIP_NAME_CONFIRM=1 "$GUARD" >/dev/null || SOCKET_STATUS=$?
assert_equal "$SOCKET_STATUS" "0" "6.18a equals-form socket flag → hook exits successfully"

JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry ui extensions create --name my-ext --from-template React --sockets=activity.hosts.details --no-prompt"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Invalid socket ID" "6.18a invalid equals-form socket → advisory"

# 6.18j — commands split with backslash continuations, as the skills write them
cleanup
JSON=$(jq -n --arg c $'foundry functions create --name my-fn --language python \\\n  --handler-name process --no-prompt' '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.18j continued line with --no-prompt → pass"

JSON=$(jq -n --arg c $'foundry functions create --name my-fn \\\n  --language python' '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.18j continued line without --no-prompt → advisory"

JSON=$(jq -n --arg c $'foundry apps deploy \\\n  --change-type Major --change-log "Initial deployment" --no-prompt' '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.18j continued deploy reads --change-type → pass"

JSON=$(jq -n --arg c $'foundry ui extensions create --name my-ext --from-template React \\\n  --sockets "activity.hosts.details" --no-prompt' '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Invalid socket ID" "6.18j continued line still checks --sockets"

JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry ui extensions create --name my-ext --from-template React --sockets hosts.host.panel,xdr.cases.panel --no-prompt"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.18a comma-separated valid sockets → pass"

# 6.18b — foundry ui extensions create with hosts.host.panel → pass
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry ui extensions create --name my-ext --from-template React --sockets \"hosts.host.panel\" --no-prompt"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.18b valid socket hosts.host.panel → pass"

# 6.18c — foundry ui extensions create with xdr.cases.panel → pass
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry ui extensions create --name my-ext --from-template React --sockets \"xdr.cases.panel\" --no-prompt"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.18c valid socket xdr.cases.panel → pass"

# 6.18d — foundry ui extensions create with xdr.cases.details (CLI 2.1.2+) → pass
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry ui extensions create --name my-ext --from-template React --sockets \"xdr.cases.details\" --no-prompt"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.18d valid socket xdr.cases.details → pass"

# 6.18e — --help on a create command needs neither --no-prompt nor --sockets → pass
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry ui extensions create --help"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.18e ui extensions create --help → pass"

# 6.18f — -h on agents create → pass
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry agents create -h | grep schema"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.18f agents create -h → pass"

# 6.18g — a help call chained with a real command still checks the real one
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps validate --help && foundry apps validate"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.18g help chained with apps validate → advisory"

# 6.18h — foundry apps logs (CLI 2.1.2+) without --no-prompt → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps logs --level error --since 168h"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.18h apps logs without --no-prompt → advisory"

# 6.18i — foundry apps logs with --no-prompt → pass
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps logs --deployment-id abc123 --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.18i apps logs with --no-prompt → pass"

# 6.19 — foundry apps validate without --no-prompt → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps validate"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.19 apps validate without --no-prompt → advisory"

# 6.20 — foundry apps validate with --no-prompt → no output
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps validate --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.20 apps validate with --no-prompt → pass"

# 6.21 — foundry functions exec without --no-prompt → advisory
cleanup
JSON=$(jq -n --arg cmd "foundry functions exec --handler my_handler '{\"key\": \"value\"}'" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.21 functions exec without --no-prompt → advisory"

# 6.22 — foundry functions exec with --no-prompt → pass
cleanup
JSON=$(jq -n --arg cmd "foundry functions exec --handler my_handler '{\"key\": \"value\"}' --no-prompt" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.22 functions exec with --no-prompt → pass"

# 6.23 — foundry functions test without --no-prompt → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry functions test"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.23 functions test without --no-prompt → advisory"

# 6.24 — foundry functions test with --no-prompt → pass
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry functions test --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.24 functions test with --no-prompt → pass"

# 6.25 — foundry functions logs without --no-prompt → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry functions logs exec-abc123"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.25 functions logs without --no-prompt → advisory"

# 6.26 — foundry functions logs with --no-prompt → pass
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry functions logs exec-abc123 --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.26 functions logs with --no-prompt → pass"

# 6.27 — foundry functions exec list without --no-prompt → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry functions exec list"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.27 functions exec list without --no-prompt → advisory"

# 6.28 — foundry functions exec status without --no-prompt → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry functions exec status exec-abc123"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.28 functions exec status without --no-prompt → advisory"

# 6.29 — foundry functions exec status with --no-prompt → pass
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry functions exec status exec-abc123 --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.29 functions exec status with --no-prompt → pass"

# 6.30 — foundry functions create with --no-prompt still passes (regression)
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry functions create --name myfunc --language python --no-prompt"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.30 functions create with --no-prompt → pass (regression)"

# 6.30b — one command's --no-prompt must not satisfy another in the same chain
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps validate --no-prompt && foundry functions create --name Demo --language python"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.30b chained create without --no-prompt → advisory"

# 6.30c — every chained command has --no-prompt → pass
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps validate --no-prompt && foundry functions create --name Demo --language python --no-prompt"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.30c chained commands all with --no-prompt → pass"

# 6.30d — deploy flags are checked per deploy, not across the chain
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps deploy --change-type Patch --change-log \"a\" --no-prompt; foundry apps deploy --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --change-type" "6.30d second deploy without flags → advisory"

# 6.30e — a chained ui extensions create without --sockets → advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry ui extensions create --name a --from-template React --sockets hosts.host.panel --no-prompt && foundry ui extensions create --name b --from-template React --no-prompt"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --sockets" "6.30e chained extension create without --sockets → advisory"

# 6.30f — a heredoc body of several lines is text, not commands, and a real
# command after it is still checked
cleanup
JSON=$(jq -n --arg c $'cat > README.md <<\'EOF\'\n# Setup\nfoundry apps create --name demo\nEOF' '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "6.30f multi-line heredoc mentioning foundry apps create → pass"

JSON=$(jq -n --arg c $'cat > a.md <<EOF\nx\ny\nEOF\nfoundry apps create --name demo' '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.30f command after a multi-line heredoc → advisory"

# 6.31-6.35 — Foundry CLI text that isn't a Foundry command → no advisory
GUARD_NON_CLI_NAMES=(
  "6.31 git commit -m mentioning foundry apps create → pass"
  "6.32 git commit heredoc mentioning foundry functions exec → pass"
  "6.33 grep for a quoted foundry command → pass"
  "6.34 echo of foundry text, then a real foundry login → pass"
)
GUARD_NON_CLI_CMDS=(
  'git commit -m "Fix orchestrator so foundry apps create runs first"'
  "$(printf 'git commit -m "$(cat <<'"'"'EOF'"'"'\nRun foundry functions exec after deploy\nEOF\n)"')"
  "grep -rn 'foundry apps create' skills/"
  'echo "foundry apps create --name x"; foundry login'
)
for i in "${!GUARD_NON_CLI_CMDS[@]}"; do
  cleanup
  JSON=$(jq -n --arg c "${GUARD_NON_CLI_CMDS[$i]}" '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
  OUTPUT=$(run_hook "$GUARD" "$JSON")
  assert_empty "$OUTPUT" "${GUARD_NON_CLI_NAMES[$i]}"
done

# 6.35 — A real foundry command after cd, with env vars, still gets checked
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "cd my-app && FOO=1 foundry apps validate"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.35 cd && env foundry apps validate → advisory"

# 6.38 — A quoted --no-prompt in another command does not satisfy a real foundry command
cleanup
JSON=$(jq -n --arg c 'git commit -m "add --no-prompt to the docs" && foundry apps validate' '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.38 quoted --no-prompt elsewhere → advisory"

# 6.39 — Name confirmation reads --name from the foundry command, not a commit message
cleanup
JSON=$(jq -n --arg c 'git commit -m "use --name decoy" && foundry apps create --name real --no-prompt' '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "named \\\"real\\\"" "6.39 name confirmation uses the foundry --name"

# 6.39b — in a chain, the name comes from the create command, not an earlier foundry command
cleanup
JSON=$(jq -n --arg c 'foundry profile activate --name prod --no-prompt && foundry apps create --name myapp --no-prompt --no-git' '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "named \\\"myapp\\\"" "6.39b chained create uses its own --name"

# 6.39c — a create and a delete in one command each get their own confirmation
cleanup
JSON=$(jq -n --arg c 'foundry apps create --name Test --no-prompt && foundry agents delete --name Actual --no-prompt' '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "resource named \\\"Test\\\"" "6.39c chained create+delete confirms the create name"
assert_contains "$OUTPUT" "AI artifact \\\"Actual\\\"" "6.39c chained create+delete confirms the delete name"

# 6.39d — a foundry line inside a heredoc doesn't supply the name
cleanup
JSON=$(jq -n --arg c $'cat <<\'EOF\'\nfoundry apps create --name Fake --no-prompt\nEOF\nfoundry apps create --name Real --no-prompt' '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "named \\\"Real\\\"" "6.39d heredoc text doesn't supply the name"
assert_not_contains "$OUTPUT" "Fake" "6.39d heredoc name isn't confirmed"

# 6.3f — deploy flags that need no change metadata, and -c as --change-log
for cmd in "foundry apps deploy --diff-only --no-prompt" "foundry apps deploy --re-deploy --no-prompt" \
           "foundry apps deploy -c \"fix it up\" --change-type Patch --no-prompt"; do
  cleanup
  JSON=$(jq -n --arg c "$cmd" '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
  OUTPUT=$(run_hook "$GUARD" "$JSON")
  assert_empty "$OUTPUT" "6.3f ${cmd} → pass"
done
assert_not_contains "$OUTPUT" "decoy" "6.39 name confirmation ignores the commit message"

# 6.36 — Legacy backtick command substitution is split without making the hook
# script itself syntactically invalid.
cleanup
JSON=$(jq -n --arg c 'echo `foundry apps validate`' '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.36 backtick command substitution → advisory"

# 6.37 — Cursor's shell tool is Shell, and its advisories use additional_context.
cleanup
JSON=$(jq -n '{hook_event_name: "preToolUse", tool_name: "Shell", tool_input: {command: "foundry apps validate"}}')
OUTPUT=$(CURSOR_PLUGIN_ROOT="$(pwd)" run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "missing --no-prompt" "6.37 Cursor Shell tool → advisory"
assert_contains "$OUTPUT" "\"additional_context\"" "6.37 Cursor Shell tool → additional_context"
assert_not_contains "$OUTPUT" "hookSpecificOutput" "6.37 Cursor Shell tool → no Claude hookSpecificOutput"

# =============================================
# Section 7: Skill Description Validation
# =============================================
printf "\n${BOLD}--- Section 7: Skill Description Validation ---${RESET}\n\n"

SKILL_DIR="./skills"

# 7.1 — All descriptions include triggering guidance
# Accepts either: "This skill should be used when" (v1) or "TRIGGER when" (v2 Anthropic pattern)
for skill_dir in "$SKILL_DIR"/*/; do
  SKILL_FILE="$skill_dir/SKILL.md"
  if [ ! -f "$SKILL_FILE" ]; then continue; fi
  SKILL_NAME=$(basename "$skill_dir")
  DESC=$(grep '^description:' "$SKILL_FILE" | head -1 | sed 's/^description: *//')
  TOTAL=$((TOTAL + 1))
  if echo "$DESC" | grep -qE "^This skill should be used when|TRIGGER when"; then
    PASS=$((PASS + 1))
    printf "${GREEN}  PASS${RESET} 7.1 %s has triggering guidance\n" "$SKILL_NAME"
  else
    FAIL=$((FAIL + 1))
    printf "${RED}  FAIL${RESET} 7.1 %s description should include 'This skill should be used when' or 'TRIGGER when'\n" "$SKILL_NAME"
    printf "       got: %.100s\n" "$DESC"
  fi
done

# 7.2 — All descriptions include quoted trigger phrases
for skill_dir in "$SKILL_DIR"/*/; do
  SKILL_FILE="$skill_dir/SKILL.md"
  if [ ! -f "$SKILL_FILE" ]; then continue; fi
  SKILL_NAME=$(basename "$skill_dir")
  DESC=$(grep '^description:' "$SKILL_FILE" | head -1 | sed 's/^description: *//')
  TOTAL=$((TOTAL + 1))
  if echo "$DESC" | grep -qE '"[^"]+"|`[^`]+`'; then
    PASS=$((PASS + 1))
    printf "${GREEN}  PASS${RESET} 7.2 %s has quoted trigger phrases\n" "$SKILL_NAME"
  else
    FAIL=$((FAIL + 1))
    printf "${RED}  FAIL${RESET} 7.2 %s description should include quoted trigger phrases\n" "$SKILL_NAME"
  fi
done

# 7.3 — No description exceeds 1024 characters
for skill_dir in "$SKILL_DIR"/*/; do
  SKILL_FILE="$skill_dir/SKILL.md"
  if [ ! -f "$SKILL_FILE" ]; then continue; fi
  SKILL_NAME=$(basename "$skill_dir")
  DESC=$(grep '^description:' "$SKILL_FILE" | head -1 | sed 's/^description: *//')
  DESC_LEN=${#DESC}
  TOTAL=$((TOTAL + 1))
  if [ "$DESC_LEN" -le 1024 ]; then
    PASS=$((PASS + 1))
    printf "${GREEN}  PASS${RESET} 7.3 %s description length (%d chars)\n" "$SKILL_NAME" "$DESC_LEN"
  else
    FAIL=$((FAIL + 1))
    printf "${RED}  FAIL${RESET} 7.3 %s description exceeds 1024 chars (%d chars)\n" "$SKILL_NAME" "$DESC_LEN"
  fi
done

# =============================================
# Section 8: CLI Guard — Name Confirmation
# =============================================
printf "\n${BOLD}--- Section 8: CLI Guard — Name Confirmation ---${RESET}\n\n"

# 8.1 — foundry apps create with --name → name confirmation advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps create --name \"my-app\" --no-prompt --no-git"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Confirm the resource name" "8.1  apps create → name confirmation advisory"
assert_contains "$OUTPUT" "my-app" "8.1  advisory includes the resource name"

# 8.2 — foundry functions create with --name → name confirmation advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry functions create --name my-func --language python --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Confirm the resource name" "8.2  functions create → name confirmation advisory"
assert_contains "$OUTPUT" "my-func" "8.2  advisory includes function name"

# 8.3 — foundry collections create with --name → name confirmation advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry collections create --name my_col --schema /tmp/s.json --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Confirm the resource name" "8.3  collections create → name confirmation advisory"
assert_contains "$OUTPUT" "my_col" "8.3  advisory includes collection name"

# 8.4 — FOUNDRY_SKIP_NAME_CONFIRM=1 → bypasses confirmation
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps create --name \"my-app\" --no-prompt --no-git"}}')
OUTPUT=$(FOUNDRY_SKIP_NAME_CONFIRM=1 run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "8.4  FOUNDRY_SKIP_NAME_CONFIRM=1 → no advisory"

# 8.5 — foundry apps deploy (no --name) → no confirmation
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps deploy --change-type Patch --change-log \"fix\" --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "8.5  apps deploy → no name confirmation"

# 8.6 — foundry workflows create with --name → name confirmation advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry workflows create --name \"My Workflow\" --spec /tmp/wf.yaml --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Confirm the resource name" "8.6  workflows create → name confirmation advisory"
assert_contains "$OUTPUT" "My Workflow" "8.6  advisory includes workflow name"

# 8.7 — foundry api-integrations create with --name → name confirmation advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry api-integrations create --name MyApi --spec /tmp/spec.yaml --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Confirm the resource name" "8.7  api-integrations create → name confirmation advisory"
assert_contains "$OUTPUT" "MyApi" "8.7  advisory includes API integration name"

# 8.8 — create without --name → no confirmation (no name to confirm)
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps create --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "8.8  create without --name → no confirmation"

# 8.9 — --name=value syntax (equals sign) → name confirmation advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps create --name=my-app --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Confirm the resource name" "8.9  --name=value syntax → name confirmation advisory"
assert_contains "$OUTPUT" "my-app" "8.9  advisory includes name from equals syntax"

# 8.10 — --name followed by a flag (no actual value) → no confirmation
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps create --name --no-prompt --no-git"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "8.10 --name followed by flag → no false positive"

# 8.11 — single-quoted name with spaces → name confirmation advisory
cleanup
JSON=$(jq -n --arg cmd "foundry workflows create --name 'My Workflow' --spec /tmp/wf.yaml --no-prompt" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Confirm the resource name" "8.11 single-quoted name → name confirmation advisory"
assert_contains "$OUTPUT" "My Workflow" "8.11 advisory includes single-quoted name"

# 8.12 — foundry profile create → NO name confirmation (local config, not a resource)
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry profile create --name us-2 --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "8.12 profile create → no name confirmation (local config)"

# 8.13 — foundry ui pages create with --name → name confirmation advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry ui pages create --name my-page --from-template React --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Confirm the resource name" "8.13 ui pages create → name confirmation advisory"
assert_contains "$OUTPUT" "my-page" "8.13 advisory includes page name"

# 8.14 — foundry ui extensions create with --name → name confirmation advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry ui extensions create --name my-ext --from-template React --sockets \"activity.detections.details\" --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Confirm the resource name" "8.14 ui extensions create → name confirmation advisory"
assert_contains "$OUTPUT" "my-ext" "8.14 advisory includes extension name"

# 8.15 — --name="value" (equals with double quotes) → name confirmation advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps create --name=\"my-app\" --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Confirm the resource name" "8.15 --name=\"value\" syntax → name confirmation advisory"
assert_contains "$OUTPUT" "my-app" "8.15 advisory includes name from equals+quotes"

# 8.16 — foundry rtr-scripts create with --name → name confirmation advisory
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry rtr-scripts create --name my-script --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_contains "$OUTPUT" "Confirm the resource name" "8.16 rtr-scripts create → name confirmation advisory"
assert_contains "$OUTPUT" "my-script" "8.16 advisory includes rtr-script name"

# 8.17 — --name="" (equals with empty double quotes) → no confirmation
cleanup
JSON=$(jq -n '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "foundry apps create --name=\"\" --no-prompt"}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "8.17 --name=\"\" (empty) → no confirmation"

# 8.18 — --name='' (equals with empty single quotes) → no confirmation
cleanup
JSON=$(jq -n --arg cmd "foundry apps create --name='' --no-prompt" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $cmd}}')
OUTPUT=$(run_hook "$GUARD" "$JSON")
assert_empty "$OUTPUT" "8.18 --name='' (empty) → no confirmation"

# =============================================
# Section 9: SessionStart Hook — foundry-session-start.sh
# =============================================
printf "\n${BOLD}--- Section 9: SessionStart Hook — foundry-session-start.sh ---${RESET}\n\n"

ENV_HOOK="./hooks/foundry-session-start.sh"

# 9.1 — Warns when CLI version is below minimum
cleanup
FAKE_BIN=$(mktemp -d)
cat > "$FAKE_BIN/foundry" << 'FEOF'
#!/usr/bin/env bash
echo "foundry 1.9.3 (git: abc123) build_date: 2026-01-01T00:00:00Z"
FEOF
chmod +x "$FAKE_BIN/foundry"
OUTPUT=$(PATH="$FAKE_BIN:$PATH" bash "$ENV_HOOK" 2>&1)
assert_contains "$OUTPUT" "IMPORTANT" "9.1  warns when CLI version is below minimum (1.9.3 < 2.1.3)"
rm -rf "$FAKE_BIN"

# 9.2 — No warning when CLI version meets minimum
cleanup
FAKE_BIN=$(mktemp -d)
cat > "$FAKE_BIN/foundry" << 'FEOF'
#!/usr/bin/env bash
echo "foundry 2.1.3 (git: abc123) build_date: 2026-12-03T00:00:00Z"
FEOF
chmod +x "$FAKE_BIN/foundry"
OUTPUT=$(PATH="$FAKE_BIN:$PATH" bash "$ENV_HOOK" 2>&1)
assert_empty "$OUTPUT" "9.2  no warning when CLI version meets minimum (2.1.3 = 2.1.3)"
rm -rf "$FAKE_BIN"

# 9.3 — No warning when CLI version exceeds minimum
cleanup
FAKE_BIN=$(mktemp -d)
cat > "$FAKE_BIN/foundry" << 'FEOF'
#!/usr/bin/env bash
echo "foundry 2.2.0 (git: abc123) build_date: 2026-09-01T00:00:00Z"
FEOF
chmod +x "$FAKE_BIN/foundry"
OUTPUT=$(PATH="$FAKE_BIN:$PATH" bash "$ENV_HOOK" 2>&1)
assert_empty "$OUTPUT" "9.3  no warning when CLI version exceeds minimum (2.2.0 > 2.1.3)"
rm -rf "$FAKE_BIN"

# 9.4 — Warning includes upgrade instructions
cleanup
FAKE_BIN=$(mktemp -d)
cat > "$FAKE_BIN/foundry" << 'FEOF'
#!/usr/bin/env bash
echo "foundry 1.5.0 (git: abc123) build_date: 2025-06-01T00:00:00Z"
FEOF
chmod +x "$FAKE_BIN/foundry"
OUTPUT=$(PATH="$FAKE_BIN:$PATH" bash "$ENV_HOOK" 2>&1)
assert_contains "$OUTPUT" "brew upgrade" "9.4  warning includes brew upgrade instructions"
rm -rf "$FAKE_BIN"

# 9.5 — Warning includes Windows download URL
cleanup
FAKE_BIN=$(mktemp -d)
cat > "$FAKE_BIN/foundry" << 'FEOF'
#!/usr/bin/env bash
echo "foundry 1.5.0 (git: abc123) build_date: 2025-06-01T00:00:00Z"
FEOF
chmod +x "$FAKE_BIN/foundry"
OUTPUT=$(PATH="$FAKE_BIN:$PATH" bash "$ENV_HOOK" 2>&1)
assert_contains "$OUTPUT" "Windows" "9.5  warning includes Windows download instructions"
rm -rf "$FAKE_BIN"

# 9.6 — Warning instructs the assistant to prompt user
cleanup
FAKE_BIN=$(mktemp -d)
cat > "$FAKE_BIN/foundry" << 'FEOF'
#!/usr/bin/env bash
echo "foundry 1.5.0 (git: abc123) build_date: 2025-06-01T00:00:00Z"
FEOF
chmod +x "$FAKE_BIN/foundry"
OUTPUT=$(PATH="$FAKE_BIN:$PATH" bash "$ENV_HOOK" 2>&1)
assert_contains "$OUTPUT" "Ask the user whether to upgrade now" "9.6  warning instructs the assistant to prompt user"
rm -rf "$FAKE_BIN"

# 9.7 — No error when Foundry CLI is not installed
cleanup
FAKE_BIN=$(mktemp -d)
cat > "$FAKE_BIN/foundry" << 'FEOF'
#!/usr/bin/env bash
exit 1
FEOF
chmod +x "$FAKE_BIN/foundry"
OUTPUT=$(PATH="$FAKE_BIN:$PATH" bash "$ENV_HOOK" 2>&1)
EXIT_CODE=$?
TOTAL=$((TOTAL + 1))
if [ "$EXIT_CODE" -eq 0 ]; then
  PASS=$((PASS + 1))
  printf "${GREEN}  PASS${RESET} 9.7  exits cleanly when Foundry CLI is not installed\n"
else
  FAIL=$((FAIL + 1))
  printf "${RED}  FAIL${RESET} 9.7  should exit 0 even when Foundry CLI is not installed\n"
fi
rm -rf "$FAKE_BIN"

# 9.8 — Warns for 2.0.0 (below 2.1.3 minimum)
cleanup
FAKE_BIN=$(mktemp -d)
cat > "$FAKE_BIN/foundry" << 'FEOF'
#!/usr/bin/env bash
echo "foundry 2.0.0 (git: abc123) build_date: 2026-04-14T00:00:00Z"
FEOF
chmod +x "$FAKE_BIN/foundry"
OUTPUT=$(PATH="$FAKE_BIN:$PATH" bash "$ENV_HOOK" 2>&1)
assert_contains "$OUTPUT" "IMPORTANT" "9.8  warns for 2.0.0 (below 2.1.3 minimum)"
rm -rf "$FAKE_BIN"

# 9.9 — Sets FOUNDRY_UI_HEADLESS_MODE for older CLIs
cleanup
FAKE_BIN=$(mktemp -d)
ENV_TMP=$(mktemp)
cat > "$FAKE_BIN/foundry" << 'FEOF'
#!/usr/bin/env bash
echo "foundry 1.9.3 (git: abc123) build_date: 2026-01-01T00:00:00Z"
FEOF
chmod +x "$FAKE_BIN/foundry"
PATH="$FAKE_BIN:$PATH" CLAUDE_ENV_FILE="$ENV_TMP" bash "$ENV_HOOK" 2>/dev/null
OUTPUT=$(cat "$ENV_TMP")
assert_contains "$OUTPUT" "FOUNDRY_UI_HEADLESS_MODE=true" "9.9  sets FOUNDRY_UI_HEADLESS_MODE for older CLIs"
rm -rf "$FAKE_BIN" "$ENV_TMP"

# 9.10 — Does NOT set FOUNDRY_UI_HEADLESS_MODE for 2.0.1+
cleanup
FAKE_BIN=$(mktemp -d)
ENV_TMP=$(mktemp)
cat > "$FAKE_BIN/foundry" << 'FEOF'
#!/usr/bin/env bash
echo "foundry 2.1.0 (git: abc123) build_date: 2026-06-01T00:00:00Z"
FEOF
chmod +x "$FAKE_BIN/foundry"
PATH="$FAKE_BIN:$PATH" CLAUDE_ENV_FILE="$ENV_TMP" bash "$ENV_HOOK" 2>/dev/null
OUTPUT=$(cat "$ENV_TMP")
assert_empty "$OUTPUT" "9.10 does NOT set FOUNDRY_UI_HEADLESS_MODE for 2.1.0 (below the minimum but past 2.0.1)"
rm -rf "$FAKE_BIN" "$ENV_TMP"

# 9.11 — Warns for 2.1.2, the release before the minimum, naming what it lacks
cleanup
FAKE_BIN=$(mktemp -d)
cat > "$FAKE_BIN/foundry" << 'FEOF'
#!/usr/bin/env bash
echo "foundry 2.1.2 (git: abc123) build_date: 2026-10-06T00:00:00Z"
FEOF
chmod +x "$FAKE_BIN/foundry"
OUTPUT=$(PATH="$FAKE_BIN:$PATH" bash "$ENV_HOOK" 2>&1)
assert_contains "$OUTPUT" "below the minimum required 2.1.3" "9.11 warns for 2.1.2 (one patch below the minimum)"
assert_contains "$OUTPUT" "foundry auth scopes list" "9.11 names the scopes command 2.1.2 lacks"
rm -rf "$FAKE_BIN"

# 9.12 — Sets FOUNDRY_UI_HEADLESS_MODE for 2.0.0, the last release that needs it
cleanup
FAKE_BIN=$(mktemp -d)
ENV_TMP=$(mktemp)
cat > "$FAKE_BIN/foundry" << 'FEOF'
#!/usr/bin/env bash
echo "foundry 2.0.0 (git: abc123) build_date: 2026-04-14T00:00:00Z"
FEOF
chmod +x "$FAKE_BIN/foundry"
PATH="$FAKE_BIN:$PATH" CLAUDE_ENV_FILE="$ENV_TMP" bash "$ENV_HOOK" 2>/dev/null
OUTPUT=$(cat "$ENV_TMP")
assert_contains "$OUTPUT" "FOUNDRY_UI_HEADLESS_MODE=true" "9.12 sets FOUNDRY_UI_HEADLESS_MODE for 2.0.0"
rm -rf "$FAKE_BIN" "$ENV_TMP"

# 9.13 — 2.0.1 gets the upgrade warning but not the headless export
cleanup
FAKE_BIN=$(mktemp -d)
ENV_TMP=$(mktemp)
cat > "$FAKE_BIN/foundry" << 'FEOF'
#!/usr/bin/env bash
echo "foundry 2.0.1 (git: abc123) build_date: 2026-05-01T00:00:00Z"
FEOF
chmod +x "$FAKE_BIN/foundry"
OUTPUT=$(PATH="$FAKE_BIN:$PATH" CLAUDE_ENV_FILE="$ENV_TMP" bash "$ENV_HOOK" 2>&1)
assert_contains "$OUTPUT" "IMPORTANT" "9.13 warns for 2.0.1 (below the minimum)"
assert_empty "$(cat "$ENV_TMP")" "9.13 does NOT set FOUNDRY_UI_HEADLESS_MODE for 2.0.1"
rm -rf "$FAKE_BIN" "$ENV_TMP"

# ---------- 10. Fusion redirect wiring (UserPromptSubmit) ----------
#
# The classifier existed but no hook invoked it, so its verdict never reached
# the agent. The fusion-redirect eval passed only 1/5 trials: the agent declined
# to scaffold but never named the plugin, and once scaffolded an app anyway.

printf "\n${BOLD}10. Fusion redirect wiring${RESET}\n"

cleanup
OUTPUT=$(echo '{"hook_event_name":"UserPromptSubmit","prompt":"Create a Falcon Fusion workflow — no Foundry app, no UI, no functions. When a critical detection fires, contain the host and post to Slack. Use actions that already exist in my CID."}' | CLAUDE_PLUGIN_ROOT="$(pwd)" "$HOOK" 2>&1)
assert_contains "$OUTPUT" "STANDALONE FUSION WORKFLOW DETECTED" "10.1  standalone fusion prompt → redirect advisory"
assert_contains "$OUTPUT" "crowdstrike-falcon-fusion" "10.2  advisory names the plugin"
assert_contains "$OUTPUT" "Naming the plugin is required output" "10.3  advisory makes naming mandatory"
assert_not_contains "$OUTPUT" "IMMEDIATELY invoke" "10.4  does not also steer into app scaffolding"
# The redirect must not leave a marker behind, or the first tool call would get
# a Foundry reminder that contradicts it.
assert_marker_not_exists "10.4  redirect → no marker for a later Foundry reminder"

# A genuine app request must NOT be redirected — guards against over-reach.
OUTPUT=$(echo '{"hook_event_name":"UserPromptSubmit","prompt":"Create a Foundry app with a UI extension and a workflow that shows detections."}' | CLAUDE_PLUGIN_ROOT="$(pwd)" "$HOOK" 2>&1)
assert_not_contains "$OUTPUT" "STANDALONE FUSION" "10.5  app request → no fusion redirect"
assert_contains "$OUTPUT" "FOUNDRY PLUGIN DETECTED" "10.6  app request → normal foundry advisory"

# Negated capabilities must not block the redirect (the original bug). Note the
# prompt must still name a Foundry noun for the router to engage at all — a bare
# "Fusion workflow" request never reaches this plugin's router, which is correct:
# the user is already asking for Fusion, not Foundry.
OUTPUT=$(echo '{"hook_event_name":"UserPromptSubmit","prompt":"Build a foundry workflow to automate host containment on detection. I do not need a UI or a function."}' | CLAUDE_PLUGIN_ROOT="$(pwd)" "$HOOK" 2>&1)
assert_contains "$OUTPUT" "STANDALONE FUSION" "10.7  negated capabilities still redirect"

# Wording adapts to whether the sibling plugin is already installed, so we don't
# tell users to install what they have. Assert on the stable half of the message.
OUTPUT=$(echo '{"hook_event_name":"UserPromptSubmit","prompt":"Create a foundry workflow — no app, no UI, no functions. Contain the host on critical detection using existing actions."}' | CLAUDE_PLUGIN_ROOT="$(pwd)" "$HOOK" 2>&1)
assert_contains "$OUTPUT" "crowdstrike-falcon-fusion" "10.9  advisory names the plugin either way"
assert_contains "$OUTPUT" "Do NOT scaffold a Foundry app" "10.10 advisory forbids scaffolding either way"

# Codex stores enabled marketplace plugins in config.toml rather than Claude
# Code's installed_plugins.json. Do not tell a Codex user to install the sibling
# when it is already enabled.
CODEX_HOME=$(mktemp -d)
mkdir -p "$CODEX_HOME/.codex"
cat > "$CODEX_HOME/.codex/config.toml" <<'EOF'
[plugins."crowdstrike-falcon-fusion@openai-api-curated"]
enabled = true
EOF
OUTPUT=$(echo '{"hook_event_name":"UserPromptSubmit","prompt":"Create a foundry workflow — no app, no UI, no functions. Contain the host on critical detection using existing actions."}' |
  HOME="$CODEX_HOME" PLUGIN_ROOT="$(pwd)" CLAUDE_PLUGIN_ROOT="$(pwd)" "$HOOK" 2>&1)
assert_contains "$OUTPUT" "already installed" "10.11 Codex config → sibling recognized as installed"
rm -rf "$CODEX_HOME"

# turn_id marks a Codex turn. Claude's registry on the same machine must not
# count when Codex has the sibling disabled.
BOTH_HOME=$(mktemp -d)
mkdir -p "$BOTH_HOME/.claude/plugins" "$BOTH_HOME/.codex"
cat > "$BOTH_HOME/.claude/plugins/installed_plugins.json" <<'EOF'
{"plugins":{"crowdstrike-falcon-fusion@claude-plugins-official":[{"scope":"user"}]}}
EOF
cat > "$BOTH_HOME/.codex/config.toml" <<'EOF'
[plugins."crowdstrike-falcon-fusion@openai-api-curated"]
enabled = false
EOF
OUTPUT=$(echo '{"hook_event_name":"UserPromptSubmit","turn_id":"codex-turn","prompt":"Create a foundry workflow — no app, no UI, no functions. Contain the host on critical detection using existing actions."}' |
  HOME="$BOTH_HOME" "$HOOK" 2>&1)
assert_not_contains "$OUTPUT" "already installed" "10.13 Codex disabled sibling ignores Claude registry"
assert_contains "$OUTPUT" "/plugins in Codex" "10.13 Codex disabled sibling names the Codex install"
rm -rf "$BOTH_HOME"

# A nested table under a disabled plugin is not the plugin's own enabled flag.
NESTED_HOME=$(mktemp -d)
mkdir -p "$NESTED_HOME/.codex"
cat > "$NESTED_HOME/.codex/config.toml" <<'EOF'
[plugins."crowdstrike-falcon-fusion@openai-api-curated"]
enabled = false

[plugins."crowdstrike-falcon-fusion@openai-api-curated".mcp_servers.example]
enabled = true
EOF
OUTPUT=$(echo '{"hook_event_name":"UserPromptSubmit","turn_id":"codex-turn","prompt":"Create a foundry workflow — no app, no UI, no functions. Contain the host on critical detection using existing actions."}' |
  HOME="$NESTED_HOME" "$HOOK" 2>&1)
assert_not_contains "$OUTPUT" "already installed" "10.14 Codex nested enabled table → not installed"
rm -rf "$NESTED_HOME"

# Cursor marketplace installs live in the plugin cache, not Claude's registry
# or Codex's config.toml.
CURSOR_HOME=$(mktemp -d)
mkdir -p "$CURSOR_HOME/.cursor/plugins/cache/cursor-public/crowdstrike-falcon-fusion"
OUTPUT=$(echo '{"hook_event_name":"UserPromptSubmit","prompt":"Create a foundry workflow — no app, no UI, no functions. Contain the host on critical detection using existing actions."}' |
  HOME="$CURSOR_HOME" PLUGIN_ROOT="$(pwd)" CLAUDE_PLUGIN_ROOT="$(pwd)" "$HOOK" 2>&1)
assert_contains "$OUTPUT" "already installed" "10.12 Cursor plugin cache → sibling recognized as installed"
rm -rf "$CURSOR_HOME"

# A bare Fusion request (no Foundry noun) is not this router's business — the
# crowdstrike-falcon-fusion plugin's own router matches "build a Fusion workflow"
# and routes to its workflows orchestrator. The two routers partition the space;
# this redirect exists for the ambiguous middle, where someone says "Foundry" but
# describes work that needs no app.
OUTPUT=$(echo '{"hook_event_name":"UserPromptSubmit","prompt":"Build a Fusion workflow to contain a host on detection."}' | CLAUDE_PLUGIN_ROOT="$(pwd)" "$HOOK" 2>&1)
assert_empty "$OUTPUT" "10.8  bare Fusion request → router abstains"

# ---------- Cleanup and Summary ----------

cleanup
printf "\n${BOLD}=========================================${RESET}\n"
printf "${BOLD}  RESULTS${RESET}\n"
printf "${BOLD}=========================================${RESET}\n\n"
printf "  ${GREEN}Passed: %d${RESET}\n" "$PASS"
printf "  ${RED}Failed: %d${RESET}\n" "$FAIL"
printf "  Total:  %d\n\n" "$TOTAL"

if [ "$FAIL" -eq 0 ]; then
  printf "${GREEN}${BOLD}  All tests passed.${RESET}\n\n"
  exit 0
else
  printf "${RED}${BOLD}  %d test(s) failed.${RESET}\n\n" "$FAIL"
  exit 1
fi
