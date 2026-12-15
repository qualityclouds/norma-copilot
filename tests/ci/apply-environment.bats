#!/usr/bin/env bats
# apply-environment.sh with a fake gh that records its calls.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  WORK="$(mktemp -d)"
  mkdir -p "$WORK/bin"
  export CALLS="$WORK/calls.log"
  export POLICY_ID=""
  cat > "$WORK/bin/gh" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$*" in
  *"--method PUT"*) cat > "$(dirname "$CALLS")/body.json" ;;
  *"--method"*) cat > /dev/null 2>&1 || true ;;
  *"/teams/"*) printf '%s' "${TEAM_ID-555}" ;;
  *) printf '%s' "$POLICY_ID" ;;
esac
FAKE
  chmod +x "$WORK/bin/gh"
  export PATH="$WORK/bin:$PATH"
  ENV_FILE="$ROOT/.github/environments/code-signing.json"
}

teardown() {
  rm -rf "$WORK"
}

@test "sets custom policies and adds the tag pattern when it is missing" {
  run bash "$ROOT/.github/scripts/apply-environment.sh" acme/repo "$ENV_FILE"
  [ "$status" -eq 0 ]
  grep -q -- "--method PUT repos/acme/repo/environments/code-signing" "$CALLS"
  grep -q -- "--method POST repos/acme/repo/environments/code-signing/deployment-branch-policies -f name=v\*.\*.\* -f type=tag" "$CALLS"
}

@test "does not add the tag pattern twice" {
  POLICY_ID="77" run bash "$ROOT/.github/scripts/apply-environment.sh" acme/repo "$ENV_FILE"
  [ "$status" -eq 0 ]
  run grep -q -- "--method POST" "$CALLS"
  [ "$status" -ne 0 ]
}

@test "fails with a missing file" {
  run bash "$ROOT/.github/scripts/apply-environment.sh" acme/repo "$WORK/none.json"
  [ "$status" -eq 1 ]
  [[ "$output" == *"file not found"* ]]
}

@test "fails with the wrong number of arguments" {
  run bash "$ROOT/.github/scripts/apply-environment.sh" acme/repo
  [ "$status" -eq 1 ]
  [[ "$output" == *"usage"* ]]
}

@test "the environment file allows only release tags" {
  [ "$(jq -c .tag_patterns "$ENV_FILE")" = '["v*.*.*"]' ]
  [ "$(jq -r .deployment_branch_policy.custom_branch_policies "$ENV_FILE")" = "true" ]
  [ "$(jq -r .deployment_branch_policy.protected_branches "$ENV_FILE")" = "false" ]
}

@test "the environment requires DevOps reviewers and no self review" {
  [ "$(jq -c .reviewer_teams "$ENV_FILE")" = '["devops"]' ]
  [ "$(jq -r .prevent_self_review "$ENV_FILE")" = "true" ]
}

@test "the PUT sends the reviewers and prevent_self_review with the branch policy" {
  run bash "$ROOT/.github/scripts/apply-environment.sh" acme/repo "$ENV_FILE"
  [ "$status" -eq 0 ]
  grep -q -- "orgs/acme/teams/devops" "$CALLS"
  [ "$(jq -c '.reviewers' "$WORK/body.json")" = '[{"type":"Team","id":555}]' ]
  [ "$(jq -r '.prevent_self_review' "$WORK/body.json")" = "true" ]
  [ "$(jq -r '.deployment_branch_policy.custom_branch_policies' "$WORK/body.json")" = "true" ]
}

@test "fails and sends nothing when a reviewer team is not found" {
  TEAM_ID="" run bash "$ROOT/.github/scripts/apply-environment.sh" acme/repo "$ENV_FILE"
  [ "$status" -eq 1 ]
  [[ "$output" == *"reviewer team"* ]]
  run grep -q -- "--method" "$CALLS"
  [ "$status" -ne 0 ]
}

@test "the release-pr environment has no reviewers and allows only release tags" {
  file="$ROOT/.github/environments/release-pr.json"
  [ "$(jq -r .name "$file")" = "release-pr" ]
  [ "$(jq -c .tag_patterns "$file")" = '["v*.*.*"]' ]
  [ "$(jq -c .reviewer_teams "$file")" = "[]" ]
  [ "$(jq -r .deployment_branch_policy.custom_branch_policies "$file")" = "true" ]
  run bash "$ROOT/.github/scripts/apply-environment.sh" acme/repo "$file"
  [ "$status" -eq 0 ]
  grep -q -- "--method PUT repos/acme/repo/environments/release-pr" "$CALLS"
}
