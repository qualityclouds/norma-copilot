#!/usr/bin/env bash
# Entry point of the Norma hooks for macOS and Linux: norma-hook.sh <event> [policy].
# The second argument is "policy" in the commands of the managed policy hook file, and empty in the plugin.
# It runs on bash 3.2 and needs only bash, git, curl and POSIX tools. It prints exactly one final JSON
# object and always exits 0 (D14b). There is no "set -e" on purpose: no error may stop the answer.

NORMA_SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
NORMA_ROOT=$(dirname "$NORMA_SCRIPT_DIR")

# shellcheck source=lib/output.sh
. "$NORMA_SCRIPT_DIR/lib/output.sh"
# shellcheck source=lib/json.sh
. "$NORMA_SCRIPT_DIR/lib/json.sh"
# shellcheck source=lib/hook_input.sh
. "$NORMA_SCRIPT_DIR/lib/hook_input.sh"
# shellcheck source=lib/commit_command.sh
. "$NORMA_SCRIPT_DIR/lib/commit_command.sh"
# shellcheck source=lib/git.sh
. "$NORMA_SCRIPT_DIR/lib/git.sh"
# shellcheck source=lib/file_selection.sh
. "$NORMA_SCRIPT_DIR/lib/file_selection.sh"
# shellcheck source=lib/turn_state.sh
. "$NORMA_SCRIPT_DIR/lib/turn_state.sh"
# shellcheck source=lib/credential_store.sh
. "$NORMA_SCRIPT_DIR/lib/credential_store.sh"
# shellcheck source=lib/device_flow.sh
. "$NORMA_SCRIPT_DIR/lib/device_flow.sh"
# shellcheck source=lib/norma_api.sh
. "$NORMA_SCRIPT_DIR/lib/norma_api.sh"
# shellcheck source=lib/session_log.sh
. "$NORMA_SCRIPT_DIR/lib/session_log.sh"
# shellcheck source=lib/managed_policy.sh
. "$NORMA_SCRIPT_DIR/lib/managed_policy.sh"
# shellcheck source=lib/hook_events.sh
. "$NORMA_SCRIPT_DIR/lib/hook_events.sh"

# print_answer FILE: the progress lines, then exactly one final object (the fallback when there is none).
print_answer() {
  local line final='' fallback='{}'
  if [ -s "$NORMA_TMP/crash" ]; then fallback=$(cat "$NORMA_TMP/crash"); fi
  while IFS= read -r line || [ -n "$line" ]; do
    case $line in
      '{"type":"progress"'* | '{"type": "progress"'*) printf '%s\n' "$line" ;;
      '{'*) final=$line ;;
    esac
  done < "$1"
  printf '%s\n' "${final:-$fallback}"
}

norma_hook_main() {
  local event=${1:-} tmp
  NORMA_COPY=${2:-}
  # An inherited exclusion list would turn the managed checks off: the variable is only an in-process cache.
  unset NORMA_EXCLUDE_RULES
  tmp=$(umask 077; mktemp -d "${TMPDIR:-/tmp}/norma-hook.XXXXXX" 2> /dev/null) || tmp=''
  if [ -z "$tmp" ]; then printf '{}\n'; return 0; fi
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'" EXIT
  NORMA_TMP=$tmp
  if [ "$event" = status ]; then
    (run_event status 2> "$tmp/error.txt")
    return 0
  fi
  (run_event "$event") > "$tmp/out" 2> "$tmp/error.txt"
  print_answer "$tmp/out"
  [ ! -s "$tmp/error.txt" ] || save_last_error "$tmp/error.txt"
  return 0
}

save_last_error() {
  local folder
  folder=$(state_folder)
  (umask 077; mkdir -p "$folder"; head -c 2000 "$1" > "$folder/last-error.txt") 2> /dev/null
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  norma_hook_main "$@"
  exit 0
fi
