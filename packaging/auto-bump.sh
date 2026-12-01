#!/usr/bin/env bash
# Picks the release bump from the Conventional Commits since the last tag:
#   major  a breaking change ("feat!:", "fix(x)!:" or a "BREAKING CHANGE:" footer)
#   minor  a "feat:"
#   patch  a "fix:", "perf:" or "refactor:"
#   none   nothing new, only docs/ci/test/chore/style/build commits,
#          or a commit that says "[skip release]"
# Usage: packaging/auto-bump.sh [rev]   (default HEAD)  → prints the bump
set -euo pipefail
rev="${1:-HEAD}"
last="$(git describe --tags --abbrev=0 --match 'v[0-9]*' "$rev" 2>/dev/null || true)"
range="${last:+$last..}$rev"

log="$(git log --no-merges --format='%s%n%b%n--end--' "$range")"
if [ -z "$log" ]; then echo none; exit 0; fi
if grep -qF '[skip release]' <<<"$log"; then echo none; exit 0; fi

subjects="$(git log --no-merges --format='%s' "$range")"
if grep -qE '^[a-z]+(\([^)]*\))?!: ' <<<"$subjects" || grep -qE '^BREAKING[ -]CHANGE: ' <<<"$log"; then
  echo major
elif grep -qE '^feat(\([^)]*\))?: ' <<<"$subjects"; then
  echo minor
elif grep -qE '^(fix|perf|refactor)(\([^)]*\))?: ' <<<"$subjects"; then
  echo patch
else
  echo none
fi
