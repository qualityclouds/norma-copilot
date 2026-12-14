#!/usr/bin/env bash
# Login with the device authorization grant (D7). One token poll per hook call; the browser opens one time per code.
# Secrets reach curl through files (--data-urlencode name@file, relative to the temp folder), never on the command line.

NORMA_SCOPE='openid offline_access livecheck-plugin'

now_seconds() { date +%s; }

# is_number TEXT: true for digits only. Every value is checked with it before it reaches arithmetic.
is_number() { [[ $1 =~ ^[0-9]+$ ]]; }

# json_token FIELD JSON: the string value of FIELD when it is a plain token (no ';', no space, no shell text), else nothing.
json_token() {
  local value
  value=$(json_get_string "$1" "$2")
  if [[ $value =~ ^[A-Za-z0-9._~+/=-]+$ ]]; then printf '%s' "$value"; fi
}

# safe_uri URL: the URL when it has the origin of the issuer and only URL characters, else nothing.
safe_uri() {
  local origin
  origin=$(printf '%s' "$NORMA_ISSUER" | sed 's|^\([a-z]*://[^/]*\).*|\1|')
  case $1 in "$origin"/*) ;; *) return 0 ;; esac
  if [[ $1 =~ ^[A-Za-z0-9:/._~?=\&%+-]+$ ]]; then printf '%s' "$1"; fi
}

# token_post URL FIELD...: posts the form fields; the body goes to $NORMA_TMP/token.body and the status code is printed.
token_post() {
  local url=$1 limit
  shift
  limit=$(seconds_left); [ "$limit" -gt 10 ] && limit=10
  [ "$limit" -gt 0 ] || { printf '000'; return; }
  : > "$NORMA_TMP/token.body"
  (cd "$NORMA_TMP" && curl -sS --connect-timeout 5 --max-time "$limit" -o token.body -w '%{http_code}' "$@" "$url" 2> /dev/null) || printf '000'
}

login_message() {
  printf 'Norma: log in to check the code of GitHub Copilot. Your browser opens the Norma login. If it does not open, go to %s and type the code %s.' "$(pair_get uri "$1")" "$(pair_get code "$1")"
}

# open_browser URL: only a URL with the origin of the issuer is opened.
open_browser() {
  local url=$1 origin
  origin=$(printf '%s' "$NORMA_ISSUER" | sed 's|^\([a-z]*://[^/]*\).*|\1|')
  case $url in "$origin"/*) ;; *) return 1 ;; esac
  case $url in https://* | http://127.0.0.1* | http://localhost*) ;; *) return 1 ;; esac
  if [ -n "${NORMA_BROWSER_LOG:-}" ]; then printf '%s\n' "$url" >> "$NORMA_BROWSER_LOG"; return 0; fi
  if [ "$(uname -s)" = Darwin ]; then open "$url" > /dev/null 2>&1 || true
  elif command -v xdg-open > /dev/null 2>&1; then xdg-open "$url" > /dev/null 2>&1 || true; fi
}

request_device_code() {
  local code body now uri complete interval expires dc user
  code=$(token_post "$NORMA_ISSUER/protocol/openid-connect/auth/device" --data-urlencode "client_id=$NORMA_CLIENT_ID" --data-urlencode "scope=$NORMA_SCOPE")
  body=$(cat "$NORMA_TMP/token.body")
  [ "$code" = 200 ] || return 1
  now=$(now_seconds)
  dc=$(json_token device_code "$body"); user=$(json_token user_code "$body")
  [ -n "$dc" ] && [ -n "$user" ] || return 1
  uri=$(safe_uri "$(json_get_string verification_uri "$body")"); [ -n "$uri" ] || uri=$NORMA_ISSUER/device
  complete=$(safe_uri "$(json_get_string verification_uri_complete "$body")"); [ -n "$complete" ] || complete=$uri
  interval=$(printf '%s' "$body" | sed -n 's/.*"interval"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p'); interval=${interval:-5}
  expires=$(printf '%s' "$body" | sed -n 's/.*"expires_in"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p'); expires=${expires:-600}
  NORMA_DEVICE_STATE="dc=$dc;code=$user;uri=$uri;interval=$interval;exp=$((now + expires));last=$now"
  save_device_state "$NORMA_ISSUER" "$NORMA_DEVICE_STATE"
  open_browser "$complete" || true
}

# poll_device_token STATE: sets NORMA_STEP to granted, pending or restart.
poll_device_token() {
  local state=$1 now code body err last interval
  now=$(now_seconds)
  NORMA_STEP=pending
  last=$(pair_get last "$state"); interval=$(pair_get interval "$state")
  if ! is_number "$last" || ! is_number "$interval"; then NORMA_STEP=restart; return 0; fi
  [ $((now - last)) -ge "$interval" ] || return 0
  state=${state/last=*/last=$now}
  save_device_state "$NORMA_ISSUER" "$state"
  printf '%s' "$(pair_get dc "$state")" > "$NORMA_TMP/dc"
  code=$(token_post "$NORMA_ISSUER/protocol/openid-connect/token" --data-urlencode 'grant_type=urn:ietf:params:oauth:grant-type:device_code' \
    --data-urlencode "device_code@dc" --data-urlencode "client_id=$NORMA_CLIENT_ID")
  body=$(cat "$NORMA_TMP/token.body")
  if [ "$code" = 200 ] && [ -n "$(json_token access_token "$body")" ]; then NORMA_STEP=granted; NORMA_TOKEN_BODY=$body; return 0; fi
  err=$(json_get_string error "$body")
  case $err in
    slow_down) save_device_state "$NORMA_ISSUER" "${state/interval=$interval/interval=$((interval + 5))}" ;;
    expired_token | access_denied) NORMA_STEP=restart ;;
  esac
}

