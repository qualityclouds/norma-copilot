#!/usr/bin/env bats
# apply-rulesets.sh with a fake gh that records its calls.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  WORK="$(mktemp -d)"
  mkdir -p "$WORK/bin"
  export CALLS="$WORK/calls.log"
  export LIST_RESULT=""
  cat > "$WORK/bin/gh" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$*" in
  *"--method"*) cat > "$(dirname "$CALLS")/body.json" ;;
  *) printf '%s' "$LIST_RESULT" ;;
esac
FAKE
  chmod +x "$WORK/bin/gh"
  export PATH="$WORK/bin:$PATH"
  RULESET="$ROOT/.github/rulesets/main.json"
}

teardown() {
  rm -rf "$WORK"
}

@test "creates the ruleset when it is absent" {
  run bash "$ROOT/.github/scripts/apply-rulesets.sh" acme/repo "$RULESET"
  [ "$status" -eq 0 ]
  grep -q -- "--method POST repos/acme/repo/rulesets" "$CALLS"
  run grep -q -- "--method PUT" "$CALLS"
  [ "$status" -ne 0 ]
}

@test "updates the ruleset with its id when it exists" {
  LIST_RESULT="4242" run bash "$ROOT/.github/scripts/apply-rulesets.sh" acme/repo "$RULESET"
  [ "$status" -eq 0 ]
  grep -q -- "--method PUT repos/acme/repo/rulesets/4242" "$CALLS"
  run grep -q -- "--method POST" "$CALLS"
  [ "$status" -ne 0 ]
}

@test "fails with a missing file" {
  run bash "$ROOT/.github/scripts/apply-rulesets.sh" acme/repo "$WORK/none.json"
  [ "$status" -eq 1 ]
  [[ "$output" == *"file not found"* ]]
}

@test "fails with the wrong number of arguments" {
  run bash "$ROOT/.github/scripts/apply-rulesets.sh" acme/repo
  [ "$status" -eq 1 ]
  [[ "$output" == *"usage"* ]]
}

@test "the main ruleset requires ci-ok and lets only admins bypass through a pull request" {
  [ "$(jq -r '.rules[] | select(.type=="required_status_checks") | .parameters.required_status_checks[0].context' "$RULESET")" = "ci-ok" ]
  [ "$(jq -r '.rules[] | select(.type=="required_status_checks") | .parameters.required_status_checks[0].integration_id' "$RULESET")" = "15368" ]
  [ "$(jq -r '[.rules[].type] | sort | join(",")' "$RULESET")" = "deletion,non_fast_forward,pull_request,required_status_checks" ]
  [ "$(jq -r '.rules[] | select(.type=="pull_request") | .parameters.required_approving_review_count' "$RULESET")" = "1" ]
  [ "$(jq -r '.rules[] | select(.type=="pull_request") | .parameters.require_code_owner_review' "$RULESET")" = "true" ]
  [ "$(jq -c '.bypass_actors' "$RULESET")" = '[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"pull_request"}]' ]
}

@test "the tag ruleset limits release tags to admins and the release app" {
  TAGS="$ROOT/.github/rulesets/tags.json"
  [ "$(jq -r .target "$TAGS")" = "tag" ]
  [ "$(jq -r '.conditions.ref_name.include[0]' "$TAGS")" = "refs/tags/v*" ]
  [ "$(jq -r '[.rules[].type] | sort | join(",")' "$TAGS")" = "creation,deletion,update" ]
  [ "$(jq -r '[.bypass_actors[] | "\(.actor_type):\(.actor_id)"] | sort | join(",")' "$TAGS")" = "RepositoryRole:5" ]
}

@test "RELEASE_APP_ID adds the release app as a bypass actor" {
  RELEASE_APP_ID=4242 run bash "$ROOT/.github/scripts/apply-rulesets.sh" acme/repo "$ROOT/.github/rulesets/tags.json"
  [ "$status" -eq 0 ]
  [ "$(jq -r '[.bypass_actors[] | "\(.actor_type):\(.actor_id)"] | sort | join(",")' "$WORK/body.json")" = "Integration:4242,RepositoryRole:5" ]
}

@test "without RELEASE_APP_ID the ruleset is sent as it is in the file" {
  run bash "$ROOT/.github/scripts/apply-rulesets.sh" acme/repo "$ROOT/.github/rulesets/tags.json"
  [ "$status" -eq 0 ]
  [ "$(jq -S . "$WORK/body.json")" = "$(jq -S . "$ROOT/.github/rulesets/tags.json")" ]
}

@test "the main ruleset drops an approval after a new push and needs the approval to be on the last push" {
  run jq -e '.rules[] | select(.type == "pull_request") | .parameters
    | .dismiss_stale_reviews_on_push == true and .require_last_push_approval == true' "$RULESET"
  [ "$status" -eq 0 ]
}
