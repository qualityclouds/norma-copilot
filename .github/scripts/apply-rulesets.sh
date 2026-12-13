#!/usr/bin/env bash
# Creates or updates a repository ruleset from a JSON file. Safe to run again.
# Usage: apply-rulesets.sh OWNER/REPO RULESET_JSON
# gh must be on PATH and signed in with admin rights on the repository.
set -eu

die() {
  echo "apply-rulesets: $1" >&2
  exit 1
}

find_ruleset_id() {
  local repo="$1" name="$2"
  gh api "repos/$repo/rulesets" --jq ".[] | select(.name == \"$name\") | .id"
}

main() {
  [ "$#" -eq 2 ] || die "usage: apply-rulesets.sh OWNER/REPO RULESET_JSON"
  local repo="$1" file="$2" name id
  [ -f "$file" ] || die "file not found: $file"
  name="$(jq -r .name "$file")"
  [ -n "$name" ] && [ "$name" != "null" ] || die "$file has no name"
  id="$(find_ruleset_id "$repo" "$name")"
  if [ -n "$id" ]; then
    gh api --method PUT "repos/$repo/rulesets/$id" --input "$file" > /dev/null
    echo "updated ruleset $name ($id)"
    return
  fi
  gh api --method POST "repos/$repo/rulesets" --input "$file" > /dev/null
  echo "created ruleset $name"
}

main "$@"
