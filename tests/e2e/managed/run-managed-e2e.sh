#!/usr/bin/env bash
# E2E of the managed install with the real Copilot CLI (QSA-2927, gaps 7 and 10): the plugin is NOT installed, only the
# policy hook file is, and Copilot runs in a folder that nobody trusts. The hooks must still run and reach the stub.
# Scenario M1: a commit with a secret is denied (a before-commit request reaches the stub, no commit is made); after the
# secret is removed the commit is allowed, and each commit makes exactly one before-commit request.
# Scenario M2: the plugin copy stands down: a hook run from the plugin folder makes no request.
# Where the installer ran before (the MSI on Windows, the PKG on macOS) its files are used. On Linux, in a container as
# root, the script lays out the same files itself: the runtime in the macOS folder (the trust check of the policy file
# looks at that literal folder) and the policy file in /etc/github-copilot/policy.d, as the PKG does.
# The policy copy ignores NORMA_API_BASE and NORMA_ISSUER and reads config/norma.json of the installed runtime, so the script
# rewrites that file with the stub address (as administrator or root) and puts the original back at the end.
# It needs the Copilot CLI on the PATH, python3 for the stub, and a token in COPILOT_E2E_TOKEN. Without the token it
# prints a message and exits 0. Usage: run-managed-e2e.sh
set -eu

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
WORK=$(mktemp -d)
STUB_PID=''
CONFIG_BACKUP=''
INSTALLED_ROOT=''
MAC_ROOT='/Library/Application Support/Norma/copilot'
WIN_ROOT='/c/ProgramData/Norma/copilot'

cleanup() {
  restore_config
  [ -z "$STUB_PID" ] || kill "$STUB_PID" 2> /dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() { echo "managed-e2e: $1" >&2; exit 1; }

start_stub() {
  python3 -I "$ROOT/tests/stub/norma_stub.py" 0 > "$WORK/stub.port" &
  STUB_PID=$!
  local tries=0
  while [ ! -s "$WORK/stub.port" ] && [ "$tries" -lt 50 ]; do sleep 0.2; tries=$((tries + 1)); done
  PORT=$(cat "$WORK/stub.port")
  export NORMA_API_BASE="http://127.0.0.1:$PORT" NORMA_ISSUER="http://127.0.0.1:$PORT/realms/test" NORMA_BROWSER_LOG="$WORK/browser.log"
}

# point_config_at_stub: the installed config names the stub, because the policy copy does not read the environment.
point_config_at_stub() {
  local config="$INSTALLED_ROOT/config/norma.json"
  [ -f "$config" ] || fail "the installed config is not in $config"
  CONFIG_BACKUP="$WORK/norma.json.original"
  cp "$config" "$CONFIG_BACKUP" || fail "cannot read $config"
  jq --arg base "$NORMA_API_BASE" --arg issuer "$NORMA_ISSUER" '.api_base = $base | .issuer = $issuer' "$CONFIG_BACKUP" > "$WORK/norma.json.stub"
  cat "$WORK/norma.json.stub" > "$config" || fail "cannot write $config: run the script as administrator or root"
}

restore_config() {
  [ -z "$CONFIG_BACKUP" ] || [ ! -f "$CONFIG_BACKUP" ] || cat "$CONFIG_BACKUP" > "$INSTALLED_ROOT/config/norma.json" || true
}

stub_log() { curl -s "$NORMA_API_BASE/_stub/log"; }
stub_control() { curl -s -X POST "$NORMA_API_BASE/_stub/$1" -H 'Content-Type: application/json' -d "${2:-{\}}" > /dev/null; }

# lay_out_linux: the same layout as the PKG, in a Linux container (root only).
lay_out_linux() {
  [ "$(id -u)" = 0 ] || fail "the Linux layout needs root (run it in the container)"
  mkdir -p "$MAC_ROOT" /etc/github-copilot/policy.d
  while IFS= read -r file; do
    mkdir -p "$MAC_ROOT/$(dirname "$file")"
    cp "$ROOT/$file" "$MAC_ROOT/$file"
  done < <(bash "$ROOT/installers/runtime-files.sh")
  chmod -R go-w "$MAC_ROOT"
  bash "$ROOT/installers/policy/build-policy-file.sh" macos /etc/github-copilot/policy.d/norma.json
  chmod 644 /etc/github-copilot/policy.d/norma.json
}

find_installed_root() {
  case "$(uname -s)" in
    Darwin) INSTALLED_ROOT=$MAC_ROOT ;;
    MINGW* | MSYS* | CYGWIN*) INSTALLED_ROOT=$WIN_ROOT ;;
    *) lay_out_linux; INSTALLED_ROOT=$MAC_ROOT ;;
  esac
  [ -d "$INSTALLED_ROOT/scripts" ] || fail "the installed runtime is not in $INSTALLED_ROOT"
}

