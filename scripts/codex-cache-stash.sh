#!/usr/bin/env bash
# CODEX_STASH_* results are read by the caller.
# shellcheck disable=SC2034
#
# codex-cache-stash.sh — park one Codex marketplace plugin cache for a test run and
# put it back afterwards.
#
# Codex has no `plugin disable` and loads its plugin cache and ~/.agents/skills at
# once, so test-assistants.sh moves the marketplace cache holding Foundry aside
# (move, never delete). While parked, the stash is the only copy, so a record of
# where it came from is written before the move and cleared only after the cache
# is back. codex_recover uses that record to undo a run that was killed.
#
# Source this file, then call:
#   codex_recover            # once, at startup, to undo a killed run
#   codex_stash CACHE_DIR    # before the run
#   codex_unstash            # afterwards, and from the EXIT/INT trap (idempotent)
#
# Config (defaults shown):
#   CODEX_STASH_DIR      /tmp/foundry-assistant-test/stashed-codex-cache
#   CODEX_STASH_ORIGIN   /tmp/foundry-assistant-test/stashed-codex-cache.origin
#
# CODEX_STASH_CACHE is the parked cache's original path while one is parked.
# CODEX_STASH_ERR says why the last call failed. CODEX_STASH_RECOVERED is 1 when
# codex_recover put a cache back.

CODEX_STASH_DIR="${CODEX_STASH_DIR:-/tmp/foundry-assistant-test/stashed-codex-cache}"
CODEX_STASH_ORIGIN="${CODEX_STASH_ORIGIN:-/tmp/foundry-assistant-test/stashed-codex-cache.origin}"
CODEX_STASH_CACHE=""
CODEX_STASH_ERR=""
CODEX_STASH_RECOVERED=0

# codex_stash CACHE_DIR — move CACHE_DIR into the stash.
codex_stash() {
  local cache="${1%/}"
  CODEX_STASH_ERR=""
  if [ -e "$CODEX_STASH_DIR" ]; then
    CODEX_STASH_ERR="a Codex plugin cache from an earlier run is still parked in $CODEX_STASH_DIR; move it back by hand"
    return 1
  fi
  mkdir -p "$(dirname "$CODEX_STASH_DIR")" "$(dirname "$CODEX_STASH_ORIGIN")"
  # Record first: a run killed between the move and the record would leave the
  # only copy of the cache with nothing saying where it belongs.
  if ! printf '%s\n' "$cache" > "$CODEX_STASH_ORIGIN"; then
    CODEX_STASH_ERR="could not write $CODEX_STASH_ORIGIN"
    return 1
  fi
  if ! mv "$cache" "$CODEX_STASH_DIR" 2>/dev/null; then
    rm -f "$CODEX_STASH_ORIGIN"
    CODEX_STASH_ERR="could not move $cache"
    return 1
  fi
  CODEX_STASH_CACHE="$cache"
}

# codex_unstash — put the parked cache back. Whatever Codex wrote at the original
# path during the run is the test's own state and is discarded.
codex_unstash() {
  CODEX_STASH_ERR=""
  [ -n "$CODEX_STASH_CACHE" ] && [ -d "$CODEX_STASH_DIR" ] || return 0
  if ! rm -rf "$CODEX_STASH_CACHE" || [ -e "$CODEX_STASH_CACHE" ] || [ -L "$CODEX_STASH_CACHE" ]; then
    CODEX_STASH_ERR="could not clear the test cache at $CODEX_STASH_CACHE; kept the parked cache and its origin record"
    return 1
  fi
  if ! mv "$CODEX_STASH_DIR" "$CODEX_STASH_CACHE" 2>/dev/null; then
    CODEX_STASH_ERR="could not move $CODEX_STASH_DIR back to $CODEX_STASH_CACHE; the record in $CODEX_STASH_ORIGIN is kept so the next run can retry"
    return 1
  fi
  rm -f "$CODEX_STASH_ORIGIN"
  CODEX_STASH_CACHE=""
}

# codex_recover — after a killed run, move a parked cache back if its original
# spot is free. Never overwrites anything.
codex_recover() {
  CODEX_STASH_ERR=""
  CODEX_STASH_RECOVERED=0
  if [ ! -d "$CODEX_STASH_DIR" ]; then
    # A record with nothing parked is left over from a move that never happened.
    rm -f "$CODEX_STASH_ORIGIN"
    return 0
  fi
  local origin=""
  [ -f "$CODEX_STASH_ORIGIN" ] && origin=$(cat "$CODEX_STASH_ORIGIN")
  if [ -z "$origin" ] || [ -e "$origin" ]; then
    CODEX_STASH_ERR="a Codex plugin cache is parked in $CODEX_STASH_DIR and its original spot is taken or unknown; move it back by hand"
    return 1
  fi
  mkdir -p "$(dirname "$origin")"
  if ! mv "$CODEX_STASH_DIR" "$origin"; then
    CODEX_STASH_ERR="could not move $CODEX_STASH_DIR back to $origin"
    return 1
  fi
  rm -f "$CODEX_STASH_ORIGIN"
  CODEX_STASH_RECOVERED=1
}
