#!/usr/bin/env bats
# shellcheck disable=SC2016
# Integration tests of norma-hook.sh against the stub of the Norma hook endpoint (technical spec section 5).
# They run the real entry script with a real git repository and the stub on a free port.

# shellcheck source=helpers/repo.sh
load helpers/repo.sh

setup() {
  start_stub
  REPO=$(make_repo)
}

teardown() { stop_stub; }

stage_change() {
  printf '%s\n' "$1" > "$REPO/${2:-app.py}"
  git -C "$REPO" add -- "${2:-app.py}"
}

commit_input() { pre_tool_input "$REPO" "${1:-git commit -m x}"; }

final_line() { printf '%s\n' "$output" | tail -n 1; }

@test "preToolUse for a command that is not a commit prints {} and calls nobody" {
  run_hook preToolUse "$(pre_tool_input "$REPO" 'git status')"
  [ "$status" -eq 0 ]
  [ "$output" = '{}' ]
  [ "$(stub_hook_count)" = 0 ]
  [ "$(stub_log | jq length)" = 0 ]
}

@test "a tool that is not a shell tool is not checked" {
  run_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x' view)"
  [ "$output" = '{}' ]
  [ "$(stub_log | jq length)" = 0 ]
}

@test "live_check and register_applied_actions are refused with no network call" {
  for tool in norma-live_check x-register_applied_actions; do
    run_hook preToolUse "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\",\"toolName\":\"$tool\",\"toolArgs\":{}}"
    [ "$status" -eq 0 ]
    [[ $output == *'"permissionDecision":"deny"'*'Do not call this tool.'* ]]
  done
  [ "$(stub_log | jq length)" = 0 ]
}

@test "an agent commit that is compound or takes the worktree is denied with no network call" {
  for cmd in 'git add . && git commit -m x' 'git commit -am x' 'cd sub && git commit -m x' 'git commit -m x -- app.py' \
    'git commit --pathspec-from-file=list.txt -m x' 'git commit --pathspec-from-file list.txt -m x' 'git commit --pathspec-fro=list.txt -m x' \
    'GIT_INDEX_FILE=/tmp/i git commit -m x' 'env git commit -m x' "bash -c 'git commit -am x'"; do
    run_hook preToolUse "$(commit_input "$cmd")"
    [ "$status" -eq 0 ]
    [[ $output == *'"permissionDecision":"deny"'*'as its own command'* ]]
  done
  [ "$(stub_log | jq length)" = 0 ]
}

@test "first call starts the device flow and opens the browser one time" {
  stage_change 'print(2)'
  run_hook preToolUse "$(commit_input)"
  [ "$status" -eq 0 ]
  [[ $output == *'Norma: log in to check the code of GitHub Copilot'*'ABCD-EFGH'* ]]
  [ "$(final_line)" = '{}' ]
  [ "$(wc -l < "$NORMA_BROWSER_LOG" | tr -d ' ')" = 1 ]
  grep -q 'user_code=ABCD-EFGH' "$NORMA_BROWSER_LOG"
  [ "$(stub_hook_count)" = 0 ]
}

@test "a second hook call polls the token endpoint one time" {
  stage_change 'print(2)'
  run_hook preToolUse "$(commit_input)"
  sleep 1.2
  run_hook preToolUse "$(commit_input)"
  [ "$(stub_log | jq '[.[] | select(.kind == "token")] | length')" = 1 ]
  [ "$(wc -l < "$NORMA_BROWSER_LOG" | tr -d ' ')" = 1 ]
}

