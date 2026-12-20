#!/usr/bin/env bats
# The time limits of the design checklist (item 13) for the bash hook. Each time is the median of the runs (agentStop: the first run).
#   preToolUse for a command that is not a commit: at most 0.2 s
#   userPromptSubmitted in a repository with 10000 files: at most 2 s
#   agentStop with 20 changed files (the local work, the stub answers at once): at most 3 s
#   managed install (QSA-2927): preToolUse for a command that is not a commit takes at most 50 ms more than the QSA-2921 hook
#   (median of 10 runs, same machine, same input). The stand-down path is measured in managed_policy.bats, as root.
bats_require_minimum_version 1.5.0

# shellcheck source=helpers/repo.sh
load helpers/repo.sh

setup() {
  start_stub
  REPO=$(make_repo)
}

teardown() { stop_stub; }

# hook_ms EVENT JSON: the time of one run of the hook in milliseconds, measured around the process only.
hook_ms() {
  HOOK_EVENT=$1 HOOK_INPUT=$2 python3 -I -c '
import os, subprocess, time
start = time.perf_counter()
subprocess.run(["bash", os.environ["HOOK_SCRIPT"], os.environ["HOOK_EVENT"]], input=os.environ["HOOK_INPUT"].encode(), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
print(int((time.perf_counter() - start) * 1000))
'
}

# median_ms RUNS EVENT JSON
median_ms() {
  local runs=$1 i
  for i in $(seq 1 "$runs"); do hook_ms "$2" "$3"; done | sort -n | sed -n "$(((runs + 1) / 2))p"
}

login() {
  printf 'print(3)\n' > "$REPO/util.py"
  git -C "$REPO" add util.py
  device_login "$REPO"
  run_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  git -C "$REPO" reset -q
  rm -f "$REPO/util.py"
}

@test "preToolUse for a command that is not a commit takes at most 0.2 s" {
  export HOOK_SCRIPT="$REPO_ROOT_DIR/scripts/norma-hook.sh"
  local ms
  ms=$(median_ms 5 preToolUse "$(pre_tool_input "$REPO" 'ls -la')")
  echo "median: $ms ms" >&3
  [ "$ms" -le 200 ]
}

# baseline_copy: the scripts of the QSA-2921 commit (or NORMA_BASELINE_REF) in a folder, the path in BASELINE. Skips when the history lacks it.
baseline_copy() {
  local ref=${NORMA_BASELINE_REF:-cb2dda6}
  git -C "$REPO_ROOT_DIR" cat-file -e "$ref^{commit}" 2> /dev/null || skip "the history has no QSA-2921 commit"
  BASELINE=$BATS_TEST_TMPDIR/baseline
  mkdir -p "$BASELINE"
  git -C "$REPO_ROOT_DIR" archive "$ref" scripts config plugin.json | tar -x -C "$BASELINE"
}

@test "preToolUse for a command that is not a commit takes at most 50 ms more than the QSA-2921 hook" {
  baseline_copy
  local input before after
  input=$(pre_tool_input "$REPO" 'ls -la')
  before=$(HOOK_SCRIPT="$BASELINE/scripts/norma-hook.sh" median_ms 10 preToolUse "$input")
  after=$(HOOK_SCRIPT="$REPO_ROOT_DIR/scripts/norma-hook.sh" median_ms 10 preToolUse "$input")
  echo "baseline: $before ms, now: $after ms" >&3
  [ "$after" -le $((before + 50)) ]
}

@test "userPromptSubmitted in a repository with 10000 files takes at most 2 s" {
  export HOOK_SCRIPT="$REPO_ROOT_DIR/scripts/norma-hook.sh"
  mkdir -p "$REPO/big"
  python3 -I -c '
import os, sys
root = sys.argv[1]
for n in range(10000):
    folder = os.path.join(root, "big", "d%02d" % (n % 100))
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, "f%05d.py" % n), "w") as handle:
        handle.write("value = %d\n" % n)
' "$REPO"
  git -C "$REPO" add -A
  git -C "$REPO" commit -q -m big
  [ "$(git -C "$REPO" ls-files | wc -l | tr -d ' ')" -ge 10000 ]
  login
  printf 'value = 1\n' > "$REPO/big/d00/f00000.py"
  local ms
  ms=$(median_ms 3 userPromptSubmitted "$(jq -nc --arg cwd "$REPO" '{sessionId: "s1", cwd: $cwd, prompt: "p"}')")
  echo "median: $ms ms" >&3
  [ "$ms" -le 2000 ]
}

