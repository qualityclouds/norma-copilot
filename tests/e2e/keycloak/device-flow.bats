#!/usr/bin/env bats
# E2E tests of the device flow against a real Keycloak 26.4.7 (compose.yml) and of norma-hook.sh with it.
# Start Keycloak first: docker compose -f tests/e2e/keycloak/compose.yml up -d, then tests/e2e/keycloak/wait-for-keycloak.sh
# NORMA_E2E_KEYCLOAK sets the base URL (default: the free port of the compose project, from keycloak-url.sh). NORMA_E2E_REQUIRED=1 fails instead of skipping.
# NORMA_E2E_AI_DEV=1 adds a read-only check of the discovery document of the ai-dev realm.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"
  BASE=$(bash "$ROOT/tests/e2e/keycloak/keycloak-url.sh" 2> /dev/null || printf http://127.0.0.1:9)
  ISSUER=$BASE/realms/norma-plugin-test
  if ! curl -sf --max-time 5 "$ISSUER/.well-known/openid-configuration" > /dev/null; then
    [ -z "${NORMA_E2E_REQUIRED:-}" ] || { echo "Keycloak is not reachable at $BASE" >&2; return 1; }
    skip "Keycloak is not reachable at $BASE"
  fi
}

token_form() { curl -s -X POST "$ISSUER/protocol/openid-connect/token" -d client_id=norma-copilot-plugin "$@"; }

new_device_request() {
  DEVICE=$(curl -s -X POST "$ISSUER/protocol/openid-connect/auth/device" -d client_id=norma-copilot-plugin -d 'scope=openid offline_access livecheck-plugin')
}

# password_file: the password of the test user in a private file (the script never takes it on a command line).
password_file() {
  printf 'plugin-test-password\n' > "$BATS_TEST_TMPDIR/pw"
  chmod 600 "$BATS_TEST_TMPDIR/pw"
  printf '%s' "$BATS_TEST_TMPDIR/pw"
}

approve_device() {
  bash "$ROOT/tests/e2e/keycloak/device-login.sh" "$(jq -r .verification_uri_complete <<< "$DEVICE")" plugin-test-user "$(password_file)"
}

# login: a device request, the approval, and the token answer in TOKENS (waits for the polling interval).
login() {
  new_device_request
  approve_device
  sleep 6
  TOKENS=$(token_form -d grant_type=urn:ietf:params:oauth:grant-type:device_code -d "device_code=$(jq -r .device_code <<< "$DEVICE")")
}

@test "the device authorization answer has the fields the plugin reads" {
  new_device_request
  for key in device_code user_code verification_uri verification_uri_complete interval expires_in; do
    [ "$(jq -r --arg k "$key" '.[$k] | type' <<< "$DEVICE")" != null ]
  done
  [[ $(jq -r .verification_uri_complete <<< "$DEVICE") == "$ISSUER"/device* ]]
}

@test "the token endpoint answers authorization_pending before the approval" {
  new_device_request
  sleep 6
  answer=$(token_form -d grant_type=urn:ietf:params:oauth:grant-type:device_code -d "device_code=$(jq -r .device_code <<< "$DEVICE")")
  [ "$(jq -r .error <<< "$answer")" = authorization_pending ]
}

@test "after the approval the token answer has an access token, a refresh token and the scope of the plugin" {
  login
  [ -n "$(jq -r '.access_token // empty' <<< "$TOKENS")" ]
  [ -n "$(jq -r '.refresh_token // empty' <<< "$TOKENS")" ]
  [[ $(jq -r .scope <<< "$TOKENS") == *livecheck-plugin* ]]
  [[ $(jq -r .scope <<< "$TOKENS") == *offline_access* ]]
}

@test "a refresh gives a new refresh token and the old one is refused" {
  login
  old=$(jq -r .refresh_token <<< "$TOKENS")
  next=$(token_form -d grant_type=refresh_token -d "refresh_token=$old")
  [ -n "$(jq -r '.refresh_token // empty' <<< "$next")" ]
  [ "$(jq -r .refresh_token <<< "$next")" != "$old" ]
  again=$(token_form -d grant_type=refresh_token -d "refresh_token=$old")
  [ "$(jq -r .error <<< "$again")" = invalid_grant ]
}

