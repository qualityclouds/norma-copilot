#!/usr/bin/env bash
# Creates or updates a GitHub environment so that only release tags can deploy to it, and only
# after a reviewer of the teams in "reviewer_teams" approves the run (the author cannot approve).
# Usage: apply-environment.sh OWNER/REPO ENVIRONMENT_JSON
# gh must be on PATH and signed in with admin rights on the repository. Safe to run again.
set -eu

die() {
  echo "apply-environment: $1" >&2
  exit 1
}

reviewers_json() {
  local repo="$1" file="$2" slug id
  while IFS= read -r slug; do
    id="$(gh api "orgs/${repo%%/*}/teams/$slug" --jq .id)"
    [ -n "$id" ] || die "team not found: $slug"
    jq -n --argjson id "$id" '{type: "Team", id: $id}'
  done < <(jq -r '.reviewer_teams[]?' "$file" | tr -d '\r') | jq -s .
}

put_environment() {
  local repo="$1" file="$2" name="$3" reviewers
  reviewers="$(reviewers_json "$repo" "$file")"
  jq -e --slurpfile cfg "$file" 'length == ($cfg[0].reviewer_teams | length)' <<< "$reviewers" > /dev/null ||
    die "a reviewer team of $file was not found"
  jq --argjson reviewers "$reviewers" \
    '{deployment_branch_policy, reviewers: $reviewers, prevent_self_review: (.prevent_self_review // false)}' "$file" |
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
  done < <(jq -r '.tag_patterns[]' "$file" | tr -d '\r')
  echo "applied environment $name"
}

main "$@"
