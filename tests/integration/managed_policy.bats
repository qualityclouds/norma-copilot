#!/usr/bin/env bats
# shellcheck disable=SC2016
# Integration tests of the managed install on Linux: the plugin copy and the policy copy of norma-hook.sh against the stub.
# They run as root in a container: root writes the real /etc/github-copilot/policy.d/norma.json and the runtime folder at
# its literal macOS path (the trust check of the policy file looks at that folder), and the hooks run as the user
# "nobody", like the hooks of a developer. Outside a root container they are skipped.

# shellcheck source=helpers/repo.sh
load helpers/repo.sh

POLICY_DIR=/etc/github-copilot/policy.d

setup() {
  [ "$(id -u)" -eq 0 ] || skip "needs root to write the policy folder"
  command -v setpriv > /dev/null || skip "needs setpriv"
  start_stub
  REPO=$(make_repo)
  INSTALL='/Library/Application Support/Norma/copilot'
  rm -rf '/Library/Application Support/Norma'
  mkdir -p "$INSTALL/config"
  cp -R "$REPO_ROOT_DIR/scripts" "$INSTALL/scripts"
  cp "$REPO_ROOT_DIR/plugin.json" "$INSTALL/plugin.json"
  jq -n --arg base "$NORMA_API_BASE" --arg issuer "$NORMA_ISSUER" '{api_base: $base, issuer: $issuer, client_id: "norma-copilot-plugin"}' > "$INSTALL/config/norma.json"
  chmod -R go-w "$INSTALL"
  chmod 755 "$BATS_TEST_TMPDIR" "$(dirname "$BATS_TEST_TMPDIR")" "$(dirname "$(dirname "$BATS_TEST_TMPDIR")")"
  chown -R nobody "$REPO" "$BATS_TEST_TMPDIR/config" "$BATS_TEST_TMPDIR/data" 2> /dev/null || true
  mkdir -p "$BATS_TEST_TMPDIR/config" "$BATS_TEST_TMPDIR/data"
  chown -R nobody "$REPO" "$BATS_TEST_TMPDIR/config" "$BATS_TEST_TMPDIR/data"
  rm -rf "$POLICY_DIR"
}

teardown() {
  stop_stub
  rm -rf /etc/github-copilot '/Library/Application Support/Norma'
}

install_policy_file() {
  mkdir -p "$POLICY_DIR"
  printf '{"version":1}' > "$POLICY_DIR/norma.json"
  chmod 755 /etc/github-copilot "$POLICY_DIR"
  chmod 644 "$POLICY_DIR/norma.json"
}

as_nobody() { setpriv --reuid=65534 --regid=65534 --clear-groups "$@"; }

