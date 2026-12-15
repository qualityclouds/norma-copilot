#!/usr/bin/env bash
# State of the turn: turn_id and the snapshot of the dirty files at the start of the turn.
# The state is in COPILOT_PLUGIN_DATA; when that is not set, it is in the folder of the credential (D8).

secret_folder() { printf '%s' "${XDG_CONFIG_HOME:-$HOME/.config}/norma/copilot"; }

state_folder() {
  if [ -n "${COPILOT_PLUGIN_DATA:-}" ]; then printf '%s' "$COPILOT_PLUGIN_DATA"; else secret_folder; fi
}

# session_folder SESSION_ID: creates the folder and prints its path.
session_folder() {
  local safe folder
  safe=$(printf '%s' "${1:-no-session}" | tr -c 'A-Za-z0-9_-' '_')
  folder=$(state_folder)/sessions/$safe
  (umask 077; mkdir -p "$folder")
  printf '%s' "$folder"
}

new_id() { od -An -tx1 -N16 /dev/urandom | tr -d ' \n'; }

# save_turn FOLDER TURN_ID: the snapshot lines "hash<TAB>path" come on stdin.
save_turn() {
  (umask 077; { printf '%s\n' "$2"; cat; } > "$1/turn.txt")
}

turn_id() { [ -f "$1/turn.txt" ] && head -n 1 "$1/turn.txt"; }

save_block_reason() { (umask 077; printf '%s' "$2" > "$1/last-block.txt"); }

normalize_space() { printf '%s' "$1" | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//'; }

# is_block_continuation FOLDER PROMPT: true when the prompt is the reason of the last block.
is_block_continuation() {
  [ -n "$2" ] && [ -f "$1/last-block.txt" ] || return 1
  [ "$(normalize_space "$(cat "$1/last-block.txt")")" = "$(normalize_space "$2")" ]
}

# changed_files FOLDER: keeps in FILE_PATH the files that are dirty now and not in the snapshot or with a new hash.
changed_files() {
  local folder=$1 i line kept_path=() kept_old=() kept_mode=() hashes=() p
  if [ "${#FILE_PATH[@]}" -gt 0 ]; then
    while IFS= read -r line; do hashes+=("$line"); done < <(worktree_hashes "$NORMA_REPO_ROOT" "${FILE_PATH[@]}")
  fi
  for i in "${!FILE_PATH[@]}"; do
    p=${FILE_PATH[$i]}
    if [ -f "$folder/turn.txt" ] && tail -n +2 "$folder/turn.txt" | grep -F -x -q -- "${hashes[$i]:-no-hash}"; then continue; fi
    kept_path+=("$p"); kept_old+=("${FILE_OLD[$i]}"); kept_mode+=("${FILE_MODE[$i]}")
  done
  FILE_PATH=("${kept_path[@]+"${kept_path[@]}"}"); FILE_OLD=("${kept_old[@]+"${kept_old[@]}"}"); FILE_MODE=("${kept_mode[@]+"${kept_mode[@]}"}")
}

clear_old_sessions() {
  local folder
  folder=$(state_folder)/sessions
  [ -d "$folder" ] || return 0
  find "$folder" -mindepth 1 -maxdepth 1 -type d -mtime +7 -exec rm -rf {} + 2> /dev/null || true
}