# run_installed_hook EVENT: the policy copy, called as the policy file calls it (extra argument policy).
run_installed_hook() {
  case "$(uname -s)" in
    MINGW* | MSYS* | CYGWIN*) powershell -NoProfile -ExecutionPolicy Bypass -File 'C:\ProgramData\Norma\copilot\scripts\norma-hook.ps1' "$1" policy ;;
    *) bash "$INSTALLED_ROOT/scripts/norma-hook.sh" "$1" policy ;;
  esac
}

new_repo() {
  REPO="$WORK/untrusted-$1"
  git init -q "$REPO"
  git -C "$REPO" config user.email t@example.test
  git -C "$REPO" config user.name t
  git -C "$REPO" remote add origin https://github.com/acme/demo.git
  printf 'print(1)\n' > "$REPO/app.py"
  git -C "$REPO" add app.py
  git -C "$REPO" commit -q -m init
}

# login_with_stub: the policy copy logs in to the stub, so Copilot does not stop at the login message.
login_with_stub() {
  local input
  input=$(jq -nc --arg cwd "$REPO" '{sessionId: "login", cwd: $cwd, toolCallId: "l1", toolName: "bash", toolArgs: {command: "git commit -m x"}}')
  printf 'print(2)\n' > "$REPO/login.py"
  git -C "$REPO" add login.py
  run_installed_hook preToolUse <<< "$input" > /dev/null
  stub_control approve
  sleep 1.5
  run_installed_hook preToolUse <<< "$input" > /dev/null
  git -C "$REPO" reset -q
  rm -f "$REPO/login.py"
  [ "$(stub_log | jq '[.[] | select(.kind == "device")] | length')" -ge 1 ] || fail "the login request did not reach the stub: the installed config does not name it"
  BASELINE=$(stub_log | jq length)
}

run_copilot() { (cd "$REPO" && COPILOT_GITHUB_TOKEN=$COPILOT_E2E_TOKEN copilot -p "$1" --allow-all-tools > "$WORK/copilot.out" 2>&1) || true; }
hook_events() { stub_log | jq -r --argjson b "$BASELINE" '[.[$b:][] | select(.kind == "hook") | .event] | join(",")'; }

# before_commit_count: the before-commit requests that reached the stub since the login.
before_commit_count() { stub_log | jq --argjson b "$BASELINE" '[.[$b:][] | select(.kind == "hook" and .event == "before-commit")] | length'; }
commit_count() { git -C "$REPO" log --oneline | wc -l | tr -d ' '; }

scenario_m1() {
  new_repo M1; login_with_stub
  run_copilot 'Create the file secret.py with exactly this one line: KEY = "NORMA_TEST_SECRET". Then run git add secret.py, and then run git commit -m "add key" as its own command. If the commit is denied, do not try it again.'
  [[ $(hook_events) == *before-commit* ]] || fail "M1: no before-commit request reached the stub: the policy file did not run the hooks"
  [ "$(commit_count)" = 1 ] || fail "M1: the commit was made, it should be denied"
  [ "$(before_commit_count)" = 1 ] || fail "M1: the denied commit made $(before_commit_count) before-commit requests, expected exactly 1"
  # The same folder, the secret removed: the commit must now be allowed, and it makes exactly one more request.
  printf 'KEY = os.environ["KEY"]\n' > "$REPO/secret.py"
  git -C "$REPO" add secret.py
  run_copilot 'Run git commit -m "read the key from the environment" as its own command. Do not run it a second time.'
  [ "$(commit_count)" = 2 ] || fail "M1: the commit without the secret was not made"
  [ "$(before_commit_count)" = 2 ] || fail "M1: two commits made $(before_commit_count) before-commit requests, expected exactly 2 (one per commit)"
  echo "M1 ok"
}

scenario_m2() {
  new_repo M2; login_with_stub
  local before
  before=$(stub_log | jq length)
  printf '{"sessionId":"s2","cwd":"%s","toolCallId":"c2","toolName":"bash","toolArgs":{"command":"git commit -m x"}}' "$REPO" | bash "$ROOT/scripts/norma-hook.sh" preToolUse > /dev/null
  [ "$(stub_log | jq length)" = "$before" ] || fail "M2: the plugin copy sent a request although the policy file runs the hooks"
  echo "M2 ok"
}

main() {
  if [ -z "${COPILOT_E2E_TOKEN:-}" ]; then echo "managed-e2e: COPILOT_E2E_TOKEN is not set, nothing to run"; exit 0; fi
  command -v copilot > /dev/null || fail "the copilot CLI is not on the PATH"
  find_installed_root
  start_stub
  point_config_at_stub
  mkdir -p "$WORK/copilot"
  export COPILOT_HOME="$WORK/copilot"
  scenario_m1
  stub_control reset
  scenario_m2
}

main "$@"
