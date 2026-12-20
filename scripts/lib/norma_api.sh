#!/usr/bin/env bash
# HTTP to Norma with curl: one request for each batch, one after the other.
# The token is in a private curl config file (-K), never on the command line.

# read_config [ROOT [ignore_env]]: the policy copy (and a call with ignore_env) reads only the config file of its folder.
read_config() {
  local root=${1:-$NORMA_ROOT} api issuer
  api=$(json_get_string api_base "$(cat "$root/config/norma.json")")
  issuer=$(json_get_string issuer "$(cat "$root/config/norma.json")")
  if [ "${NORMA_COPY:-}" = policy ] || [ -n "${2:-}" ]; then NORMA_API_BASE=$api; NORMA_ISSUER=$issuer; fi
  NORMA_API_BASE=${NORMA_API_BASE:-$api}; NORMA_API_BASE=${NORMA_API_BASE%/}
  NORMA_ISSUER=${NORMA_ISSUER:-$issuer}; NORMA_ISSUER=${NORMA_ISSUER%/}
  NORMA_CLIENT_ID=$(json_get_string client_id "$(cat "$root/config/norma.json")")
  NORMA_VERSION=$(json_get_string version "$(cat "$root/plugin.json")")
}

# common_fields: one --form-string argument for each text field, one per line.
common_fields() {
  local name value
  while IFS='=' read -r name value; do
    [ -n "$name" ] && printf '%s\n' "--form-string" "$name=$value"
  done <<EOF2
hook_format=camelCase
hook_call_id=$NORMA_CALL_ID
client_session_id=$NORMA_SESSION_ID
turn_id=${NORMA_TURN_ID:-}
stop_hook_active=$NORMA_STOP_ACTIVE
tool_call_id=$NORMA_TOOL_CALL_ID
client=$(client_name)
plugin_version=$NORMA_VERSION
os=$(os_name)
installation_id=$(installation_id)
model=$NORMA_MODEL
remote_url=$NORMA_REMOTE
EOF2
}

# send_batch INDEX "i j k": runs one curl; the results go to $NORMA_TMP/b<INDEX>.*
send_batch() {
  local n=$1 i args=() limit
  limit=$(seconds_left); [ "$limit" -gt 45 ] && limit=45
  while IFS= read -r line; do args+=("$line"); done < <(common_fields)
  local k=0
  for i in $2; do
    args+=(--form-string "index=$k" --form-string "path=${SEND_PATH[$i]}" -F "new=@${SEND_NEW[$i]##*/};filename=f$k")
    [ -z "${SEND_BASE[$i]}" ] || args+=(-F "base=@${SEND_BASE[$i]##*/};filename=f$k")
    k=$((k + 1))
  done
  printf 'header = "Authorization: Bearer %s"\n' "$NORMA_ACCESS" > "$NORMA_TMP/auth.$n"
  (cd "$NORMA_TMP" && curl -sS -K "auth.$n" --connect-timeout 10 --max-time "$limit" -D "b$n.hdr" -o "b$n.body" \
    -w '%{http_code}' "${args[@]}" "$NORMA_API_BASE/api/v1/plugin/copilot/hooks/$NORMA_ENDPOINT" > "b$n.code" 2> /dev/null) || printf '000' > "$NORMA_TMP/b$n.code"
}

# send_all: sends the batches one after the other and stops at the first one that blocks, so one hook call counts as one
# correction (D6). Sets NORMA_RESULT to ok, unauthorized or unavailable.
send_all() {
  local n last
  NORMA_RESULT=ok; NORMA_ANSWER_FILES=(); NORMA_HEADER_WHEN=''
  for n in "${!NORMA_BATCHES[@]}"; do
    if [ "$(seconds_left)" -le 0 ]; then NORMA_RESULT=unavailable; return 0; fi
    send_batch "$n" "${NORMA_BATCHES[$n]}"
    read_batch_answer "$n"
    [ "$NORMA_RESULT" = ok ] || return 0
    last=$(answer_final_line "$NORMA_TMP/b$n.body")
    [ "$(answer_kind "$last")" = allow ] || return 0
  done
}

answer_final_line() { grep -v '^[[:space:]]*$' "$1" | tail -n 1 | tr -d '\r'; }

# read_batch_answer INDEX: adds the answer to NORMA_ANSWER_FILES, or sets NORMA_RESULT.
read_batch_answer() {
  local n=$1 header
  case $(cat "$NORMA_TMP/b$n.code" 2> /dev/null) in 200) ;; 401) NORMA_RESULT=unauthorized; return 0 ;; *) NORMA_RESULT=unavailable; return 0 ;; esac
  case $(answer_final_line "$NORMA_TMP/b$n.body") in '{'*'}') ;; *) NORMA_RESULT=unavailable; return 0 ;; esac
  NORMA_ANSWER_FILES+=("$NORMA_TMP/b$n.body")
  header=$(grep -i '^x-norma-when-unchecked:' "$NORMA_TMP/b$n.hdr" | tail -n 1 | sed 's/^[^:]*:[[:space:]]*//' | tr -d '\r ')
  [ -z "$header" ] || NORMA_HEADER_WHEN=$header
}

# status_token: sets NORMA_ACCESS from the stored credential only (it never starts the login).
status_token() {
  local cred
  NORMA_ACCESS=''
  cred=$(read_credential "$NORMA_ISSUER")
  [ -n "$cred" ] || return 0
  if token_is_fresh "$cred"; then NORMA_ACCESS=$(pair_get access "$cred"); return 0; fi
  refresh_with_lock
}

# status_request [REMOTE_URL]: GET of the status of the plugin, with the remote of the repository when there is one.
# Prints the HTTP code; the body goes to $NORMA_TMP/status.body.
status_request() {
  local limit query=()
  [ -z "${1:-}" ] || query=(-G --data-urlencode "remote_url=$1")
  limit=$(seconds_left); [ "$limit" -gt 10 ] && limit=10
  [ "$limit" -gt 0 ] || { printf '000'; return 0; }
  printf 'header = "Authorization: Bearer %s"\n' "$NORMA_ACCESS" > "$NORMA_TMP/auth.status"
  (cd "$NORMA_TMP" && curl -sS -K auth.status --connect-timeout 5 --max-time "$limit" "${query[@]}" -o status.body -w '%{http_code}' \
    "$NORMA_API_BASE/api/v1/plugin/copilot/status" 2> /dev/null) || printf '000'
}

# status_server_line [REMOTE_URL]: the line about the Norma server for the status command.
status_server_line() {
  local code
  status_token
  if [ -z "$NORMA_ACCESS" ]; then printf 'Norma server: not asked (not logged in)'; return 0; fi
  code=$(status_request "${1:-}")
  case $code in
    200) printf 'Norma server: %s' "$(tr -d '\r\n' < "$NORMA_TMP/status.body" | head -c 300)" ;;
    401) printf 'Norma server: the login is not valid (the next check starts the login again)' ;;
    *) printf 'Norma server: not available' ;;
  esac
}
