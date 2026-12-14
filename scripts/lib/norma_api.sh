#!/usr/bin/env bash
# HTTP to Norma with curl: one request for each batch, all in the background.
# The token is in a private curl config file (-K), never on the command line.

read_config() {
  local api issuer
  api=$(json_get_string api_base "$(cat "$NORMA_ROOT/config/norma.json")")
  issuer=$(json_get_string issuer "$(cat "$NORMA_ROOT/config/norma.json")")
  NORMA_API_BASE=${NORMA_API_BASE:-$api}; NORMA_API_BASE=${NORMA_API_BASE%/}
  NORMA_ISSUER=${NORMA_ISSUER:-$issuer}; NORMA_ISSUER=${NORMA_ISSUER%/}
  NORMA_CLIENT_ID=$(json_get_string client_id "$(cat "$NORMA_ROOT/config/norma.json")")
  NORMA_VERSION=$(json_get_string version "$(cat "$NORMA_ROOT/plugin.json")")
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

# send_all: sends every batch in parallel and waits. Sets NORMA_RESULT to ok, unauthorized or unavailable.
send_all() {
  local n body last header pids=()
  NORMA_RESULT=ok; NORMA_ANSWER_FILES=(); NORMA_HEADER_WHEN=''
  for n in "${!NORMA_BATCHES[@]}"; do
    send_batch "$n" "${NORMA_BATCHES[$n]}" &
    pids+=($!)
  done
  wait "${pids[@]}"
  for n in "${!NORMA_BATCHES[@]}"; do
    case $(cat "$NORMA_TMP/b$n.code" 2> /dev/null) in 200) ;; 401) NORMA_RESULT=unauthorized; return 0 ;; *) NORMA_RESULT=unavailable; return 0 ;; esac
    last=$(grep -v '^[[:space:]]*$' "$NORMA_TMP/b$n.body" | tail -n 1 | tr -d '\r')
    case $last in '{'*'}') ;; *) NORMA_RESULT=unavailable; return 0 ;; esac
    NORMA_ANSWER_FILES+=("$NORMA_TMP/b$n.body")
    header=$(grep -i '^x-norma-when-unchecked:' "$NORMA_TMP/b$n.hdr" | tail -n 1 | sed 's/^[^:]*:[[:space:]]*//' | tr -d '\r ')
    [ -z "$header" ] || NORMA_HEADER_WHEN=$header
  done
  : "$body"
}
