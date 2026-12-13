#!/usr/bin/env bats
# set-marketplace-ref.sh on a copy of the marketplace fixtures.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SCRIPT="$ROOT/.github/scripts/set-marketplace-ref.sh"
  FILE="$(mktemp)"
  cp "$BATS_TEST_DIRNAME/fixtures/marketplace-ok.json" "$FILE"
}

teardown() {
  rm -f "$FILE"
}

@test "sets the ref of the plugin source" {
  run bash "$SCRIPT" v1.3.0 "$FILE"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.plugins[0].source.ref' "$FILE")" = "v1.3.0" ]
  [ "$(jq -r '.plugins[0].source.repo' "$FILE")" = "qualityclouds/norma-copilot" ]
  [ "$(jq -r '.plugins[0].version' "$FILE")" = "1.3.0" ]
}

@test "rejects a tag that is not a release tag" {
  run bash "$SCRIPT" main "$FILE"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not a release tag"* ]]
  [ "$(jq -r '.plugins[0].source.ref' "$FILE")" = "v1.2.3" ]
}

@test "rejects a file without the plugin" {
  cp "$BATS_TEST_DIRNAME/fixtures/marketplace-missing.json" "$FILE"
  run bash "$SCRIPT" v1.3.0 "$FILE"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not exactly one plugin"* ]]
}

@test "rejects a missing file" {
  run bash "$SCRIPT" v1.3.0 "$FILE.absent"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not found"* ]]
}

@test "rejects a call without a tag" {
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"usage"* ]]
}

@test "the real marketplace file keeps a valid shape after a bump" {
  cp "$ROOT/.github/plugin/marketplace.json" "$FILE"
  run bash "$SCRIPT" v9.9.9 "$FILE"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.plugins[0].source.source' "$FILE")" = "github" ]
  [ "$(jq -r '.plugins[0].source.ref' "$FILE")" = "v9.9.9" ]
  [ "$(jq -r '.plugins[0].version' "$FILE")" = "9.9.9" ]
}
