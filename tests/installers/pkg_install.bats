#!/usr/bin/env bats
# AC1 and AC5 on macOS: the real PKG installed and removed on the runner. It changes /etc and /Library, so it runs only with
# NORMA_INSTALLER_E2E=1 (the CI job sets it), and it needs macOS, pkgbuild and a root that does not ask for a password
# (the macos-latest runner has one). Anywhere else the tests skip.
bats_require_minimum_version 1.5.0

setup() {
  [ "${NORMA_INSTALLER_E2E:-}" = 1 ] || skip "set NORMA_INSTALLER_E2E=1 to install the package on this machine"
  [ "$(uname -s)" = Darwin ] || skip "needs macOS"
  command -v pkgbuild > /dev/null || skip "needs pkgbuild"
  sudo -n true 2> /dev/null || skip "needs sudo without a password"
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  PKG="$BATS_TEST_TMPDIR/norma.pkg"
  POLICY=/etc/github-copilot/policy.d/norma.json
  RUNTIME="/Library/Application Support/Norma/copilot"
  STUB_PID=''
}

teardown() {
  [ -z "$STUB_PID" ] || kill "$STUB_PID" 2> /dev/null || true
  [ "${NORMA_INSTALLER_E2E:-}" = 1 ] && [ "$(uname -s)" = Darwin ] || return 0
  sudo -n bash "$RUNTIME/uninstall.sh" > /dev/null 2>&1 || true
}

install_pkg() {
  bash "$ROOT/installers/macos/build-pkg.sh" "$(jq -r .version "$ROOT/plugin.json")" "$PKG"
  sudo -n installer -pkg "$PKG" -target /
}

# start_stub: the stub of the Norma API, and the installed config pointed at it (the policy copy reads only that file).
start_stub() {
  python3 -I "$ROOT/tests/stub/norma_stub.py" 0 > "$BATS_TEST_TMPDIR/stub.port" &
  STUB_PID=$!
  local tries=0
  while [ ! -s "$BATS_TEST_TMPDIR/stub.port" ] && [ "$tries" -lt 50 ]; do sleep 0.2; tries=$((tries + 1)); done
  BASE="http://127.0.0.1:$(cat "$BATS_TEST_TMPDIR/stub.port")"
  jq --arg base "$BASE" '.api_base = $base | .issuer = ($base + "/realms/test")' "$RUNTIME/config/norma.json" | sudo -n tee "$RUNTIME/config/norma.json.new" > /dev/null
  sudo -n mv "$RUNTIME/config/norma.json.new" "$RUNTIME/config/norma.json"
  export NORMA_BROWSER_LOG="$BATS_TEST_TMPDIR/browser.log" COPILOT_PLUGIN_DATA="$BATS_TEST_TMPDIR/plugin-data" HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
}

stub_log() { curl -s "$BASE/_stub/log"; }
hook_count() { stub_log | jq '[.[] | select(.kind == "hook")] | length'; }

# make_repo NAME SECRET: a repository with one staged file; the file holds the marker secret when SECRET is 1.
make_repo() {
  REPO="$BATS_TEST_TMPDIR/$1"
  git init -q "$REPO"
  git -C "$REPO" remote add origin https://github.com/acme/demo.git
  if [ "$2" = 1 ]; then echo 'KEY = "NORMA_TEST_SECRET"' > "$REPO/change.py"; else echo 'VALUE = 1' > "$REPO/change.py"; fi
  git -C "$REPO" add change.py
}

commit_event() { jq -nc --arg cwd "$REPO" '{sessionId: "s1", cwd: $cwd, toolCallId: "c1", toolName: "bash", toolArgs: {command: "git commit -m x"}}'; }

# run_command JSON_FILE KEY: runs the preToolUse command of a hook file the way Copilot does, through a shell with the JSON on stdin.
run_command() { /bin/bash -c "$(jq -r '.hooks.preToolUse[0].bash' "$1")" < <(commit_event); }

# login: the first event starts the device login at the stub, the test approves it, the next event has a token.
login() {
  commit_event | /bin/bash -c "$(jq -r '.hooks.preToolUse[0].bash' "$POLICY")" > /dev/null
  curl -s -X POST "$BASE/_stub/approve" -H 'Content-Type: application/json' -d '{}' > /dev/null
  sleep 1.5
}

@test "the package installs the policy file and the runtime with root:wheel and no group or world write" {
  install_pkg
  [ -f "$POLICY" ]
  for item in /etc/github-copilot /etc/github-copilot/policy.d "$POLICY" "$RUNTIME" "$RUNTIME/scripts/norma-hook.sh"; do
    [ "$(stat -f '%Su:%Sg' "$item")" = root:wheel ]
    [ -z "$(find "$item" -prune \( -perm -020 -o -perm -002 \))" ]
  done
}

@test "the installed policy file is the generated file, and the hook runs the installed copy" {
  install_pkg
  bash "$ROOT/installers/policy/build-policy-file.sh" macos "$BATS_TEST_TMPDIR/fresh.json"
  cmp "$POLICY" "$BATS_TEST_TMPDIR/fresh.json"
  echo '{"sessionId":"s1","cwd":"/tmp"}' | /bin/bash "$RUNTIME/scripts/norma-hook.sh" sessionStart policy > /dev/null
}

@test "uninstall.sh removes the policy file, the runtime and the package receipt" {
  install_pkg
  pkgutil --pkg-info com.qualityclouds.norma.copilot > /dev/null
  sudo -n bash "$RUNTIME/uninstall.sh"
  [ ! -e "$POLICY" ]
  [ ! -e "$RUNTIME" ]
  run ! pkgutil --pkg-info com.qualityclouds.norma.copilot
}

@test "the package refuses to install over a link at the policy folder" {
  sudo -n mkdir -p /etc
  sudo -n ln -s /tmp/norma-elsewhere /etc/github-copilot
  bash "$ROOT/installers/macos/build-pkg.sh" 0.0.1 "$PKG"
  run sudo -n installer -pkg "$PKG" -target /
  sudo -n rm -f /etc/github-copilot
  [ "$status" -ne 0 ]
}

@test "the installed config names the production issuer" {
  install_pkg
  [ "$(jq -r .issuer "$RUNTIME/config/norma.json")" = "https://account.qualityclouds.com/realms/ai-production" ]
}

@test "the installed policy command runs like Copilot runs it: a staged secret is denied, a clean change gives {}" {
  install_pkg
  start_stub
  make_repo secret 1; login
  run_command "$POLICY" | grep -q '"permissionDecision": "deny"'
  make_repo clean 0
  [ "$(run_command "$POLICY" | tail -n 1)" = '{}' ]
}

@test "the plugin command and the policy command for one commit event send exactly one request" {
  install_pkg
  start_stub
  make_repo secret 1; login
  before=$(hook_count)
  export COPILOT_PLUGIN_ROOT="$ROOT"
  [ "$(run_command "$ROOT/com.github.copilot/hooks/hooks.json" | tail -n 1)" = '{}' ]
  run_command "$POLICY" | grep -q '"permissionDecision": "deny"'
  [ "$(( $(hook_count) - before ))" = 1 ]
}

@test "the plugin copy alone, with the policy file present, gives {} and sends no request" {
  install_pkg
  start_stub
  make_repo secret 1; login
  before=$(hook_count)
  export COPILOT_PLUGIN_ROOT="$ROOT"
  [ "$(run_command "$ROOT/com.github.copilot/hooks/hooks.json" | tail -n 1)" = '{}' ]
  [ "$(hook_count)" = "$before" ]
}
