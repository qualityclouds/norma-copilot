#!/usr/bin/env bats
# ci-ok.sh: the decision of the ci-ok check, including the release override of plugin-gates.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SCRIPT="$ROOT/.github/scripts/ci-ok.sh"
}

needs_json() {
  printf '{"plugin-gates":{"result":"%s"},"bats":{"result":"%s"}}' "$1" "$2"
}

@test "passes when every job succeeded" {
  NEEDS_JSON="$(needs_json success success)" run bash "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "fails when a job failed" {
  NEEDS_JSON="$(needs_json success failure)" run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"a job ended with: failure (bats)"* ]]
}

@test "fails when plugin-gates failed" {
  NEEDS_JSON="$(needs_json failure success)" run bash "$SCRIPT"
  [ "$status" -eq 1 ]
}

@test "fails when plugin-gates is skipped without the override" {
  NEEDS_JSON="$(needs_json skipped success)" run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"a job ended with: skipped (plugin-gates)"* ]]
}

@test "passes when plugin-gates is skipped by the override" {
  NEEDS_JSON="$(needs_json skipped success)" SKIP_PLUGIN_GATES=true run bash "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "the override does not excuse a failed plugin-gates" {
  NEEDS_JSON="$(needs_json failure success)" SKIP_PLUGIN_GATES=true run bash "$SCRIPT"
  [ "$status" -eq 1 ]
}

@test "the override skips only plugin-gates" {
  NEEDS_JSON="$(needs_json skipped skipped)" SKIP_PLUGIN_GATES=true run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"(bats)"* ]]
}

@test "fails without the needs context" {
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"NEEDS_JSON is not set"* ]]
}