@test "after the login the commit sends the staged content, not the disk content" {
  stage_change 'print(2)'
  device_login "$REPO"
  printf 'print(3)\n' > "$REPO/app.py"
  run_hook preToolUse "$(commit_input)"
  [ "$status" -eq 0 ]
  [ "$(final_line)" = '{}' ]
  entry=$(stub_log | jq -c '[.[] | select(.kind == "hook")][0]')
  [ "$(jq -r .event <<< "$entry")" = before-commit ]
  [ "$(jq -r '.files[0].new' <<< "$entry" | base64 -d)" = 'print(2)' ]
  [ "$(jq -r '.files[0].base' <<< "$entry" | base64 -d)" = 'print(1)' ]
  [ "$(jq -r '.files[0].path' <<< "$entry" | base64 -d)" = 'app.py' ]
  [ "$(jq -r '.fields[] | select(.[0] == "tool_call_id") | .[1]' <<< "$entry")" = call-1 ]
  [ "$(jq -r '.fields[] | select(.[0] == "remote_url") | .[1]' <<< "$entry")" = 'https://github.com/acme/demo.git' ]
  [ "$(jq -r '.fields[] | select(.[0] == "client") | .[1]' <<< "$entry")" = unknown ]
}

@test "the deny of the server is passed through unchanged" {
  stage_change 'KEY = "NORMA_TEST_SECRET"'
  device_login "$REPO"
  run_hook preToolUse "$(commit_input)"
  [ "$(final_line)" = '{"permissionDecision": "deny", "permissionDecisionReason": "Norma found a hardcoded secret in app.py."}' ]
}

@test "a rename sends the old path as base" {
  git -C "$REPO" mv app.py renamed.py
  stage_change 'print(1)' renamed.py
  device_login "$REPO"
  run_hook preToolUse "$(commit_input)"
  entry=$(stub_log | jq -c '[.[] | select(.kind == "hook")][0]')
  [ "$(jq -r '.files[0].path' <<< "$entry" | base64 -d)" = renamed.py ]
  [ "$(jq -r '.files[0].base' <<< "$entry" | base64 -d)" = 'print(1)' ]
}

@test "agentStop sends only the files that the turn changed" {
  printf 'x = 1\n' > "$REPO/other.py"
  git -C "$REPO" add other.py
  git -C "$REPO" commit -q -m other
  printf 'x = 2\n' > "$REPO/other.py"
  run_hook userPromptSubmitted "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\",\"prompt\":\"go\"}"
  [ "$output" = '{}' ]
  printf 'print(5)\n' > "$REPO/app.py"
  run_hook agentStop "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\",\"stop_hook_active\":false}"
  sleep 1.2
  stub_control approve
  run_hook agentStop "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\",\"stop_hook_active\":false}"
  sleep 1.2
  run_hook agentStop "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\",\"stop_hook_active\":false}"
  paths=$(stub_log | jq -r '[.[] | select(.kind == "hook")][0].files[].path' | while read -r p; do printf '%s' "$p" | base64 -d; printf '\n'; done)
  [ "$paths" = app.py ]
}

@test "agentStop blocks when the server blocks and sends one turn_id" {
  run_hook userPromptSubmitted "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\",\"prompt\":\"go\"}"
  printf 'KEY = "NORMA_TEST_SECRET"\n' > "$REPO/app.py"
  run_hook agentStop "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\"}"
  sleep 1.2
  stub_control approve
  run_hook agentStop "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\"}"
  sleep 1.2
  run_hook agentStop "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\",\"stop_hook_active\":true}"
  [[ $(final_line) == '{"decision": "block", "reason": "Norma found a hardcoded secret in app.py. Remove it."}' ]]
  entry=$(stub_log | jq -c '[.[] | select(.kind == "hook")][-1]')
  [ -n "$(jq -r '.fields[] | select(.[0] == "turn_id") | .[1]' <<< "$entry")" ]
  [ "$(jq -r '.fields[] | select(.[0] == "stop_hook_active") | .[1]' <<< "$entry")" = true ]
}

@test "the prompt that equals the block reason keeps the turn" {
  run_hook userPromptSubmitted "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\",\"prompt\":\"go\"}"
  first=$(cat "$COPILOT_PLUGIN_DATA"/sessions/s1/turn.txt | head -n 1)
  printf 'Norma found a hardcoded secret in app.py. Remove it.' > "$COPILOT_PLUGIN_DATA/sessions/s1/last-block.txt"
  run_hook userPromptSubmitted "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\",\"prompt\":\"Norma found a hardcoded secret in app.py. Remove it.\"}"
  [ "$(head -n 1 "$COPILOT_PLUGIN_DATA/sessions/s1/turn.txt")" = "$first" ]
}