# plugin_hook EVENT JSON: the command of the plugin (hooks.json). policy_hook EVENT JSON: the command of the policy file.
plugin_hook() { run as_nobody bash "$REPO_ROOT_DIR/scripts/norma-hook.sh" "$1" <<< "$2"; }
policy_hook() { run as_nobody env NORMA_API_BASE=http://127.0.0.1:9 NORMA_ISSUER=http://127.0.0.1:9/r bash "$INSTALL/scripts/norma-hook.sh" "$1" policy <<< "$2"; }

stage_secret() {
  printf 'KEY = "NORMA_TEST_SECRET"\n' > "$REPO/app.py"
  as_nobody git -C "$REPO" add app.py
}

login() {
  plugin_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  stub_control approve
  sleep 1.2
}

final_line() { printf '%s\n' "$output" | tail -n 1; }

@test "with a trusted policy file the plugin copy prints {} and makes no request" {
  stage_secret
  install_policy_file
  plugin_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  [ "$status" -eq 0 ]
  [ "$output" = '{}' ]
  [ "$(stub_log | jq length)" = 0 ]
}

@test "without a policy file the plugin copy checks the commit as before" {
  stage_secret
  login
  plugin_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  [ "$(final_line)" = '{"permissionDecision": "deny", "permissionDecisionReason": "Norma found a hardcoded secret in app.py."}' ]
  [ "$(stub_hook_count)" = 1 ]
}

@test "the policy copy uses the login and the installation of the plugin copy and ignores the environment" {
  stage_secret
  login
  plugin_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  install_policy_file
  policy_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  [ "$(final_line)" = '{"permissionDecision": "deny", "permissionDecisionReason": "Norma found a hardcoded secret in app.py."}' ]
  [ "$(stub_hook_count)" = 2 ]
  [ "$(stub_log | jq -r '[.[] | select(.kind == "hook") | .fields[] | select(.[0] == "installation_id") | .[1]] | unique | length')" = 1 ]
}

@test "an exported NORMA_EXCLUDE_RULES does not stop the policy copy from sending the staged file" {
  stage_secret
  login
  plugin_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  install_policy_file
  export NORMA_EXCLUDE_RULES='*'
  policy_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  [[ $(final_line) == *'"permissionDecision": "deny"'* ]]
  [ "$(stub_hook_count)" = 2 ]
}

@test "the plugin command and the policy command for one commit event give one request" {
  stage_secret
  login
  install_policy_file
  plugin_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  [ "$output" = '{}' ]
  policy_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  [[ $(final_line) == *'"permissionDecision": "deny"'* ]]
  [ "$(stub_hook_count)" = 1 ]
}

@test "a policy file of a standard user does not silence the plugin copy" {
  stage_secret
  login
  install_policy_file
  chown nobody "$POLICY_DIR/norma.json"
  plugin_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  [[ $(final_line) == *'"permissionDecision": "deny"'* ]]
}

@test "a link to a file of root does not silence the plugin copy" {
  stage_secret
  login
  mkdir -p "$POLICY_DIR"
  chmod 755 /etc/github-copilot "$POLICY_DIR"
  ln -s /etc/passwd "$POLICY_DIR/norma.json"
  plugin_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  [[ $(final_line) == *'"permissionDecision": "deny"'* ]]
}

@test "the plugin copy answers {} to a preToolUse input above 1 MB with no write error" {
  install_policy_file
  run bash -c '{ printf "{\"toolName\":\"bash\",\"toolArgs\":{\"command\":\"echo "; head -c 1500000 /dev/zero | tr "\\0" a; printf "\"}}"; } | setpriv --reuid=65534 --regid=65534 --clear-groups bash "$1" preToolUse' _ "$REPO_ROOT_DIR/scripts/norma-hook.sh"
  [ "$status" -eq 0 ]
  [ "$output" = '{}' ]
}

@test "the policy copy at the end of a turn sends the dirty files when the turn snapshot is of the plugin copy" {
  printf 'print(3)\n' > "$REPO/app.py"
  as_nobody git -C "$REPO" add app.py
  login
  as_nobody git -C "$REPO" reset -q
  printf 'print(2)\n' > "$REPO/app.py"
  chown nobody "$REPO/app.py"
  install_policy_file
  policy_hook agentStop "{\"sessionId\":\"s1\",\"cwd\":\"$REPO\"}"
  [ "$status" -eq 0 ]
  [ "$(stub_hook_count)" = 1 ]
}

@test "the policy copy allows when no setting is stored and the server does not answer" {
  stage_secret
  login
  rm -f "$BATS_TEST_TMPDIR/config/norma/copilot/when_unchecked"
  install_policy_file
  jq '.api_base = "http://127.0.0.1:9"' "$INSTALL/config/norma.json" > "$INSTALL/config/n.tmp" && mv "$INSTALL/config/n.tmp" "$INSTALL/config/norma.json"
  policy_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  [ "$status" -eq 0 ]
  [[ $(final_line) != *'"permissionDecision"'* ]]
}

# ms_of_plugin_hook SCRIPT JSON: the time of one run of the plugin command, as the user nobody, in milliseconds.
ms_of_plugin_hook() {
  HOOK_SCRIPT=$1 HOOK_INPUT=$2 python3 -I -c '
import os, subprocess, time
start = time.perf_counter()
subprocess.run(["setpriv", "--reuid=65534", "--regid=65534", "--clear-groups", "bash", os.environ["HOOK_SCRIPT"], "preToolUse"], input=os.environ["HOOK_INPUT"].encode(), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
print(int((time.perf_counter() - start) * 1000))
'
}

median_of_ten() {
  local i
  for i in $(seq 1 10); do ms_of_plugin_hook "$1" "$2"; done | sort -n | sed -n 5p
}

@test "the stand-down path takes at most 50 ms more than the QSA-2921 hook, also with an input above 1 MB" {
  local ref=${NORMA_BASELINE_REF:-cb2dda6} input before after
  git -C "$REPO_ROOT_DIR" cat-file -e "$ref^{commit}" 2> /dev/null || skip "the history has no QSA-2921 commit"
  mkdir -p "$BATS_TEST_TMPDIR/baseline"
  git -C "$REPO_ROOT_DIR" archive "$ref" scripts config plugin.json | tar -x -C "$BATS_TEST_TMPDIR/baseline"
  chmod -R go+rX "$BATS_TEST_TMPDIR/baseline"
  input=$(python3 -I -c 'import json, sys; print(json.dumps({"toolName": "bash", "toolArgs": {"command": "echo " + "a" * 1500000}}))')
  before=$(median_of_ten "$BATS_TEST_TMPDIR/baseline/scripts/norma-hook.sh" "$input")
  install_policy_file
  after=$(median_of_ten "$REPO_ROOT_DIR/scripts/norma-hook.sh" "$input")
  echo "baseline: $before ms, stand-down: $after ms" >&3
  [ "$after" -le $((before + 50)) ]
}
