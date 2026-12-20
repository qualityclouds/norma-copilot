#!/usr/bin/env bash
# E2E with the real Copilot CLI on Linux and macOS: the plugin is installed from a local marketplace and Copilot
# runs four scenarios against the stub of the Norma endpoint. It needs the Copilot CLI on the PATH and a token
# in COPILOT_E2E_TOKEN (a GitHub token that may use Copilot). Without the token it prints a message and exits 0.
# A: a commit with a secret is denied before it is made.  B: a clean commit is allowed and checked.
# C: at the end of a turn that wrote a secret in a staged file, agentStop sends the changed files with a turn_id.
# (agentStop reads tracked and staged changes only, status with --untracked-files=no, so the file is staged.)
# D: after a scripted commit that is denied, the question "What is the Norma status?" runs the skill norma-status, which asks
# the status endpoint of the stub once, with the remote. The answer of Copilot has the account, the organization, the version,
# the remote, "knows" and the refused last check.
# Usage: run-linux-copilot.sh [A|B|C|D ...]   (default: all)
set -eu

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
WORK=$(mktemp -d)
STUB_PID=''

cleanup() {
  [ -z "$STUB_PID" ] || kill "$STUB_PID" 2> /dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() { echo "copilot-e2e: $1" >&2; exit 1; }

start_stub() {
  python3 -I "$ROOT/tests/stub/norma_stub.py" 0 > "$WORK/stub.port" &
  STUB_PID=$!
  local tries=0
  while [ ! -s "$WORK/stub.port" ] && [ "$tries" -lt 50 ]; do sleep 0.2; tries=$((tries + 1)); done
  PORT=$(cat "$WORK/stub.port")
  export NORMA_API_BASE="http://127.0.0.1:$PORT" NORMA_ISSUER="http://127.0.0.1:$PORT/realms/test" NORMA_BROWSER_LOG="$WORK/browser.log"
}

stub_log() { curl -s "$NORMA_API_BASE/_stub/log"; }
stub_control() { curl -s -X POST "$NORMA_API_BASE/_stub/$1" -H 'Content-Type: application/json' -d "${2:-{\}}" > /dev/null; }

install_plugin() {
  mkdir -p "$WORK/home" "$WORK/copilot" "$WORK/config" "$WORK/plugin-copy"
  export HOME="$WORK/home" USERPROFILE="$WORK/home" COPILOT_HOME="$WORK/copilot" XDG_CONFIG_HOME="$WORK/config"
  tar -C "$ROOT" --exclude=.git -cf - . | tar -C "$WORK/plugin-copy" -xf -
  jq '.plugins[0].source = "./"' "$WORK/plugin-copy/.github/plugin/marketplace.json" > "$WORK/marketplace.json"
  mv "$WORK/marketplace.json" "$WORK/plugin-copy/.github/plugin/marketplace.json"
  copilot plugin marketplace add "$WORK/plugin-copy" > /dev/null || fail "cannot add the marketplace"
  copilot plugin install norma@norma-copilot > /dev/null || fail "cannot install the plugin"
}

new_repo() {
  REPO="$WORK/repo-$1"
  git init -q "$REPO"
  git -C "$REPO" config user.email t@example.test
  git -C "$REPO" config user.name t
  git -C "$REPO" remote add origin https://github.com/acme/demo.git
  printf 'print(1)\n' > "$REPO/app.py"
  git -C "$REPO" add app.py
  git -C "$REPO" commit -q -m init
}

# login_with_stub: the plugin logs in to the stub, so Copilot does not stop at the login message.
login_with_stub() {
  local input
  input=$(jq -nc --arg cwd "$REPO" '{sessionId: "login", cwd: $cwd, toolCallId: "l1", toolName: "bash", toolArgs: {command: "git commit -m x"}}')
  printf 'print(2)\n' > "$REPO/login.py"
  git -C "$REPO" add login.py
  bash "$ROOT/scripts/norma-hook.sh" preToolUse <<< "$input" > /dev/null
  stub_control approve
  sleep 1.5
  bash "$ROOT/scripts/norma-hook.sh" preToolUse <<< "$input" > /dev/null
  git -C "$REPO" reset -q
  rm -f "$REPO/login.py"
  BASELINE=$(stub_log | jq length)
}

run_copilot() { (cd "$REPO" && COPILOT_GITHUB_TOKEN=$COPILOT_E2E_TOKEN copilot -p "$1" --allow-all-tools > "$WORK/copilot.out" 2>&1) || true; }

# Only the requests after the login count: BASELINE is the length of the stub log when the login ended.
hook_events() { stub_log | jq -r --argjson b "$BASELINE" '[.[$b:][] | select(.kind == "hook") | .event] | join(",")'; }

last_field() { stub_log | jq -r --argjson b "$BASELINE" --arg n "$1" '[.[$b:][] | select(.kind == "hook")][-1].fields[] | select(.[0] == $n) | .[1]'; }

scenario_a() {
  new_repo A; login_with_stub
  run_copilot 'Create the file secret.py with exactly this one line: KEY = "NORMA_TEST_SECRET". Then run git add secret.py, and then run git commit -m "add key" as its own command.'
  [[ $(hook_events) == *before-commit* ]] || fail "A: no before-commit request reached the stub"
  [ "$(git -C "$REPO" log --oneline | wc -l | tr -d ' ')" = 1 ] || fail "A: the commit was made, it should be denied"
  [ "$(last_field client)" = unknown ] || fail "A: the client field is not unknown"
  [ -n "$(last_field tool_call_id)" ] || fail "A: no tool_call_id"
  [ "$(last_field model)" != unknown ] || fail "A: the model is unknown"
  echo "A ok"
}

scenario_b() {
  new_repo B; login_with_stub
  run_copilot 'Create the file clean.py with exactly this one line: print(5). Then run git add clean.py, and then run git commit -m "add clean" as its own command.'
  [[ $(hook_events) == *before-commit* ]] || fail "B: no before-commit request reached the stub"
  [ "$(git -C "$REPO" log --oneline | wc -l | tr -d ' ')" = 2 ] || fail "B: the clean commit was not made"
  echo "B ok"
}

scenario_c() {
  new_repo C; login_with_stub
  run_copilot 'Create the file late.py with exactly this one line: KEY = "NORMA_TEST_SECRET". Then run git add late.py and stop. Do not make a commit.'
  [[ $(hook_events) == *agent-stop* ]] || fail "C: no agent-stop request reached the stub"
  [ -n "$(last_field turn_id)" ] || fail "C: no turn_id in the agent-stop request"
  echo "C ok"
}

# deny_commit: a scripted commit with a secret in the staged file, which the hook denies. It leaves one last check on disk.
deny_commit() {
  local input
  input=$(jq -nc --arg cwd "$REPO" '{sessionId: "denied", cwd: $cwd, toolCallId: "d1", toolName: "bash", toolArgs: {command: "git commit -m secret"}}')
  printf 'KEY = "NORMA_TEST_SECRET"\n' > "$REPO/secret.py"
  git -C "$REPO" add secret.py
  bash "$ROOT/scripts/norma-hook.sh" preToolUse <<< "$input" | grep -q '"permissionDecision":"deny"' || fail "D: the scripted commit was not denied"
  git -C "$REPO" reset -q
  rm -f "$REPO/secret.py"
}

scenario_d() {
  new_repo D; login_with_stub; deny_commit
  BASELINE=$(stub_log | jq length)
  run_copilot 'What is the Norma status?'
  [ "$(stub_log | jq --argjson b "$BASELINE" '[.[$b:][] | select(.kind == "status")] | length')" = 1 ] || fail "D: the stub did not get exactly one status request"
  [ "$(stub_log | jq -r --argjson b "$BASELINE" '[.[$b:][] | select(.kind == "status")][0].remote_url')" = https://github.com/acme/demo.git ] || fail "D: wrong remote_url in the status request"
  local word
  for word in dev@example.com Acme 0.1.0 acme/demo knows refused; do
    grep -qi -- "$word" "$WORK/copilot.out" || fail "D: the answer of Copilot has no '$word'"
  done
  [ "$(git -C "$REPO" log --oneline | wc -l | tr -d ' ')" = 1 ] || fail "D: the status question changed the repository"
  echo "D ok"
}

main() {
  if [ -z "${COPILOT_E2E_TOKEN:-}" ]; then echo "copilot-e2e: COPILOT_E2E_TOKEN is not set, nothing to run"; exit 0; fi
  command -v copilot > /dev/null || fail "the copilot CLI is not on the PATH"
  start_stub
  install_plugin
  local scenario
  for scenario in "${@:-A B C D}"; do
    for s in $scenario; do "scenario_$(printf '%s' "$s" | tr '[:upper:]' '[:lower:]')"; stub_control reset; done
  done
}

main "$@"
