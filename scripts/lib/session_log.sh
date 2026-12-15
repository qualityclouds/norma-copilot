#!/usr/bin/env bash
# The AI model, read from the session log of GitHub Copilot (F-76a), and the names of the client and the OS.

# Both clients run the same hook runtime with the same input, so no signal tells them apart (spec D14 Values): never a guess.
client_name() { printf 'unknown'; }

os_name() {
  case $(uname -s) in Darwin) printf 'macos' ;; *) printf 'linux' ;; esac
}

# model_in_text FILE TOOL_CALL_ID: the model of the tool.execution_start line of that call, else the last model.
model_in_text() {
  local re='(^|[^\\])"model"[[:space:]]*:[[:space:]]*"([^"\\]+)"' line found=''
  if [ -n "$2" ]; then
    line=$(grep '"tool.execution_start"' "$1" | grep -F "$2" | tail -n 1)
    if [[ $line =~ $re ]]; then printf '%s' "${BASH_REMATCH[2]}"; return 0; fi
  fi
  line=$(grep -o '"model"[[:space:]]*:[[:space:]]*"[^"\\]*"' "$1" | tail -n 1)
  if [[ $line =~ $re ]] || [[ " $line" =~ $re ]]; then found=${BASH_REMATCH[2]}; fi
  printf '%s' "$found"
}

# find_model PATH TOOL_CALL_ID: reads the last 1 MB first, then the whole file; prints unknown when there is no model.
find_model() {
  local path=$1 model tail_file
  [ -n "$path" ] && [ -f "$path" ] || { printf 'unknown'; return; }
  tail_file=$NORMA_TMP/log.tail
  tail -c 1048576 "$path" > "$tail_file" 2> /dev/null
  model=$(model_in_text "$tail_file" "$2")
  [ -n "$model" ] || model=$(model_in_text "$path" "$2")
  printf '%s' "${model:-unknown}"
}

transcript_path() {
  if [ -n "$NORMA_TRANSCRIPT" ]; then printf '%s' "$NORMA_TRANSCRIPT"; return; fi
  [ -n "$NORMA_SESSION_ID" ] || return 0
  printf '%s/session-state/%s/events.jsonl' "${COPILOT_HOME:-$HOME/.copilot}" "$NORMA_SESSION_ID"
}
