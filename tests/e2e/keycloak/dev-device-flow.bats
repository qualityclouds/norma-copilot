#!/usr/bin/env bats
# Opt-in: the device flow of the plugin client against the ai-dev realm. It runs only when NORMA_DEV_USER and
# NORMA_DEV_PASSWORD_FILE are set (a dev user and a private file with its password); otherwise it is skipped.

@test "the device flow works against ai-dev: login, scope, refresh token and logout" {
  [ -n "${NORMA_DEV_USER:-}" ] && [ -n "${NORMA_DEV_PASSWORD_FILE:-}" ] || skip "set NORMA_DEV_USER and NORMA_DEV_PASSWORD_FILE to run the ai-dev check"
  run bash "$BATS_TEST_DIRNAME/dev-device-flow.sh"
  [ "$status" -eq 0 ]
  [[ $output == *'dev-device-flow: ok'* ]]
}