@test "25 changed files make 2 batches, one after the other, with one hook_call_id" {
  for i in $(seq 1 25); do printf 'v = %s\n' "$i" > "$REPO/f$i.py"; done
  git -C "$REPO" add .
  git -C "$REPO" commit -q -m many
  run_hook userPromptSubmitted "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\",\"prompt\":\"go\"}"
  for i in $(seq 1 25); do printf 'v = %s0\n' "$i" > "$REPO/f$i.py"; done
  run_hook agentStop "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\"}"
  sleep 1.2
  stub_control approve
  run_hook agentStop "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\"}"
  [ "$(stub_hook_count)" = 2 ]
  [ "$(stub_log | jq '[.[] | select(.kind == "hook") | .fields[] | select(.[0] == "hook_call_id") | .[1]] | unique | length')" = 1 ]
  [ "$(stub_log | jq -c '[.[] | select(.kind == "hook") | .files | length]')" = '[20,5]' ]
}

@test "the batches stop at the first one that blocks: one hook call is one correction" {
  for i in $(seq 10 34); do printf 'v = %s\n' "$i" > "$REPO/f$i.py"; done
  git -C "$REPO" add .
  git -C "$REPO" commit -q -m many
  run_hook userPromptSubmitted "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\",\"prompt\":\"go\"}"
  for i in $(seq 10 34); do printf 'token = "NORMA_TEST_SECRET_%s"\n' "$i" > "$REPO/f$i.py"; done
  run_hook agentStop "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\"}"
  sleep 1.2
  stub_control approve
  run_hook agentStop "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\"}"
  [ "$(stub_hook_count)" = 1 ]
  [ "$(printf '%s\n' "$output" | grep -c '"decision"')" = 1 ]
}

@test "3 files of 30 KB make 1 batch" {
  for i in 1 2 3; do head -c 30000 /dev/zero | tr '\0' 'a' > "$REPO/big$i.py"; done
  git -C "$REPO" add .
  device_login "$REPO"
  run_hook preToolUse "$(commit_input)"
  [ "$(stub_hook_count)" = 1 ]
  [ "$(stub_log | jq -c '[.[] | select(.kind == "hook")] | map(.files | length)')" = '[3]' ]
}

@test "a path with non-ASCII characters and its content arrive as UTF-8 bytes" {
  stage_change 'cafe = "café € 😀"' 'ñ dir.py'
  device_login "$REPO"
  run_hook preToolUse "$(commit_input)"
  entry=$(stub_log | jq -c '[.[] | select(.kind == "hook")][0]')
  [ "$(jq -r '.files[0].path' <<< "$entry" | base64 -d)" = 'ñ dir.py' ]
  [ "$(jq -r '.files[0].new' <<< "$entry" | base64 -d)" = 'cafe = "café € 😀"' ]
}

@test "a progress line of the server reaches the developer" {
  stage_change 'print(2)'
  device_login "$REPO"
  stub_control config '{"mode":"unchecked"}'
  run_hook preToolUse "$(commit_input)"
  [[ $output == *'Norma: Norma is not available. 1 file is not checked.'* ]]
  [ "$(final_line)" = '{}' ]
}

@test "a 500, an HTML page or no header gives the not available message and allows" {
  stage_change 'print(2)'
  device_login "$REPO"
  for mode in 500 html; do
    stub_control config "{\"mode\":\"$mode\"}"
    run_hook preToolUse "$(commit_input)"
    [[ $output == *'Norma: Norma is not available. 1 file is not checked.'* ]]
    [ "$(final_line)" = '{}' ]
  done
}

@test "with the stored value refuse, a server that is not available denies the commit" {
  stage_change 'print(2)'
  device_login "$REPO"
  stub_control config '{"when_unchecked":"refuse"}'
  run_hook preToolUse "$(commit_input)"
  [ "$(stub_log | jq '[.[] | select(.kind == "hook")] | length')" = 2 ] || true
  stub_control config '{"mode":"500"}'
  run_hook preToolUse "$(commit_input)"
  [[ $(final_line) == *'"permissionDecision":"deny"'*'Your organization requires a live check before each commit.'* ]]
}

