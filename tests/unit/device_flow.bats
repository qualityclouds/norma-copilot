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
  # These tests never use the real Keychain of macOS: the file backend keeps each test apart.
  secret_backend() { printf 'file'; }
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

@test "refresh_with_lock makes no token POST when another hook holds the lock, and answers unavailable" {
  save_credential "$NORMA_ISSUER" 'access=old;refresh=R;exp=1'
  mkdir -p "$(secret_folder)/refresh.lock"
  NORMA_DEADLINE=$(($(date +%s) + 8))
  TOKEN_STATUS=200; TOKEN_BODY='{"access_token":"new-access","expires_in":300}'
  token_post() { printf 'post\n' >> "$NORMA_TMP/posts"; }
  refresh_with_lock
  [ "$NORMA_REFRESH_RESULT" = unavailable ]
  [ -z "${NORMA_ACCESS:-}" ]
  [ ! -e "$NORMA_TMP/posts" ]
}

@test "refresh_with_lock uses the credential that the other hook saved while it waited" {
  save_credential "$NORMA_ISSUER" "access=saved;refresh=R2;exp=$(($(date +%s) + 600))"
  mkdir -p "$(secret_folder)/refresh.lock"
  NORMA_DEADLINE=$(($(date +%s) + 8))
  token_post() { printf 'post\n' >> "$NORMA_TMP/posts"; }
  refresh_with_lock
  [ "$NORMA_ACCESS" = saved ]
  [ ! -e "$NORMA_TMP/posts" ]
}

@test "refresh_with_lock does not repeat the refresh when it ran and the credential could not be saved" {
  save_credential "$NORMA_ISSUER" 'access=old;refresh=R;exp=1'
  TOKEN_STATUS=200; TOKEN_BODY='{"access_token":"new-access","expires_in":300}'
  token_post() { printf 'post\n' >> "$NORMA_TMP/posts"; printf '%s' "$TOKEN_BODY" > "$NORMA_TMP/token.body"; printf '200'; }
  save_credential() { return 1; }
  refresh_with_lock
  [ "$(wc -l < "$NORMA_TMP/posts")" -eq 1 ]
}

@test "token_is_fresh never evaluates a stored exp that is not a number" {
  token_is_fresh 'access=x;exp=a[$(touch '"$BATS_TEST_TMPDIR"'/P)];refresh=r;exp=1' || true
  [ ! -e "$BATS_TEST_TMPDIR/P" ]
  run ! token_is_fresh 'access=x;exp=abc;refresh=r'
}

@test "poll_device_token restarts on a stored state with a non-numeric last or interval" {
  poll_device_token 'dc=d;code=c;uri=u;interval=5;exp=9999999999;last=a[$(touch '"$BATS_TEST_TMPDIR"'/P)]'
  [ ! -e "$BATS_TEST_TMPDIR/P" ]
  [ "$NORMA_STEP" = restart ]
  poll_device_token 'dc=d;code=c;uri=u;interval=x;exp=9999999999;last=1'
  [ "$NORMA_STEP" = restart ]
}

@test "a device code or token with ';exp=' or '\$(...)' is never stored" {
  TOKEN_STATUS=200
  TOKEN_BODY='{"device_code":"d;exp=a[$(touch P)]","user_code":"AB-CD","expires_in":600}'
  run ! request_device_code
  [ -z "$(read_device_state "$NORMA_ISSUER")" ]
  TOKEN_BODY='{"access_token":"x;exp=1","refresh_token":"r$(id)","expires_in":300}'
  save_credential "$NORMA_ISSUER" 'access=old;refresh=R;exp=1'
  refresh_credential
  [ "$(pair_get refresh "$(read_credential "$NORMA_ISSUER")")" = R ]
  [ "$(pair_get access "$(read_credential "$NORMA_ISSUER")")" = old ]
}

@test "a verification URI outside the issuer origin is replaced by the device page" {
  TOKEN_STATUS=200
  TOKEN_BODY='{"device_code":"d3","user_code":"IJ-KL","verification_uri":"https://evil.example.org/x;y","expires_in":600}'
  request_device_code
  [ "$(pair_get uri "$NORMA_DEVICE_STATE")" = "$NORMA_ISSUER/device" ]
}
