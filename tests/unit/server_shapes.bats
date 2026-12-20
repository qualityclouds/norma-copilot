#!/usr/bin/env bats
# Unit tests of answers and inputs of the old or odd shape: null fields, a body with no refresh_token, a hook input
# with a null transcriptPath and toolArgs as a JSON string. The answer without the X-Norma-When-Unchecked header is in
# tests/integration/hooks.bats (a 200 answer without the header keeps the stored value).
bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config" NORMA_BROWSER_LOG="$BATS_TEST_TMPDIR/browser.log"
  NORMA_TMP=$BATS_TEST_TMPDIR
  NORMA_ISSUER=https://account.example.com/realms/test
  NORMA_CLIENT_ID=plugin
  NORMA_DEADLINE=$(($(date +%s) + 60))
  for module in json git turn_state credential_store device_flow norma_api status_view hook_input session_log; do
    # shellcheck source=/dev/null
    . "$ROOT/scripts/lib/$module.sh"
  done
}

@test "a status body with last_live_check null and not_in_norma shows the none and not known lines" {
  run status_server_lines ok '{"account":{"user_id":"u-9","username":null},"organisation":null,"repository":{"status":"not_in_norma","id":null,"name":null,"url":null,"message":null},"last_live_check":null}'
  [ "$status" -eq 0 ]
  [[ $output == *'Norma account: u-9'* && $output == *'Organization: not known'* && $output == *'Norma knows this repository: no.'* ]]
  [[ $output == *'Last live check that Norma recorded: none'* ]]
}

@test "a device answer with interval null and no verification_uri_complete gets the default interval and the plain URI" {
  token_post() {
    printf '%s' '{"device_code":"d1","user_code":"AB-CD","verification_uri":"https://account.example.com/realms/test/device","expires_in":600,"interval":null}' > "$NORMA_TMP/token.body"
    printf 200
  }
  request_device_code
  [ "$(pair_get interval "$NORMA_DEVICE_STATE")" = 5 ]
  [ "$(cat "$NORMA_BROWSER_LOG")" = 'https://account.example.com/realms/test/device' ]
}

@test "a token answer without refresh_token saves the access token and keeps the old refresh token" {
  save_token_body '{"access_token":"new-access","expires_in":300}' old-refresh
  stored=$(read_credential "$NORMA_ISSUER")
  [ "$(pair_get access "$stored")" = new-access ]
  [ "$(pair_get refresh "$stored")" = old-refresh ]
}

@test "a hook input with transcriptPath null and toolArgs as a JSON string is read" {
  input='{"sessionId":"s1","cwd":"/w","toolName":"bash","toolArgs":"{\"command\":\"git commit -m x\"}","transcriptPath":null}'
  [ -z "$(hook_field "$input" transcriptPath transcript_path)" ]
  [ "$(hook_tool_command "$input")" = 'git commit -m x' ]
  [ "$(find_model "$(hook_field "$input" transcriptPath transcript_path)" call-1)" = unknown ]
}
