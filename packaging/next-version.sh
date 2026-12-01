#!/usr/bin/env bash
# Prints the next release tag from the existing vX.Y.Z[-rc.N] tags.
# Usage: packaging/next-version.sh <patch|minor|major|promote> [rc]
#   patch|minor|major  bump the latest final release (v0.0.0 if none)
#     … rc             as a release candidate: vX.Y.Z-rc.N, N one past the last rc of that version
#   promote            turn the newest release candidate into its final release (v1.1.0-rc.2 → v1.1.0)
set -euo pipefail
bump="${1:?patch, minor, major or promote}"
pre="${2:-}"

finals="$(git tag --list 'v*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V || true)"
latest="$(tail -n1 <<<"$finals")"
latest="${latest:-v0.0.0}"

if [ "$bump" = promote ]; then
  rc="$(git tag --list 'v*-rc.*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+-rc\.[0-9]+$' | sort -V | tail -n1 || true)"
  [ -n "$rc" ] || { echo "No release candidate to promote" >&2; exit 1; }
  next="${rc%%-rc.*}"
else
  IFS=. read -r major minor patch <<<"${latest#v}"
  case "$bump" in
    major) next="v$((major + 1)).0.0" ;;
    minor) next="v$major.$((minor + 1)).0" ;;
    patch) next="v$major.$minor.$((patch + 1))" ;;
    *) echo "Unknown bump: $bump" >&2; exit 1 ;;
  esac
  # Never go below a release candidate that has no final release yet:
  # after v0.1.0-rc.1, a patch bump of v0.0.0 gives v0.1.0, not v0.0.1.
  rc_base="$(git tag --list 'v*-rc.*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+-rc\.[0-9]+$' | sed -E 's/-rc\.[0-9]+$//' | sort -uV | tail -n1 || true)"
  if [ -n "$rc_base" ] && ! git rev-parse -q --verify "refs/tags/$rc_base" >/dev/null; then
    higher="$(printf '%s\n%s\n' "${next#v}" "${rc_base#v}" | sort -V | tail -n1)"
    next="v$higher"
  fi
  if [ "$pre" = rc ]; then
    n="$(git tag --list "$next-rc.*" | sed -E 's/.*-rc\.([0-9]+)$/\1/' | grep -E '^[0-9]+$' | sort -n | tail -n1 || true)"
    next="$next-rc.$(( ${n:-0} + 1 ))"
  fi
fi

if git rev-parse -q --verify "refs/tags/$next" >/dev/null; then
  echo "$next already exists" >&2
  exit 1
fi
echo "$next"
