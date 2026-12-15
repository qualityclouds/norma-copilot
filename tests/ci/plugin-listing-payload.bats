#!/usr/bin/env bats
# plugin-listing-payload.mjs: the payload fields come from plugin.json.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  WORK="$(mktemp -d)"
  cp "$ROOT/plugin.json" "$WORK/plugin.json"
}

teardown() {
  rm -rf "$WORK"
}

# run_payload [VAR=value ...]: runs the script in the temp folder with a clean environment.
run_payload() {
  cd "$WORK" || return 1
  run env -u REPO -u SHA -u REF "$@" node "$ROOT/.github/scripts/plugin-listing-payload.mjs"
}

@test "the fields come from plugin.json" {
  run_payload REPO=acme/plug SHA=abc123
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -r .name)" = "$(jq -r .name "$WORK/plugin.json")" ]
  [ "$(echo "$output" | jq -r .version)" = "$(jq -r .version "$WORK/plugin.json")" ]
  [ "$(echo "$output" | jq -r .license)" = "$(jq -r .license "$WORK/plugin.json")" ]
}

@test "the source has repo and sha and no ref without REF" {
  run_payload REPO=acme/plug SHA=abc123
  [ "$(echo "$output" | jq -r .source.repo)" = "acme/plug" ]
  [ "$(echo "$output" | jq -r .source.sha)" = "abc123" ]
  [ "$(echo "$output" | jq '.source | has("ref")')" = "false" ]
}

@test "the source has a ref when REF is set" {
  run_payload REPO=acme/plug SHA=abc123 REF=v1.2.3
  [ "$(echo "$output" | jq -r .source.ref)" = "v1.2.3" ]
}

@test "it fails without REPO" {
  run_payload SHA=abc123
  [ "$status" -eq 1 ]
  [[ "$output" == *"REPO is not set"* ]]
}

@test "it fails without SHA" {
  run_payload REPO=acme/plug
  [ "$status" -eq 1 ]
  [[ "$output" == *"SHA is not set"* ]]
}
