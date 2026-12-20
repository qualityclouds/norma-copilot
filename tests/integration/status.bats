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
  [[ $output == *'Repository of this folder: https://github.com/acme/demo.git'* ]]
  [[ $output == *'Norma server: not asked: the next live check opens the Norma login'* ]]
  [ "$(stub_log | jq length)" = 0 ]
}

# logged_in: the plugin has a credential for the stub.
logged_in() {
  device_login "$REPO"
  run_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
}

# sent_token: the access token of the last status request of the stub.
sent_token() { stub_log | jq -r '[.[] | select(.kind == "status")][-1].token'; }

@test "status with a credential asks the status endpoint with the token and prints one line for each item" {
  logged_in
  run_status
  [ "$status" -eq 0 ]
  [[ $output == *'Norma login: logged in'* ]]
  [[ $output == *$'Norma account: dev@example.com\nOrganization: Acme\nNorma knows this repository: yes (demo)\nLast live check that Norma recorded: 2026-12-14T14:02:11Z'* ]]
  [ "$(stub_log | jq '[.[] | select(.kind == "status")] | length')" = 1 ]
  [[ $(sent_token) == access-* ]]
  [[ $output != *"$(sent_token)"* ]]
  [ "$(stub_log | jq -r '[.[] | select(.kind == "status")][0].remote_url')" = https://github.com/acme/demo.git ]
}

@test "status says that Norma does not know a repository that is not imported, with the message of the server" {
  logged_in
  git -C "$REPO" remote set-url origin https://github.com/acme/other.git
  run_status
  [[ $output == *'Norma knows this repository: no. This repository is not in Norma. Ask your Norma admin to import it. Files are not checked.'* ]]
}

@test "status of a folder with no remote says none and does not send remote_url" {
  logged_in
  git -C "$REPO" remote remove origin
  run_status
  [[ $output == *'Repository of this folder: none. Norma checks only git repositories with a remote. Files are not checked.'* ]]
  [[ $output == *'Norma knows this repository: no. Norma checks only git repositories with a remote. Files are not checked.'* ]]
  [ "$(stub_log | jq -r '[.[] | select(.kind == "status")][0].remote_url')" = '' ]
}

@test "status sends the remote URL-encoded and the server decodes the same text, for each form of remote" {
  logged_in
  local remote
  for remote in 'https://github.com/acme/my demo.git' 'https://github.com/acme/ñandú.git' 'https://git.example.com/a@b/c?x=1&y=2#frag' \
    'https://dev.azure.com/org/My Project/_git/re po' 'git@ssh.dev.azure.com:v3/org/proj/repo' 'ssh://git@github.com/acme/demo.git'; do
    git -C "$REPO" remote set-url origin "$remote"
    run_status
    [ "$status" -eq 0 ]
    got=$(stub_log | jq -a '[.[] | select(.kind == "status")][-1].remote_url')
    [ "$got" = "$(printf '%s' "$remote" | jq -Rsa .)" ] || { echo "sent $got for $remote" >&3; return 1; }
  done
}

@test "status sends a remote with a user and a password without the user and the password, and never prints them" {
  logged_in
  git -C "$REPO" remote set-url origin 'https://user:SECRET-PAT@dev.azure.com/org/proj/_git/repo'
  run_status
  [[ $output != *SECRET-PAT* && $output != *user:* ]]
  [ "$(stub_log | jq -r '[.[] | select(.kind == "status")][-1].remote_url')" = 'https://dev.azure.com/org/proj/_git/repo' ]
  [[ $(stub_log) != *SECRET-PAT* ]]
}

@test "status refreshes an expired token before it asks" {
  stub_control config '{"expires_in":1}'
  logged_in
  sleep 2
  stub_control config '{"expires_in":300}'
  run_status
  [[ $output == *'Norma account: dev@example.com'* ]]
  [ "$(stub_log | jq '[.[] | select(.kind == "token" and .grant == "refresh_token")] | length')" = 1 ]
}

@test "status with a credential that cannot be renewed now says so, and does not say that the login opens" {
  stub_control config '{"expires_in":1}'
  logged_in
  sleep 2
  mkdir -p "$XDG_CONFIG_HOME/norma/copilot/refresh.lock"
  run_status
  [[ $output == *'Norma login: logged in'* ]]
  [[ $output == *'Norma server: not asked: the login could not be renewed now'* ]]
  [ "$(stub_log | jq '[.[] | select(.kind == "status")] | length')" = 0 ]
}

@test "status says the login is not valid when the server answers 401" {
  logged_in
  stub_control reset
  run_status
  [[ $output == *'Norma server: the login is not valid (the next live check opens the Norma login again)'* ]]
}

@test "status shows the failure of the server in one line and never prints the token" {
  logged_in
  local mode line
  for row in '500|Norma server: not available' '503|Norma server: not available' '403html|Norma server: not available' \
    '429|Norma server: busy, try again in 30 seconds'; do
    mode=${row%%|*}; line=${row#*|}
    stub_control config "{\"status_mode\":\"$mode\"}"
    run_status
    [[ $output == *"$line"* ]]
    [[ $output != *"$(sent_token)"* ]]
    [[ $output != *'<html>'* ]]
  done
}

@test "status says not available after about 10 seconds when the server does not answer" {
  logged_in
  stub_control config '{"status_mode":"slow","status_delay":15}'
  start=$(date +%s)
  run_status
  elapsed=$(($(date +%s) - start))
  [ "$elapsed" -ge 9 ]
  [ "$elapsed" -le 14 ]
  [[ $output == *'Norma server: not available'* ]]
}
