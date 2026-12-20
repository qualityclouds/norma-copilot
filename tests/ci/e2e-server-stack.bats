#!/usr/bin/env bats
# The local E2E against the real server (QSA-2927): the override and the script keep to their own names and clean up.
bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  OVERRIDE="$ROOT/tests/e2e/server/compose.override.yml"
  SCRIPT="$ROOT/tests/e2e/server/run-local-server-e2e.sh"
}

@test "the override turns on the fake plugin token key and tags the image with the qsa-2927 suffix" {
  grep -q 'FAKE_PLUGIN_TOKEN_KEY=true' "$OVERRIDE"
  grep -q 'image: qai-orchestrator-test:qsa-2927$' "$OVERRIDE"
}

@test "the script names both projects qsa-2927-*, tags the image qsa-2927 and removes the volumes at the end" {
  grep -q '^SERVER_PROJECT=qsa-2927-server$' "$SCRIPT"
  grep -q '^KEYCLOAK_PROJECT=qsa-2927-keycloak$' "$SCRIPT"
  grep -q '^export TEST_IMAGE_TAG=qsa-2927$' "$SCRIPT"
  grep -q '^trap stop_stacks EXIT$' "$SCRIPT"
  [ "$(grep -c 'down -v' "$SCRIPT")" -eq 2 ]
}

@test "the script does not publish the fixed host ports of the stack" {
  grep -q 'ORCHESTRATOR_TEST_DB_PORT' "$SCRIPT"
  grep -q 'ORCHESTRATOR_E2E_TEST_API_PORT' "$SCRIPT"
}

@test "the script stops with a message when the stack folder is not given" {
  run env -u NORMA_SERVER_STACK_DIR bash "$SCRIPT"
  [ "$status" -ne 0 ]
  [[ $output == *NORMA_SERVER_STACK_DIR* ]]
}
