#!/usr/bin/env bash
# Opt-in check of the real hook script with the device flow of a Keycloak realm (default: ai-dev of Norma). It runs
# scripts/norma-hook.sh with NORMA_ISSUER set and NORMA_API_BASE set to the stub of the plugin (tests/stub), in this order:
#   1. preToolUse (a commit): logs the login message and the browser URL with the issuer origin;
#   2. device-login.sh approves the code; the second call stores the token and sends it as Bearer to the stub; the claims
#      of the token are decoded (azp, aud, iss, exp - iat);
#   3. the stored access token is forced to expire; the third call refreshes and stores the rotated refresh token;
#   4. at the end the offline session is logged out (POST logout with client_id and refresh_token, answer 204) and the
#      stored credential is cleared.
# The user and the password come from the qc-api-call setup (dev-credentials.py), or from NORMA_DEV_USER and
# NORMA_DEV_PASSWORD_FILE (the first line of a file with mode 600). The password never goes on a command line or to the output.
# Env: NORMA_DEV_ISSUER (default ai-dev), NORMA_DEV_AUDIENCE (default livecheck-plugin-api).
set -eu

issuer=${NORMA_DEV_ISSUER:-https://identity.qualityclouds.com/realms/ai-dev}
audience=${NORMA_DEV_AUDIENCE:-livecheck-plugin-api}
client=norma-copilot-plugin
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/../../.." && pwd)
work=$(mktemp -d)
stub_pid=''
refresh=''

fail() { echo "dev-device-flow: $*" >&2; exit 1; }

logout() {
  local code
  [ -n "$refresh" ] || return 0
  printf '%s' "$refresh" > "$work/rt"
  code=$(cd "$work" && curl -s --max-time 20 -o /dev/null -w '%{http_code}' -X POST "$issuer/protocol/openid-connect/logout" -d "client_id=$client" --data-urlencode 'refresh_token@rt') || code=000
  refresh=''
  [ "$code" = 204 ] || fail "the logout gave $code, not 204"
  echo "dev-device-flow: logout 204"
}

cleanup() {
  logout || true
  [ -z "$stub_pid" ] || kill "$stub_pid" 2> /dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

# claim FILTER JWT [AUDIENCE]: a jq filter over the payload of the token (base64url, padded); $a is the audience.
claim() {
  local part
  part=$(printf '%s' "$2" | cut -d. -f2 | tr '_-' '/+')
  while [ $(( ${#part} % 4 )) -ne 0 ]; do part="$part="; done
  printf '%s' "$part" | base64 -d 2> /dev/null | jq -c --arg a "${3:-}" "$1"
}

if [ -n "${NORMA_DEV_USER:-}" ] && [ -r "${NORMA_DEV_PASSWORD_FILE:-}" ]; then
  user=$NORMA_DEV_USER
  cp "$NORMA_DEV_PASSWORD_FILE" "$work/pw"; chmod 600 "$work/pw"
else
  user=$(python "$here/dev-credentials.py" "$work") || fail "set NORMA_DEV_USER and NORMA_DEV_PASSWORD_FILE, or set up qc-api-call"
fi

python "$root/tests/stub/norma_stub.py" 0 > "$work/stub.out" 2> /dev/null &
stub_pid=$!
until [ -s "$work/stub.out" ]; do sleep 0.2; done
port=$(head -n 1 "$work/stub.out")
curl -sf -X POST "http://127.0.0.1:$port/_stub/config" -d '{"accept_any_token": true}' > /dev/null

export NORMA_ISSUER=$issuer NORMA_API_BASE="http://127.0.0.1:$port" XDG_CONFIG_HOME="$work/config" COPILOT_PLUGIN_DATA="$work/data" NORMA_BROWSER_LOG="$work/browser.log"
repo="$work/repo"
git init -q "$repo"
git -C "$repo" remote add origin https://github.com/acme/demo.git
printf 'print(2)\n' > "$repo/app.py"
git -C "$repo" add app.py
input=$(jq -nc --arg cwd "$repo" '{sessionId: "s1", cwd: $cwd, toolCallId: "c1", toolName: "bash", toolArgs: {command: "git commit -m x"}}')
hook() { bash "$root/scripts/norma-hook.sh" preToolUse <<< "$input"; }
# shellcheck source=../../../scripts/lib/turn_state.sh
. "$root/scripts/lib/turn_state.sh"
# shellcheck source=../../../scripts/lib/credential_store.sh
. "$root/scripts/lib/credential_store.sh"

out=$(hook)
[[ $out == *'Norma: log in to check the code of GitHub Copilot'* ]] || fail "the first call did not log the login message"
url=$(head -n 1 "$NORMA_BROWSER_LOG")
origin=$(printf '%s' "$issuer" | sed 's|^\([a-z]*://[^/]*\).*|\1|')
[[ $url == "$origin"/* ]] || fail "the browser URL is not on the issuer origin"
bash "$here/device-login.sh" "$url" "$user" "$work/pw"
sleep 6
hook > /dev/null
stored=$(read_credential "$issuer")
access=$(pair_get access "$stored")
refresh=$(pair_get refresh "$stored")
[ -n "$access" ] && [ -n "$refresh" ] || fail "the second call did not store a token"
[ "$(claim .azp "$access")" = "\"$client\"" ] || fail "azp is not $client"
[ "$(claim .iss "$access")" = "\"$issuer\"" ] || fail "iss is not the issuer"
[ "$(claim '[.aud] | flatten | index($a) != null' "$access" "$audience")" = true ] || fail "aud has no $audience"
[ "$(claim '(.exp - .iat) <= 360' "$access")" = true ] || fail "exp - iat is more than 360"
curl -sf "http://127.0.0.1:$port/_stub/log" | jq -e --arg t "$access" 'any(.[]; .kind == "hook" and .token == $t)' > /dev/null || fail "the stub did not get the token as Bearer"
echo "dev-device-flow: login, Bearer and claims ok"

save_credential "$issuer" "access=expired;refresh=$refresh;exp=1"
hook > /dev/null
after=$(read_credential "$issuer")
[ -n "$(pair_get refresh "$after")" ] && [ "$(pair_get refresh "$after")" != "$refresh" ] || fail "the refresh did not rotate the refresh token"
[ "$(pair_get access "$after")" != expired ] || fail "the access token was not replaced"
refresh=$(pair_get refresh "$after")
echo "dev-device-flow: refresh rotated"
logout
clear_credential "$issuer"
[ -z "$(read_credential "$issuer")" ] || fail "the credential is still stored"
echo "dev-device-flow: ok"