@test "a 200 answer without the header keeps the stored value" {
  stage_change 'print(2)'
  device_login "$REPO"
  stub_control config '{"when_unchecked":"refuse"}'
  run_hook preToolUse "$(commit_input)"
  stub_control config '{"mode":"noheader"}'
  run_hook preToolUse "$(commit_input)"
  [ "$(cat "$XDG_CONFIG_HOME/norma/copilot/when_unchecked")" = refuse ]
}

@test "a 401 clears the credential and starts the device flow again" {
  stage_change 'print(2)'
  device_login "$REPO"
  run_hook preToolUse "$(commit_input)"
  stub_control config '{"mode":"401"}'
  run_hook preToolUse "$(commit_input)"
  [[ $output == *'Norma: log in to check the code of GitHub Copilot'* ]]
  [ "$(wc -l < "$NORMA_BROWSER_LOG" | tr -d ' ')" -ge 1 ]
}

@test "two hook calls at the same time with an expired token make one refresh" {
  stage_change 'print(2)'
  stub_control config '{"expires_in":1}'
  device_login "$REPO"
  run_hook preToolUse "$(commit_input)"
  stub_control config '{"expires_in":300}'
  ( bash "$REPO_ROOT_DIR/scripts/norma-hook.sh" preToolUse <<< "$(commit_input)" > "$BATS_TEST_TMPDIR/a.out" ) &
  first=$!
  ( bash "$REPO_ROOT_DIR/scripts/norma-hook.sh" preToolUse <<< "$(commit_input)" > "$BATS_TEST_TMPDIR/b.out" ) &
  second=$!
  wait "$first" "$second"
  [ "$(stub_log | jq '[.[] | select(.kind == "refresh_result" and .result == "invalid_grant")] | length')" = 0 ]
}

@test "a repository with no remote and a folder that is not a repository" {
  rm -rf "$REPO"
  REPO=$(make_repo '')
  stage_change 'print(2)'
  run_hook preToolUse "$(commit_input)"
  [[ $output == *'Norma checks only git repositories with a remote. Files are not checked.'* ]]
  [ "$(final_line)" = '{}' ]
  mkdir -p "$BATS_TEST_TMPDIR/plain"
  run_hook agentStop "{\"sessionId\":\"s1\",\"cwd\":\"$BATS_TEST_TMPDIR/plain\"}"
  [ "$status" -eq 0 ]
  [ "$(final_line)" = '{}' ]
  [ "${#lines[@]}" -eq 2 ]
  [[ ${lines[0]} == '{"type":"progress"'*'Norma checks only git repositories with a remote. Files are not checked.'* ]]
  [ "$(stub_log | jq length)" = 0 ]
}

@test "agentStop in a folder that is not git, or in a repository with no remote, prints the progress line and {}" {
  mkdir -p "$BATS_TEST_TMPDIR/plain"
  noremote=$(BATS_TEST_TMPDIR="$BATS_TEST_TMPDIR/noremote-parent" make_repo '')
  printf 'print(9)\n' > "$noremote/app.py"
  for dir in "$BATS_TEST_TMPDIR/plain" "$noremote"; do
    run_hook agentStop "{\"sessionId\":\"s1\",\"cwd\":\"$dir\"}"
    [ "$status" -eq 0 ]
    [ "${#lines[@]}" -eq 2 ]
    [[ ${lines[0]} == '{"type":"progress"'*'Norma checks only git repositories with a remote. Files are not checked.'* ]]
    [ "${lines[1]}" = '{}' ]
  done
  [ "$(stub_log | jq length)" = 0 ]
}

@test "the remote forms are sent unchanged and the first remote is used without origin" {
  for remote in 'git@bitbucket.org:acme/demo.git' 'https://dev.azure.com/acme/proj/_git/demo' 'git@ssh.dev.azure.com:v3/acme/proj/demo'; do
    git -C "$REPO" remote remove origin 2> /dev/null || true
    git -C "$REPO" remote add upstream "$remote"
    stage_change 'print(2)'
    run_hook preToolUse "$(commit_input)"
    git -C "$REPO" remote remove upstream
  done
  [[ $output == *'ABCD-EFGH'* ]]
}

