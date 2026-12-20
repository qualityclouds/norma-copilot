#!/usr/bin/env bats
# Unit tests of last_check.sh with tests/cases/last-check.json. LastCheck.Tests.ps1 runs the same cases on PowerShell.

setup() {
  jq() { command jq -b "$@"; } # on Windows jq writes CRLF unless it runs in binary mode
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config"
  NORMA_TMP=$BATS_TEST_TMPDIR NORMA_API_BASE=https://api.example.test NORMA_EVENT=preToolUse NORMA_REMOTE=''
  for module in output json status_view turn_state credential_store last_check; do
    # shellcheck source=/dev/null
    . "$ROOT/scripts/lib/$module.sh"
  done
}

@test "last_check_summary gives the decision and the text of every shared case" {
  local row summary
  while IFS= read -r row; do
    summary=$(last_check_summary "$(jq -r '.lines[]' <<< "$row")")
    [ "${summary%%$'\n'*}" = "$(jq -r .decision <<< "$row")" ] || { echo "decision of: $(jq -r .name <<< "$row")"; return 1; }
    [ "${summary#*$'\n'}" = "$(jq -r .message <<< "$row")" ] || { echo "message of: $(jq -r .name <<< "$row")"; return 1; }
  done < <(jq -c '.save[]' "$ROOT/tests/cases/last-check.json")
}

@test "last_check_summary cuts the text at 400 characters" {
  local reason summary
  reason=$(printf 'x%.0s' $(seq 1 500))
  summary=$(last_check_summary "{\"decision\":\"block\",\"reason\":\"$reason\"}")
  [ "${summary%%$'\n'*}" = blocked ]
  [ "$(printf '%s' "${summary#*$'\n'}" | wc -c | tr -d ' ')" -eq 400 ]
}

@test "last_check_line prints the line of every shared case" {
  local row file
  while IFS= read -r row; do
    rm -rf "$XDG_CONFIG_HOME"
    if [ "$(jq -c .file <<< "$row")" != null ]; then
      file=$(last_check_path "$NORMA_API_BASE" "$(jq -r .remote <<< "$row")")
      mkdir -p "$(dirname "$file")"
      jq -r '.file | "time=\(.time)\nevent=\(.event)\ndecision=\(.decision)\nmessage=\(.message)"' <<< "$row" > "$file"
    elif [ "$(jq -c .raw <<< "$row")" != null ]; then
      file=$(last_check_path "$NORMA_API_BASE" "$(jq -r .remote <<< "$row")")
      mkdir -p "$(dirname "$file")"
      jq -j .raw <<< "$row" > "$file"
    fi
    [ "$(last_check_line "$(jq -r .remote <<< "$row")")" = "$(jq -r .line <<< "$row")" ] || { echo "case: $(jq -r .name <<< "$row")"; return 1; }
  done < <(jq -c '.show[]' "$ROOT/tests/cases/last-check.json")
}

@test "save_last_check writes the file of the marked repository with mode 600, and no file without a marker" {
  save_last_check '{}'
  [ ! -e "$XDG_CONFIG_HOME" ]
  NORMA_REMOTE=https://github.com/acme/demo.git
  mark_last_check
  save_last_check $'{"type":"progress","message":"Norma: checking 1 file..."}\n{"permissionDecision":"deny","permissionDecisionReason":"no"}'
  file=$(last_check_path "$NORMA_API_BASE" "$NORMA_REMOTE")
  [ "$(last_check_value "$file" decision)" = refused ]
  [ "$(last_check_value "$file" event)" = preToolUse ]
  [[ $(last_check_value "$file" time) == 20??-??-??T??:??:??Z ]]
  [ "$(ls -l "$file" | cut -c1-10)" = -rw------- ] || [ "$(uname -s | cut -c1-5)" = MINGW ]
  [ -z "$(find "$XDG_CONFIG_HOME/norma/copilot" -name '*tmp*')" ]
}

@test "the file of another repository or another API is not read" {
  NORMA_REMOTE=https://github.com/acme/demo.git
  mark_last_check
  save_last_check '{}'
  [[ $(last_check_line https://github.com/acme/demo.git) == *'before commit, the commit was allowed'* ]]
  [ "$(last_check_line https://github.com/acme/other.git)" = 'Last live check on this machine: none yet' ]
  NORMA_API_BASE=https://other-api.example.test
  [ "$(last_check_line https://github.com/acme/demo.git)" = 'Last live check on this machine: none yet' ]
}

@test "a write error is ignored: no output and status 0" {
  mkdir -p "$XDG_CONFIG_HOME/norma"
  : > "$XDG_CONFIG_HOME/norma/copilot"
  NORMA_REMOTE=https://github.com/acme/demo.git
  mark_last_check
  run save_last_check '{}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
