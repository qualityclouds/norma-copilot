#!/usr/bin/env bash
# Helpers of the bats integration tests: temporary git repositories, the stub server and the hook runner.

REPO_ROOT_DIR="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"

# make_repo [REMOTE]: a repository with one committed file app.py. Prints its path.
make_repo() {
  local repo="$BATS_TEST_TMPDIR/repo" remote="${1-https://github.com/acme/demo.git}"
  mkdir -p "$repo"
  git -C "$repo" init -q
  git -C "$repo" config user.email t@example.com
  git -C "$repo" config user.name t
  git -C "$repo" config core.autocrlf false
  printf 'print(1)\n' > "$repo/app.py"
  git -C "$repo" add app.py
  git -C "$repo" commit -q -m init
  if [ -n "$remote" ]; then git -C "$repo" remote add origin "$remote"; fi
  printf '%s' "$repo"
}

# python_cmd: python3, or python where python3 is only a launcher stub (Windows).
python_cmd() { if python3 -c '' > /dev/null 2>&1; then printf python3; else printf python; fi; }

start_stub() {
  "$(python_cmd)" -I "$REPO_ROOT_DIR/tests/stub/norma_stub.py" 0 > "$BATS_TEST_TMPDIR/stub.port" 2> /dev/null &
  STUB_PID=$!
  local i
  for i in $(seq 1 100); do
    [ -s "$BATS_TEST_TMPDIR/stub.port" ] && break
    sleep 0.2
  done
  STUB_PORT=$(cat "$BATS_TEST_TMPDIR/stub.port")
  export NORMA_API_BASE="http://127.0.0.1:$STUB_PORT" NORMA_ISSUER="http://127.0.0.1:$STUB_PORT/realms/test"
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config" COPILOT_PLUGIN_DATA="$BATS_TEST_TMPDIR/data" NORMA_BROWSER_LOG="$BATS_TEST_TMPDIR/browser.log"
}

stop_stub() { [ -z "${STUB_PID:-}" ] || kill "$STUB_PID" 2> /dev/null || true; }

stub_control() { curl -s -X POST "$NORMA_API_BASE/_stub/$1" -H 'Content-Type: application/json' -d "${2:-{\}}" > /dev/null; }

stub_log() { curl -s "$NORMA_API_BASE/_stub/log"; }

# stub_hook_count: how many hook requests the stub got.
stub_hook_count() { stub_log | jq '[.[] | select(.kind == "hook")] | length'; }

# device_login REPO: runs the device flow to the end. The repository has a staged change.
# The first call asks for a code, the second one (after the approval) gets the token and checks.
device_login() {
  run_hook preToolUse "$(pre_tool_input "$1" 'git commit -m x')"
  stub_control approve
  sleep 1.2
}

# run_hook EVENT JSON: runs the real entry script. The output is in $output (bats run).
run_hook() {
  run bash "$REPO_ROOT_DIR/scripts/norma-hook.sh" "$1" <<< "$2"
}

pre_tool_input() {
  jq -nc --arg cwd "$1" --arg cmd "$2" --arg tool "${3:-bash}" \
    '{sessionId: "s1", cwd: $cwd, toolCallId: "call-1", toolName: $tool, toolArgs: {command: $cmd}}'
}
