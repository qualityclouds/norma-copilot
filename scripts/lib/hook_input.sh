#!/usr/bin/env bash
# The hook input that GitHub Copilot writes to stdin (camelCase; the snake_case names are read too).

# hook_field JSON KEY...: the first of the keys that holds a string.
hook_field() {
  local json=$1 key value
  shift
  for key in "$@"; do
    value=$(json_get_string "$key" "$json")
    if [ -n "$value" ]; then printf '%s' "$value"; return 0; fi
  done
}

# hook_tool_command JSON: toolArgs is an object or a JSON string (unescaped twice).
hook_tool_command() {
  local json=$1 command args
  command=$(json_get_string command "$json")
  if [ -z "$command" ]; then
    args=$(hook_field "$json" toolArgs tool_input)
    command=$(json_get_string command "$args")
  fi
  printf '%s' "$command"
}

is_refused_tool() {
  case $1 in
    *-live_check | *-register_applied_actions) return 0 ;;
  esac
  return 1
}