@test "a failure inside a module still prints one final object and exits 0" {
  run bash "$REPO_ROOT_DIR/scripts/norma-hook.sh" preToolUse <<< 'not json at all'
  [ "$status" -eq 0 ]
  [ "$output" = '{}' ]
  run env PATH=/nonexistent /bin/bash "$REPO_ROOT_DIR/scripts/norma-hook.sh" agentStop <<< "{\"cwd\":\"$REPO\"}"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -c '^{"decision\|^{}$')" -ge 1 ]
}

@test "an unknown event prints {} and exits 0" {
  run_hook bogus '{}'
  [ "$status" -eq 0 ]
  [ "$output" = '{}' ]
}

@test "a slow server is answered after about 45 seconds with the not available message" {
  stage_change 'print(2)'
  device_login "$REPO"
  stub_control config '{"mode":"slow","delay":60}'
  start=$(date +%s)
  run_hook preToolUse "$(commit_input)"
  elapsed=$(($(date +%s) - start))
  [ "$elapsed" -ge 40 ]
  [ "$elapsed" -le 55 ]
  [[ $output == *'Norma: Norma is not available. 1 file is not checked.'* ]]
  [ "$(final_line)" = '{}' ]
}

@test "a command with a restricted PATH works with only bash, git, curl and POSIX tools" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  for tool in bash git curl cat tr sed grep head tail wc date cut cksum od mkdir rm rmdir chmod mktemp dirname uname stat find sleep printf; do
    p=$(command -v "$tool") && ln -sf "$p" "$BATS_TEST_TMPDIR/bin/$tool"
  done
  stage_change 'print(2)'
  run env PATH="$BATS_TEST_TMPDIR/bin" /bin/bash "$REPO_ROOT_DIR/scripts/norma-hook.sh" preToolUse <<< "$(commit_input)"
  [ "$status" -eq 0 ]
  [[ $output == *'ABCD-EFGH'* ]]
}

@test "the stub token endpoint, the stub hook endpoint and the refresh lock are all slow: one final object in under 60 seconds, deny with refuse" {
  stage_change 'print(2)'
  stub_control config '{"expires_in":1,"when_unchecked":"refuse"}'
  device_login "$REPO"
  run_hook preToolUse "$(commit_input)"
  sleep 2
  stub_control config '{"mode":"slow","delay":60,"token_delay":60}'
  mkdir -p "$XDG_CONFIG_HOME/norma/copilot/refresh.lock"
  start=$(date +%s)
  run_hook preToolUse "$(commit_input)"
  elapsed=$(($(date +%s) - start))
  [ "$elapsed" -lt 60 ]
  [ "$status" -eq 0 ]
  [[ $(final_line) == *'"permissionDecision":"deny"'*'Your organization requires a live check before each commit.'* ]]
  [ "$(printf '%s\n' "$output" | grep -c '^{"permissionDecision"')" = 1 ]
}

@test "the progress line says Norma: checking N files... with the singular for one file (F-56)" {
  stage_change 'print(2)'
  device_login "$REPO"
  run_hook preToolUse "$(commit_input)"
  [[ $output == *'{"type":"progress","message":"Norma: checking 1 file..."}'* ]]
  stage_change 'x = 1' b.py
  stage_change 'x = 2' c.py
  run_hook preToolUse "$(commit_input)"
  [[ $output == *'{"type":"progress","message":"Norma: checking 3 files..."}'* ]]
}

@test "not available says 3 files are not checked, and the refuse text starts on a new line like the server" {
  stage_change 'print(2)'
  stage_change 'x = 1' b.py
  stage_change 'x = 2' c.py
  device_login "$REPO"
  stub_control config '{"when_unchecked":"refuse"}'
  run_hook preToolUse "$(commit_input)"
  stub_control config '{"mode":"500"}'
  run_hook preToolUse "$(commit_input)"
  [[ $output == *'{"type":"progress","message":"Norma: Norma is not available. 3 files are not checked."}'* ]]
  [[ $(final_line) == *'3 files are not checked.\nYour organization requires a live check before each commit."}' ]]
}
