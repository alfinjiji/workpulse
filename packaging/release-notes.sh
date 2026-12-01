#!/usr/bin/env bash
# Release notes from Conventional Commits between the previous tag and <tag>.
# Usage: packaging/release-notes.sh <tag>   → Markdown on stdout
set -euo pipefail
tag="${1:?tag, e.g. v1.0.0}"
# A final release lists everything since the previous final one (its rcs included).
case "$tag" in
  *-*) prev="$(git describe --tags --abbrev=0 --match 'v*' "$tag^" 2>/dev/null || true)" ;;
  *) prev="$(git describe --tags --abbrev=0 --match 'v*' --exclude '*-*' "$tag^" 2>/dev/null || true)" ;;
esac
range="${prev:+$prev..}$tag"

section() { # <title> <type regex>
  local lines
  lines="$(git log --no-merges --format='%s' "$range" | grep -E "^($2)(\([^)]*\))?!?: " | \
    sed -E 's/^[a-z]+(\(([^)]*)\))?!?: (.*)$/- \3/' || true)"
  [ -n "$lines" ] && printf '### %s\n%s\n\n' "$1" "$lines"
  return 0
}

breaking="$(git log --no-merges --format='%s%n%b' "$range" | grep -E '^[a-z]+(\([^)]*\))?!: |^BREAKING CHANGE: ' | \
  sed -E 's/^[a-z]+(\([^)]*\))?!: //; s/^BREAKING CHANGE: //; s/^/- /' || true)"
[ -n "$breaking" ] && printf '### Breaking changes\n%s\n\n' "$breaking"
section 'Added' 'feat'
section 'Fixed' 'fix'
section 'Performance' 'perf'
section 'Other' 'refactor|docs|build|ci|chore|test|style'
[ -n "$prev" ] && echo "**Full changelog:** https://github.com/alfinjiji/workpulse/compare/$prev...$tag"
exit 0
