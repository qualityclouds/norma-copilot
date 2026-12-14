#!/usr/bin/env bats
# Opt-in: the real hook script and the device flow of the plugin client against the ai-dev realm (dev-device-flow.sh).
# It runs only when NORMA_E2E_AI_DEV=1 (the user and the password come from the qc-api-call setup) or when NORMA_DEV_USER
# and NORMA_DEV_PASSWORD_FILE are set; otherwise it is skipped.

@test "the hook works against ai-dev: login, claims, refresh with rotation and logout" {
  [ -n "${NORMA_E2E_AI_DEV:-}" ] || [ -n "${NORMA_DEV_USER:-}" ] || skip "set NORMA_E2E_AI_DEV=1 (or NORMA_DEV_USER and NORMA_DEV_PASSWORD_FILE) to run the ai-dev check"
  run bash "$BATS_TEST_DIRNAME/dev-device-flow.sh"
  [ "$status" -eq 0 ]
  [[ $output == *'dev-device-flow: ok'* ]]
}