# save_token_body BODY OLD_REFRESH: keeps the old refresh token when the answer has none.
save_token_body() {
  local access refresh expires
  access=$(json_token access_token "$1")
  refresh=$(json_token refresh_token "$1"); [ -n "$refresh" ] || refresh=$2
  expires=$(printf '%s' "$1" | sed -n 's/.*"expires_in"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p'); expires=${expires:-300}
  save_credential "$NORMA_ISSUER" "access=$access;refresh=$refresh;exp=$(($(now_seconds) + expires))"
  NORMA_ACCESS=$access
}

token_is_fresh() {
  local exp
  exp=$(pair_get exp "$1")
  is_number "$exp" || return 1
  [ -n "$(pair_get access "$1")" ] && [ $((exp - 30)) -gt "$(now_seconds)" ]
}

# refresh_credential: sets NORMA_ACCESS, or NORMA_REFRESH_RESULT to nocredential or unavailable.
refresh_credential() {
  local cred code body err
  NORMA_REFRESH_RESULT=''
  cred=$(read_credential "$NORMA_ISSUER")
  if token_is_fresh "$cred"; then NORMA_ACCESS=$(pair_get access "$cred"); return 0; fi
  [ -n "$cred" ] || { NORMA_REFRESH_RESULT=nocredential; return 0; }
  printf '%s' "$(pair_get refresh "$cred")" > "$NORMA_TMP/rt"
  code=$(token_post "$NORMA_ISSUER/protocol/openid-connect/token" --data-urlencode 'grant_type=refresh_token' \
    --data-urlencode "refresh_token@rt" --data-urlencode "client_id=$NORMA_CLIENT_ID")
  body=$(cat "$NORMA_TMP/token.body")
  if [ "$code" = 200 ] && [ -n "$(json_token access_token "$body")" ]; then save_token_body "$body" "$(pair_get refresh "$cred")"; return 0; fi
  err=$(json_get_string error "$body")
  if [ "$err" = invalid_grant ]; then clear_credential "$NORMA_ISSUER"; NORMA_REFRESH_RESULT=nocredential; else NORMA_REFRESH_RESULT=unavailable; fi
}

# refresh_with_lock: refresh_credential, with one hook at a time (refresh tokens rotate: a second use of the old token ends the session).
# When the lock is not got in time, it never refreshes: it uses the credential that the other hook saved, or answers unavailable.
refresh_with_lock() {
  local status cred
  with_refresh_lock refresh_credential && return 0
  status=$?
  [ "$status" -eq 75 ] || return 0
  NORMA_REFRESH_RESULT=''
  cred=$(read_credential "$NORMA_ISSUER")
  if token_is_fresh "$cred"; then NORMA_ACCESS=$(pair_get access "$cred"); else NORMA_REFRESH_RESULT=unavailable; fi
}

# device_step: sets NORMA_ACCESS or NORMA_NOT_CHECKED (a message) or NORMA_UNAVAILABLE.
device_step() {
  local state
  state=$(read_device_state "$NORMA_ISSUER")
  if [ -n "$state" ] && [ "$(pair_get exp "$state")" -gt "$(now_seconds)" ] 2> /dev/null; then
    poll_device_token "$state"
    if [ "$NORMA_STEP" = granted ]; then save_token_body "$NORMA_TOKEN_BODY" ''; clear_device_state "$NORMA_ISSUER"; return 0; fi
    if [ "$NORMA_STEP" = pending ]; then NORMA_NOT_CHECKED=$(login_message "$state"); return 0; fi
  fi
  if request_device_code; then NORMA_NOT_CHECKED=$(login_message "$NORMA_DEVICE_STATE"); else NORMA_UNAVAILABLE=1; fi
}

# get_access_token: sets NORMA_ACCESS, or NORMA_NOT_CHECKED with a message, or NORMA_UNAVAILABLE.
get_access_token() {
  local cred
  NORMA_ACCESS=''; NORMA_NOT_CHECKED=''; NORMA_UNAVAILABLE=''
  cred=$(read_credential "$NORMA_ISSUER")
  if token_is_fresh "$cred"; then NORMA_ACCESS=$(pair_get access "$cred"); return 0; fi
  if [ -n "$cred" ]; then
    refresh_with_lock
    if [ -n "$NORMA_ACCESS" ]; then return 0; fi
    if [ "$NORMA_REFRESH_RESULT" = unavailable ]; then NORMA_UNAVAILABLE=1; return 0; fi
  fi
  device_step
}