@test "agentStop with 20 changed files takes at most 3 s" {
  export HOOK_SCRIPT="$REPO_ROOT_DIR/scripts/norma-hook.sh"
  local i ms
  for i in $(seq 1 20); do printf 'value = 0\n' > "$REPO/file$i.py"; done
  git -C "$REPO" add -A
  git -C "$REPO" commit -q -m files
  login
  run_hook userPromptSubmitted "$(jq -nc --arg cwd "$REPO" '{sessionId: "s1", cwd: $cwd, prompt: "p"}')"
  for i in $(seq 1 20); do printf 'value = %s\n' "$i" > "$REPO/file$i.py"; done
  ms=$(median_ms 1 agentStop "$(jq -nc --arg cwd "$REPO" '{sessionId: "s1", cwd: $cwd, stopHookActive: false}')")
  echo "median: $ms ms" >&3
  [ "$ms" -le 3000 ]
  [ "$(stub_log | jq '[.[] | select(.kind == "hook" and .event == "agent-stop")] | length')" -ge 1 ]
}

# fake_git MODE: puts a git first on the PATH. MODE all: it hangs for 120 s at every call.
# MODE stdin: it hangs at hash-object and never reads its stdin; the other calls go to the real git.
fake_git() {
  local real
  real=$(command -v git)
  mkdir -p "$BATS_TEST_TMPDIR/fakebin"
  printf '#!/bin/sh\n' > "$BATS_TEST_TMPDIR/fakebin/git"
  if [ "$1" = all ]; then
    printf 'exec sleep 120\n' >> "$BATS_TEST_TMPDIR/fakebin/git"
  else
    printf 'case "$*" in *hash-object*) exec sleep 120 ;; esac\nexec %s "$@"\n' "$real" >> "$BATS_TEST_TMPDIR/fakebin/git"
  fi
  chmod +x "$BATS_TEST_TMPDIR/fakebin/git"
  export PATH="$BATS_TEST_TMPDIR/fakebin:$PATH"
}

# elapsed_hook EVENT JSON: runs the hook and sets ELAPSED to the seconds it took; the output is in $output.
elapsed_hook() {
  local start end
  start=$(date +%s)
  run_hook "$1" "$2"
  end=$(date +%s)
  ELAPSED=$((end - start))
}

assert_hung_git_answer() {
  [ "$status" -eq 0 ]
  [ "$ELAPSED" -lt 55 ]
  [[ $output == *'{"type":"progress"'* ]]
  [[ $output == *'not available'* ]]
  [ "$(printf '%s\n' "$output" | tail -n 1)" = '{}' ]
}

@test "a git that hangs gives the not available text and {} at the end of the turn before 60 s" {
  fake_git all
  elapsed_hook agentStop "$(jq -nc --arg cwd "$REPO" '{sessionId: "s1", cwd: $cwd, stopHookActive: false}')"
  echo "agentStop with a hung git: $ELAPSED s" >&3
  assert_hung_git_answer
}

@test "the same with the watchdog in place of timeout (the macOS path)" {
  export NORMA_FORCE_WATCHDOG=1
  fake_git all
  elapsed_hook agentStop "$(jq -nc --arg cwd "$REPO" '{sessionId: "s1", cwd: $cwd, stopHookActive: false}')"
  echo "agentStop with a hung git, watchdog: $ELAPSED s" >&3
  assert_hung_git_answer
}

@test "a git that never reads its stdin does not hold userPromptSubmitted past its limit (10000 paths)" {
  export NORMA_FORCE_WATCHDOG=1
  mkdir -p "$REPO/big"
  python3 -I -c '
import os, sys
for n in range(10000):
    folder = os.path.join(sys.argv[1], "big", "d%02d" % (n % 100))
    os.makedirs(folder, exist_ok=True)
    open(os.path.join(folder, "f%05d.py" % n), "w").write("value = %d\n" % n)
' "$REPO"
  git -C "$REPO" add -A
  git -C "$REPO" commit -q -m big
  login
  # Every file is dirty, so the paths that go to hash-object are far above the size of a pipe.
  find "$REPO/big" -name '*.py' -exec sh -c 'for f; do echo changed >> "$f"; done' sh {} +
  fake_git stdin
  elapsed_hook userPromptSubmitted "$(jq -nc --arg cwd "$REPO" '{sessionId: "s1", cwd: $cwd, prompt: "p"}')"
  echo "userPromptSubmitted with a git that ignores stdin: $ELAPSED s" >&3
  [ "$status" -eq 0 ]
  [ "$ELAPSED" -lt 55 ]
  [ "$(printf '%s\n' "$output" | tail -n 1)" = '{}' ]
}
