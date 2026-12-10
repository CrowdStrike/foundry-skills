#!/usr/bin/env bash
#
# test-verify-apps.sh — Hermetic tests for verify-apps.sh's discovery step.
#
# Runs the real verify-apps.sh (Phase 1 only, no release, no browser) against a
# temp run directory and a fake `foundry` on PATH, so no Falcon credentials or
# network are needed.
#
# Guards four regressions:
#   - The deployment ID parser only matched ASCII "|" table rows. CLI 2.1.2+ draws
#     tables with box-drawing "│", so every run reported "Deployment ID: NOT FOUND"
#     and Phase 1 skipped every release.
#   - The missing-directory error told A/B users to run test-skill.sh, when their
#     runs are in /tmp/foundry-skill-ab/green-runs (--green).
#   - An app deleted from the CID was reported as "no deployment", and the advice told
#     the skill to make deploy and release mandatory. Phase 1 now stops and names it.
#   - The scorecard counted an app as fully verified when its workflow failed.
#
# Usage: ./test-verify-apps.sh
set -uo pipefail

REPO="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/verify-apps-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
check() { # check <desc> <command...>: passes when the command succeeds
  local desc="$1"; shift
  if "$@"; then echo "  ✅ $desc"; PASS=$((PASS + 1));
  else echo "  ❌ $desc"; FAIL=$((FAIL + 1)); fi
}
has() { [[ "$1" == *"$2"* ]]; }

APP_ID="ff87483474344050a548d8d099d58fa2"
DEP_ID="da5a1712270d4f2ba8e8551b8aa090f7"

# run_verify <table-style>: one run dir, a fake foundry printing that style of table.
run_verify() {
  local style="$1" base="$WORK/$1"
  mkdir -p "$base/run-1/okta-users-run-1" "$WORK/bin-$style"
  printf 'name: okta-users-run-1\napp_id: %s\n' "$APP_ID" > "$base/run-1/okta-users-run-1/manifest.yml"
  if [ "$style" = deleted ]; then
    # What list-deployments prints for an app that was deleted from the CID.
    cat > "$WORK/bin-$style/foundry" <<EOF
#!/usr/bin/env bash
cat <<'TABLE'
Deployments for App:  ($APP_ID)
┌───────────────┬─────────┬───────┐
│ DEPLOYMENT ID │ VERSION │ STATE │
└───────────────┴─────────┴───────┘
TABLE
EOF
  elif [ "$style" = box ]; then
    cat > "$WORK/bin-$style/foundry" <<EOF
#!/usr/bin/env bash
cat <<'TABLE'
Deployments for App: okta-users-run-1 ($APP_ID)
┌──────────────────────────────────┬────────────────────┬───────────────┐
│          DEPLOYMENT ID           │      VERSION       │     STATE     │
├──────────────────────────────────┼────────────────────┼───────────────┤
│ $DEP_ID │ v1.0.0-pre-release │ 🟢 Successful │
└──────────────────────────────────┴────────────────────┴───────────────┘
TABLE
EOF
  else
    cat > "$WORK/bin-$style/foundry" <<EOF
#!/usr/bin/env bash
cat <<'TABLE'
Deployments for App: okta-users-run-1 ($APP_ID)
+----------------------------------+--------------------+---------------+
|          DEPLOYMENT ID           |      VERSION       |     STATE     |
+----------------------------------+--------------------+---------------+
| $DEP_ID | v1.0.0-pre-release | Successful |
+----------------------------------+--------------------+---------------+
TABLE
EOF
  fi
  chmod +x "$WORK/bin-$style/foundry"
  PATH="$WORK/bin-$style:$PATH" SKIP_BROWSER=1 SKIP_RELEASE=1 \
    "$REPO/verify-apps.sh" --dir "$base" 2>&1 | sed 's/\x1b\[[0-9;]*m//g'
}

echo "== CLI 2.1.2+ box-drawing table =="
out=$(run_verify box)
check "finds the deployment ID in a │ table" has "$out" "Deployment ID: $DEP_ID"
check "finds the app ID from the header line" has "$out" "App ID:        $APP_ID"
check "does not report NOT FOUND" test "${out/Deployment ID: NOT FOUND/}" = "$out"

echo "== older CLI ASCII table =="
out=$(run_verify ascii)
check "still finds the deployment ID in a | table" has "$out" "Deployment ID: $DEP_ID"

echo "== app deleted from the CID =="
out=$(run_verify deleted)
check "says the app isn't in the CID" has "$out" "App not found in this CID"
check "names the missing app" has "$out" "aren't in the CID anymore: okta-users-run-1"
check "stops before the deploy and release advice" test "${out/have no deployment/}" = "$out"

echo "== scorecard counts the workflow =="
# Phase 2 with a fake claude whose report has one app whose workflow failed, so the scorecard
# must not call it fully verified.
base="$WORK/scorecard"
mkdir -p "$base/run-1/okta-users-run-1" "$WORK/bin-scorecard"
printf 'name: okta-users-run-1\napp_id: %s\n' "$APP_ID" > "$base/run-1/okta-users-run-1/manifest.yml"
cp "$WORK/bin-box/foundry" "$WORK/bin-scorecard/foundry"
cat > "$WORK/bin-scorecard/claude" <<'EOF'
#!/usr/bin/env bash
report='```json\n{"apps":[{"app_name":"okta-users-run-1","run":1,"install":"PASS","ui":"PASS","workflow":"FAIL","uninstall":"PASS","notes":""}],"summary":"x"}\n```'
jq -cn --arg t "$report" '{type:"assistant",message:{content:[{type:"text",text:($t|gsub("\\\\n";"\n"))}]}}'
EOF
chmod +x "$WORK/bin-scorecard/claude"
out=$(echo y | PATH="$WORK/bin-scorecard:$PATH" SKIP_RELEASE=1 OKTA_DOMAIN=example.okta.com OKTA_API_KEY=not-a-key \
  "$REPO/verify-apps.sh" --dir "$base" 2>&1 | sed 's/\x1b\[[0-9;]*m//g')
check "reads the fake browser report" has "$out" "Workflow:  ❌"
check "a failed workflow is not fully verified" has "$out" "Overall: 0/1 fully verified"

echo "== missing run directory =="
out=$("$REPO/verify-apps.sh" --dir "$WORK/does-not-exist" 2>&1 | sed 's/\x1b\[[0-9;]*m//g'); rc=${PIPESTATUS[0]}
check "exits non-zero" test "$rc" -ne 0
check "points A/B users to --green" has "$out" "--green"

echo ""
echo "== $PASS passed, $FAIL failed =="
[ "$FAIL" -eq 0 ]
