#!/usr/bin/env bats
# Integration tests of the status command of norma-hook.sh (GET /api/v1/plugin/copilot/status).

# shellcheck source=helpers/repo.sh
load helpers/repo.sh

setup() {
  start_stub
  REPO=$(make_repo)
  printf 'print(2)\n' > "$REPO/app.py"
  git -C "$REPO" add app.py
}

teardown() { stop_stub; }

run_status() { run bash -c 'cd "$1" && bash "$2/scripts/norma-hook.sh" status' _ "$REPO" "$REPO_ROOT_DIR"; }

@test "status without a credential prints the local data and makes no call" {
  run_status
  [ "$status" -eq 0 ]
  [[ $output == *'Norma login: not logged in'* ]]
  [[ $output == *'Repository remote: https://github.com/acme/demo.git'* ]]
  [[ $output == *'Norma server: not asked (not logged in)'* ]]
  [ "$(stub_log | jq length)" = 0 ]
}

@test "status with a credential asks the status endpoint with the token and prints the answer" {
  device_login "$REPO"
  run_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  run_status
  [ "$status" -eq 0 ]
  [[ $output == *'Norma login: logged in'* ]]
  [[ $output == *'Norma server: {"account":"dev@example.com","organization":"Acme"}'* ]]
  [ "$(stub_log | jq '[.[] | select(.kind == "status")] | length')" -ge 1 ]
  [[ $(stub_log | jq -r '[.[] | select(.kind == "status")][0].token') == access-* ]]
  [ "$(stub_log | jq -r '[.[] | select(.kind == "status")][0].remote_url')" = https://github.com/acme/demo.git ]
}

@test "status refreshes an expired token before it asks" {
  stub_control config '{"expires_in":1}'
  device_login "$REPO"
  run_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  sleep 2
  stub_control config '{"expires_in":300}'
  run_status
  [[ $output == *'Norma server: {"account"'* ]]
  [ "$(stub_log | jq '[.[] | select(.kind == "token" and .grant == "refresh_token")] | length')" = 1 ]
}

@test "status says not available when the server fails" {
  device_login "$REPO"
  run_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  stub_control config '{"status_mode":"500"}'
  run_status
  [[ $output == *'Norma server: not available'* ]]
}