@test "a revoked refresh token gives invalid_grant" {
  login
  token=$(jq -r .refresh_token <<< "$TOKENS")
  [ "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$ISSUER/protocol/openid-connect/revoke" -d "token=$token" -d token_type_hint=refresh_token -d client_id=norma-copilot-plugin)" = 200 ]
  answer=$(token_form -d grant_type=refresh_token -d "refresh_token=$token")
  [ "$(jq -r .error <<< "$answer")" = invalid_grant ]
}

@test "norma-hook.sh logs in with the real Keycloak, keeps the credential and refreshes with rotation" {
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config" COPILOT_PLUGIN_DATA="$BATS_TEST_TMPDIR/data" NORMA_BROWSER_LOG="$BATS_TEST_TMPDIR/browser.log"
  export NORMA_ISSUER=$ISSUER NORMA_API_BASE=http://127.0.0.1:9
  repo="$BATS_TEST_TMPDIR/repo"
  git init -q "$repo"
  git -C "$repo" remote add origin https://github.com/acme/demo.git
  printf 'print(2)\n' > "$repo/app.py"
  git -C "$repo" add app.py
  input=$(jq -nc --arg cwd "$repo" '{sessionId: "s1", cwd: $cwd, toolCallId: "c1", toolName: "bash", toolArgs: {command: "git commit -m x"}}')
  run bash "$ROOT/scripts/norma-hook.sh" preToolUse <<< "$input"
  [[ $output == *'Norma: log in to check the code of GitHub Copilot'* ]]
  bash "$ROOT/tests/e2e/keycloak/device-login.sh" "$(head -n 1 "$NORMA_BROWSER_LOG")" plugin-test-user "$(password_file)"
  sleep 6
  run bash "$ROOT/scripts/norma-hook.sh" preToolUse <<< "$input"
  [[ $output == *'Norma: Norma is not available. 1 file is not checked.'* ]]
  # shellcheck source=../../../scripts/lib/turn_state.sh
  . "$ROOT/scripts/lib/turn_state.sh"
  # shellcheck source=../../../scripts/lib/credential_store.sh
  . "$ROOT/scripts/lib/credential_store.sh"
  stored=$(read_credential "$ISSUER")
  [ -n "$(pair_get refresh "$stored")" ]
  save_credential "$ISSUER" "access=expired;refresh=$(pair_get refresh "$stored");exp=1"
  run bash "$ROOT/scripts/norma-hook.sh" preToolUse <<< "$input"
  after=$(read_credential "$ISSUER")
  [ -n "$(pair_get refresh "$after")" ]
  [ "$(pair_get refresh "$after")" != "$(pair_get refresh "$stored")" ]
  [ "$(pair_get access "$after")" != expired ]
}

@test "dev-device-flow.sh runs the real hook, checks the claims and the rotation, and logs out with 204 (against the local realm)" {
  printf 'plugin-test-password\n' > "$BATS_TEST_TMPDIR/pw"
  chmod 600 "$BATS_TEST_TMPDIR/pw"
  NORMA_DEV_ISSUER=$ISSUER NORMA_DEV_USER=plugin-test-user NORMA_DEV_PASSWORD_FILE="$BATS_TEST_TMPDIR/pw" run bash "$ROOT/tests/e2e/keycloak/dev-device-flow.sh"
  [ "$status" -eq 0 ]
  [[ $output == *'logout 204'* ]]
  [[ $output == *'dev-device-flow: ok'* ]]
}

@test "the ai-dev realm publishes a device authorization endpoint (read-only, needs NORMA_E2E_AI_DEV=1)" {
  [ -n "${NORMA_E2E_AI_DEV:-}" ] || skip "set NORMA_E2E_AI_DEV=1 to read the discovery document of ai-dev"
  doc=$(curl -sf --max-time 15 https://identity.qualityclouds.com/realms/ai-dev/.well-known/openid-configuration)
  [ -n "$(jq -r '.device_authorization_endpoint // empty' <<< "$doc")" ]
  jq -e '.grant_types_supported | index("urn:ietf:params:oauth:grant-type:device_code")' <<< "$doc" > /dev/null
}
