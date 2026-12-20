#!/usr/bin/env bats
# Integration tests of the last live check that the hook saves and that status prints (QSA-2922).

# shellcheck source=helpers/repo.sh
load helpers/repo.sh

setup() {
  start_stub
  REPO=$(make_repo)
  printf 'print(2)\n' > "$REPO/app.py"
  git -C "$REPO" add app.py
}

teardown() { stop_stub; }

# run_status: status as the skill runs it: there is no COPILOT_PLUGIN_DATA.
run_status() { run env -u COPILOT_PLUGIN_DATA bash -c 'cd "$1" && bash "$2/scripts/norma-hook.sh" status' _ "${1:-$REPO}" "$REPO_ROOT_DIR"; }

commit_input() { pre_tool_input "$REPO" 'git commit -m x'; }

# the file of the last check: there is one in the secret folder.
check_files() { find "$XDG_CONFIG_HOME/norma/copilot" -name 'last-check-*' ! -name '*.tmp*' 2> /dev/null; }

@test "status says none yet before any live check" {
  device_login "$REPO"
  rm -f "$XDG_CONFIG_HOME"/norma/copilot/last-check-*
  run_status
  [[ $output == *'Last live check on this machine: none yet'* ]]
}

@test "a commit check is saved and status prints it, although status has no COPILOT_PLUGIN_DATA" {
  device_login "$REPO"
  run_status
  [[ $output == *'Last live check on this machine: 20'*'Z, before commit, the commit was allowed.'* ]]
  [ -n "$(check_files)" ]
  [ -z "$(find "$COPILOT_PLUGIN_DATA" -name 'last-check-*' 2> /dev/null)" ]
}

@test "a refused commit is saved with the first line of the reason" {
  printf 'KEY = "NORMA_TEST_SECRET"\n' > "$REPO/app.py"
  git -C "$REPO" add app.py
  device_login "$REPO"
  run_hook preToolUse "$(commit_input)"
  run_status
  [[ $output == *'before commit, the commit was refused. Norma: checking 1 file... Norma found a hardcoded secret in app.py.'* ]]
}

@test "the file has mode 600 and holds no token and no file content" {
  printf 'KEY = "NORMA_TEST_SECRET"\n' > "$REPO/app.py"
  git -C "$REPO" add app.py
  device_login "$REPO"
  file=$(check_files)
  [ "$(wc -l <<< "$file")" -eq 1 ]
  [ "$(stat -c %a "$file" 2> /dev/null || stat -f %Lp "$file")" = 600 ] || [ "$(uname -s | cut -c1-5)" = MINGW ]
  [ -z "$(grep -E 'access-|refresh-|NORMA_TEST_SECRET' "$file")" ]
  [ "$(wc -l < "$file")" -eq 4 ]
}

@test "a commit with git -C on another repository is saved under the checked remote only" {
  other=$(BATS_TEST_TMPDIR="$BATS_TEST_TMPDIR/other" make_repo https://github.com/acme/other.git)
  printf 'print(3)\n' > "$other/app.py"
  git -C "$other" add app.py
  device_login "$REPO"
  run_hook preToolUse "$(pre_tool_input "$REPO" "git -C $other commit -m x")"
  run_status "$other"
  [[ $output == *'Last live check on this machine: 20'*'Z, before commit'* ]]
  git -C "$REPO" remote set-url origin https://github.com/acme/third.git
  run_status
  [[ $output == *'Last live check on this machine: none yet'* ]]
}

@test "a check with no remote saves nothing" {
  git -C "$REPO" remote remove origin
  run_hook preToolUse "$(commit_input)"
  [ -z "$(check_files)" ]
}

@test "events that make no check save nothing" {
  device_login "$REPO"
  rm -f "$XDG_CONFIG_HOME"/norma/copilot/last-check-*
  run_hook preToolUse "$(pre_tool_input "$REPO" 'ls -la')"
  run_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x' other_tool)"
  run_hook sessionStart "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\",\"source\":\"new\"}"
  run_hook userPromptSubmitted "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\",\"prompt\":\"hello\"}"
  [ -z "$(check_files)" ]
}

@test "when Norma is not available the check is saved as allowed with the text of the hook" {
  device_login "$REPO"
  stub_control config '{"mode":"500"}'
  run_hook preToolUse "$(commit_input)"
  [ "$status" -eq 0 ]
  run_status
  [[ $output == *'Last live check on this machine: 20'*'the commit was allowed. '* ]]
}

@test "a write error gives no output change and exit code 0" {
  device_login "$REPO"
  run_hook preToolUse "$(commit_input)"
  expected=$output
  rm -rf "$XDG_CONFIG_HOME/norma/copilot/last-check-"*
  chmod 500 "$XDG_CONFIG_HOME/norma/copilot" 2> /dev/null || true
  run_hook preToolUse "$(commit_input)"
  chmod 700 "$XDG_CONFIG_HOME/norma/copilot" 2> /dev/null || true
  [ "$status" -eq 0 ]
  [ "$output" = "$expected" ]
}
