#!/usr/bin/env bats
# Unit tests of turn_state.sh with tests/cases/changed-files.json.
bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  NORMA_ROOT=$ROOT
  export COPILOT_PLUGIN_DATA="$BATS_TEST_TMPDIR/data"
  # shellcheck source=../../scripts/lib/turn_state.sh
  . "$ROOT/scripts/lib/turn_state.sh"
}

# worktree_hashes is replaced by the hashes of the case, in the order of the paths.
worktree_hashes() {
  local root=$1 p
  shift
  for p in "$@"; do printf '%s\t%s\n' "$(jq -r --arg p "$p" '.[$p]' <<< "$CASE_HASHES")" "$p"; done
}

@test "changed_files follows the shared cases" {
  local row folder
  folder="$BATS_TEST_TMPDIR/folder"
  mkdir -p "$folder"
  while IFS= read -r row; do
    rm -f "$folder/turn.txt"
    CASE_HASHES=$(jq -c .hashes <<< "$row")
    if [ "$(jq -c .snapshot <<< "$row")" != null ]; then
      { printf 'turn-1\n'; jq -r '.snapshot | to_entries[] | "\(.value)\t\(.key)"' <<< "$row"; } > "$folder/turn.txt"
    fi
    FILE_PATH=(); FILE_OLD=(); FILE_MODE=()
    while IFS=$'\t' read -r p o; do FILE_PATH+=("$p"); FILE_OLD+=("$o"); FILE_MODE+=(''); done < <(jq -r '.dirty[] | "\(.path)\t\(.oldPath // "")"' <<< "$row")
    changed_files "$folder"
    got=$(IFS=,; printf '%s' "${FILE_PATH[*]-}")
    want=$(jq -r '.changed | join(",")' <<< "$row")
    [ "$got" = "$want" ]
  done < <(jq -c '.[]' "$ROOT/tests/cases/changed-files.json")
}

@test "a turn is saved and its id read back" {
  local folder
  folder=$(session_folder 'my session/1')
  [[ $folder == */sessions/my_session_1 ]]
  printf 'h1\ta.py\n' | save_turn "$folder" turn-9
  [ "$(turn_id "$folder")" = turn-9 ]
}

@test "a prompt that equals the last block reason, ignoring spaces, keeps the turn" {
  local folder
  folder=$(session_folder s-block)
  save_block_reason "$folder" 'Norma found  a secret.'
  is_block_continuation "$folder" 'Norma found a secret.'
  run ! is_block_continuation "$folder" 'another prompt'
}

@test "the state is in the folder of the credential when COPILOT_PLUGIN_DATA is not set" {
  unset COPILOT_PLUGIN_DATA
  XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/xdg"
  [ "$(state_folder)" = "$BATS_TEST_TMPDIR/xdg/norma/copilot" ]
}
