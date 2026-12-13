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
  *"--method"*) cat > /dev/null 2>&1 || true ;;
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
