#!/usr/bin/env bash
#
# test-codex-cache-stash.sh — unit tests for scripts/codex-cache-stash.sh.
# Fast, no network, no real Codex. Each test checks that the parked cache either
# comes back or stays parked with a record saying where it belongs.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/codex-stash-test.XXXXXX")"
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT

CACHE="$WORK/codex/plugins/cache/public"
export CODEX_STASH_DIR="$WORK/log/stashed-codex-cache"
export CODEX_STASH_ORIGIN="$WORK/log/stashed-codex-cache.origin"

# shellcheck source=scripts/codex-cache-stash.sh
source "$SCRIPT_DIR/scripts/codex-cache-stash.sh"

PASS=0
FAIL=0
check() {  # description, then a command that must succeed
  local d="$1"; shift
  if "$@"; then PASS=$((PASS + 1)); echo "  ✓ $d"; else FAIL=$((FAIL + 1)); echo "  ✗ $d"; fi
}
fresh() {
  chmod -R u+w "$WORK" 2>/dev/null
  rm -rf "$WORK/codex" "$WORK/log"
  CODEX_STASH_CACHE=""
  mkdir -p "$CACHE/foundry/1"
  echo v1 > "$CACHE/foundry/1/SKILL.md"
}
installed() { [ "$(cat "$CACHE/foundry/1/SKILL.md" 2>/dev/null)" = v1 ]; }
recorded() { [ "$(cat "$CODEX_STASH_ORIGIN" 2>/dev/null)" = "$CACHE" ]; }

echo "Stash and unstash"
fresh
codex_stash "$CACHE/"
check "the cache is moved out of Codex's path" test ! -e "$CACHE"
check "the origin is recorded while the cache is parked" recorded
mkdir -p "$CACHE/foundry/2"   # what Codex wrote during the run
codex_unstash
check "unstash puts the original cache back" installed
check "the run's own cache is discarded" test ! -e "$CACHE/foundry/2"
check "the record is cleared after a successful restore" test ! -e "$CODEX_STASH_ORIGIN"
codex_unstash
check "a second unstash is a no-op" installed

echo "A failed move leaves no record behind"
fresh
check "stashing a missing cache fails" bash -c "source '$SCRIPT_DIR/scripts/codex-cache-stash.sh'; codex_stash '$WORK/nope'; test \$? -ne 0"
codex_stash "$WORK/nope"
check "no origin record is left for a move that didn't happen" test ! -e "$CODEX_STASH_ORIGIN"
check "nothing is reported as parked" test -z "$CODEX_STASH_CACHE"

echo "An existing stash is never overwritten"
fresh
mkdir -p "$CODEX_STASH_DIR/earlier"
codex_stash "$CACHE"
check "stashing refuses when an earlier stash is parked" test -n "$CODEX_STASH_ERR"
check "the earlier stash is untouched" test -d "$CODEX_STASH_DIR/earlier"
check "the cache stays in place" installed

echo "A failed restore keeps the record"
fresh
codex_stash "$CACHE"
chmod u-w "$(dirname "$CACHE")"
codex_unstash
check "unstash reports the failure" test -n "$CODEX_STASH_ERR"
check "the parked cache is still in the stash" test -f "$CODEX_STASH_DIR/foundry/1/SKILL.md"
check "the origin record survives so the next run can recover" recorded
chmod u+w "$(dirname "$CACHE")"

echo "An incomplete removal never nests the stash in the test cache"
fresh
codex_stash "$CACHE"
mkdir -p "$CACHE/foundry/2"
# Simulate removal failing even when the test runner is privileged.
rm() { return 1; }
if codex_unstash; then REMOVE_FAILED=0; else REMOVE_FAILED=1; fi
unset -f rm
check "unstash reports the removal failure" test "$REMOVE_FAILED" -eq 1
check "the parked cache stays at its stash path" test -f "$CODEX_STASH_DIR/foundry/1/SKILL.md"
check "the origin record survives" recorded
codex_unstash
check "the original cache can still be restored" installed

echo "Recovering after a killed run"
fresh
codex_stash "$CACHE"
CODEX_STASH_CACHE=""   # the run died; a new one starts
codex_recover
check "recover puts the cache back" installed
check "recover reports it" test "$CODEX_STASH_RECOVERED" -eq 1
check "recover clears the record" test ! -e "$CODEX_STASH_ORIGIN"

fresh
codex_stash "$CACHE"
CODEX_STASH_CACHE=""
mkdir -p "$CACHE/reinstalled"
codex_recover
check "recover refuses when the original spot is taken" test -n "$CODEX_STASH_ERR"
check "the reinstalled cache is untouched" test -d "$CACHE/reinstalled"
check "the parked cache is kept" test -f "$CODEX_STASH_DIR/foundry/1/SKILL.md"
check "its record is kept" recorded

fresh
mkdir -p "$(dirname "$CODEX_STASH_ORIGIN")"
printf '%s\n' "$CACHE" > "$CODEX_STASH_ORIGIN"
codex_recover
check "a record with nothing parked is cleared" test ! -e "$CODEX_STASH_ORIGIN"
check "and recovering it touches nothing" installed

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
