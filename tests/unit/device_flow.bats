#!/usr/bin/env bats
# Unit tests of device_flow.sh with answers of the old shape (no verification_uri_complete, no refresh_token).
bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config" NORMA_BROWSER_LOG="$BATS_TEST_TMPDIR/browser.log"
  NORMA_TMP=$BATS_TEST_TMPDIR
  NORMA_ISSUER=https://account.example.com/realms/test
  NORMA_CLIENT_ID=plugin
  # shellcheck source=../../scripts/lib/json.sh
  . "$ROOT/scripts/lib/json.sh"
  # shellcheck source=../../scripts/lib/git.sh
  . "$ROOT/scripts/lib/git.sh"
  # shellcheck source=../../scripts/lib/turn_state.sh
  . "$ROOT/scripts/lib/turn_state.sh"
  # shellcheck source=../../scripts/lib/credential_store.sh
  . "$ROOT/scripts/lib/credential_store.sh"
  # shellcheck source=../../scripts/lib/device_flow.sh
  . "$ROOT/scripts/lib/device_flow.sh"
  # token_post is replaced: the body is TOKEN_BODY and the status is TOKEN_STATUS.
  token_post() { printf '%s' "$TOKEN_BODY" > "$NORMA_TMP/token.body"; printf '%s' "$TOKEN_STATUS"; }
}

@test "the browser opens the verification_uri when the answer has no verification_uri_complete" {
  TOKEN_STATUS=200
  TOKEN_BODY='{"device_code":"d1","user_code":"AB-CD","verification_uri":"https://account.example.com/realms/test/device","expires_in":600,"interval":5}'
  request_device_code
  [ "$(cat "$NORMA_BROWSER_LOG")" = 'https://account.example.com/realms/test/device' ]
  [ "$(pair_get code "$NORMA_DEVICE_STATE")" = AB-CD ]
}

@test "the device page of the issuer is used when the answer has no URL at all" {
  TOKEN_STATUS=200
  TOKEN_BODY='{"device_code":"d2","user_code":"EF-GH","expires_in":600}'
  request_device_code
  [ "$(pair_get uri "$NORMA_DEVICE_STATE")" = "$NORMA_ISSUER/device" ]
  [ "$(pair_get interval "$NORMA_DEVICE_STATE")" = 5 ]
}

@test "no device code is made when Keycloak does not answer 200" {
  TOKEN_STATUS=500
  TOKEN_BODY=boom
  run ! request_device_code
  [ -z "$(read_device_state "$NORMA_ISSUER")" ]
}

@test "a refresh answer without refresh_token keeps the stored refresh token" {
  save_credential "$NORMA_ISSUER" 'access=old;refresh=OLD-REFRESH;exp=1'
  TOKEN_STATUS=200
  TOKEN_BODY='{"access_token":"new-access","expires_in":300}'
  refresh_credential
  [ "$NORMA_ACCESS" = new-access ]
  stored=$(read_credential "$NORMA_ISSUER")
  [ "$(pair_get refresh "$stored")" = OLD-REFRESH ]
  [ "$(pair_get access "$stored")" = new-access ]
}

@test "invalid_grant clears the credential and a 503 keeps it" {
  save_credential "$NORMA_ISSUER" 'access=old;refresh=R;exp=1'
  TOKEN_STATUS=503; TOKEN_BODY=''
  refresh_credential
  [ "$NORMA_REFRESH_RESULT" = unavailable ]
  [ -n "$(read_credential "$NORMA_ISSUER")" ]
  TOKEN_STATUS=400; TOKEN_BODY='{"error":"invalid_grant"}'
  refresh_credential
  [ "$NORMA_REFRESH_RESULT" = nocredential ]
  [ -z "$(read_credential "$NORMA_ISSUER")" ]
}
