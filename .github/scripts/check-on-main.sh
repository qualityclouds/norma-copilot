#!/usr/bin/env bash
# Fails unless a commit is reachable from origin/main (the release tag must sit on main).
# Usage: check-on-main.sh SHA
# Run it in a clone that has the full history of origin/main (fetch-depth: 0).
set -eu

die() {
  echo "check-on-main: $1" >&2
  exit 1
}

main() {
  [ "$#" -eq 1 ] || die "usage: check-on-main.sh SHA"
  local sha="$1"
  git rev-parse --verify --quiet "origin/main^{commit}" > /dev/null || die "origin/main not found (fetch the full history)"
  git rev-parse --verify --quiet "$sha^{commit}" > /dev/null || die "commit $sha not found"
  git merge-base --is-ancestor "$sha" origin/main || die "commit $sha is not on main, so it cannot be released"
  echo "commit $sha is on main"
}

main "$@"
