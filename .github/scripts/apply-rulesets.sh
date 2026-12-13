#!/usr/bin/env bash
# Creates or updates a repository ruleset from a JSON file. Safe to run again.
# Usage: apply-rulesets.sh OWNER/REPO RULESET_JSON
# gh must be on PATH and signed in with admin rights on the repository.
# RELEASE_APP_ID (optional): the ID of the GitHub App used only for releases. It is added as a
# bypass actor, so that only this app (and admins) can change the release tags.
set -eu

die() {
  echo "apply-rulesets: $1" >&2
  exit 1
}

find_ruleset_id() {
  local repo="$1" name="$2"
  gh api "repos/$repo/rulesets" --jq ".[] | select(.name == \"$name\") | .id"
}

ruleset_body() {
  local file="$1"
  if [ -z "${RELEASE_APP_ID:-}" ]; then
    cat "$file"
    return
  fi
  jq --argjson id "$RELEASE_APP_ID" \
    '.bypass_actors += [{actor_id: $id, actor_type: "Integration", bypass_mode: "always"}]' "$file"
}

main() {
  [ "$#" -eq 2 ] || die "usage: apply-rulesets.sh OWNER/REPO RULESET_JSON"
  local repo="$1" file="$2" name id
  [ -f "$file" ] || die "file not found: $file"
  name="$(jq -r .name "$file")"
  [ -n "$name" ] && [ "$name" != "null" ] || die "$file has no name"
  id="$(find_ruleset_id "$repo" "$name")"
  if [ -n "$id" ]; then
    ruleset_body "$file" | gh api --method PUT "repos/$repo/rulesets/$id" --input - > /dev/null
    echo "updated ruleset $name ($id)"
    return
  fi
  ruleset_body "$file" | gh api --method POST "repos/$repo/rulesets" --input - > /dev/null
  echo "created ruleset $name"
}

main "$@"
