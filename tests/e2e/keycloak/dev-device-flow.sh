#!/usr/bin/env bash
# Opt-in check of the device flow against the ai-dev realm of Norma (not a local Keycloak): the plugin client asks for a
# device code, device-login.sh approves it for a dev user, the token answer has the scope of the plugin, and the refresh
# token is revoked at the end (the logout). It reads nothing but dev and writes no data besides that session.
# Usage: NORMA_DEV_USER=name NORMA_DEV_PASSWORD_FILE=/path/to/file dev-device-flow.sh
# The password is the first line of the file (mode 600). It never goes on a command line or to the output.
set -eu

issuer=${NORMA_DEV_ISSUER:-https://identity.qualityclouds.com/realms/ai-dev}
client=norma-copilot-plugin
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
[ -n "${NORMA_DEV_USER:-}" ] && [ -r "${NORMA_DEV_PASSWORD_FILE:-}" ] || { echo "dev-device-flow: set NORMA_DEV_USER and NORMA_DEV_PASSWORD_FILE" >&2; exit 2; }

device=$(curl -sf --max-time 20 -X POST "$issuer/protocol/openid-connect/auth/device" -d "client_id=$client" --data-urlencode 'scope=openid offline_access livecheck-plugin')
url=$(jq -r .verification_uri_complete <<< "$device")
bash "$here/device-login.sh" "$url" "$NORMA_DEV_USER" "$NORMA_DEV_PASSWORD_FILE"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
jq -r .device_code <<< "$device" > "$work/dc"
sleep $(($(jq -r '.interval // 5' <<< "$device") + 1))
tokens=$(cd "$work" && curl -s --max-time 20 -X POST "$issuer/protocol/openid-connect/token" -d "client_id=$client" -d 'grant_type=urn:ietf:params:oauth:grant-type:device_code' --data-urlencode 'device_code@dc')
[ -n "$(jq -r '.access_token // empty' <<< "$tokens")" ] || { echo "dev-device-flow: no access token: $(jq -r '.error // "unknown"' <<< "$tokens")" >&2; exit 1; }
[[ $(jq -r .scope <<< "$tokens") == *livecheck-plugin* ]] || { echo "dev-device-flow: the scope livecheck-plugin is missing" >&2; exit 1; }
jq -r '.refresh_token // empty' <<< "$tokens" > "$work/rt"
[ -s "$work/rt" ] || { echo "dev-device-flow: no refresh token" >&2; exit 1; }
status=$(cd "$work" && curl -s --max-time 20 -o /dev/null -w '%{http_code}' -X POST "$issuer/protocol/openid-connect/revoke" -d "client_id=$client" -d token_type_hint=refresh_token --data-urlencode 'token@rt')
[ "$status" = 200 ] || { echo "dev-device-flow: the logout (revoke) gave $status" >&2; exit 1; }
echo "dev-device-flow: ok"
