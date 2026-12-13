#!/usr/bin/env bash
# Creates or updates a GitHub environment so that only release tags can deploy to it.
# Usage: apply-environment.sh OWNER/REPO ENVIRONMENT_JSON
# gh must be on PATH and signed in with admin rights on the repository. Safe to run again.
set -eu

die() {
  echo "apply-environment: $1" >&2
  exit 1
}

put_environment() {
  local repo="$1" file="$2" name="$3"
  jq '{deployment_branch_policy: .deployment_branch_policy}' "$file" |
    gh api --method PUT "repos/$repo/environments/$name" --input - > /dev/null
}

has_tag_policy() {
  local repo="$1" name="$2" pattern="$3"
  gh api "repos/$repo/environments/$name/deployment-branch-policies" \
    --jq ".branch_policies[] | select(.name == \"$pattern\" and .type == \"tag\") | .id" | grep -q .
}

add_tag_policy() {
  local repo="$1" name="$2" pattern="$3"
  has_tag_policy "$repo" "$name" "$pattern" && return
  gh api --method POST "repos/$repo/environments/$name/deployment-branch-policies" \
    -f "name=$pattern" -f "type=tag" > /dev/null
}

main() {
  [ "$#" -eq 2 ] || die "usage: apply-environment.sh OWNER/REPO ENVIRONMENT_JSON"
  local repo="$1" file="$2" name pattern
  [ -f "$file" ] || die "file not found: $file"
  name="$(jq -r .name "$file")"
  [ -n "$name" ] && [ "$name" != "null" ] || die "$file has no name"
  put_environment "$repo" "$file" "$name"
  while IFS= read -r pattern; do
    add_tag_policy "$repo" "$name" "$pattern"
  done < <(jq -r '.tag_patterns[]' "$file")
  echo "applied environment $name"
}

main "$@"
