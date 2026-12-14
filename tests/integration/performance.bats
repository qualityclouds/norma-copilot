#!/usr/bin/env bats
# The time limits of the design checklist (item 13) for the bash hook. Each time is the median of the runs (agentStop: the first run).
#   preToolUse for a command that is not a commit: at most 0.2 s
#   userPromptSubmitted in a repository with 10000 files: at most 2 s
#   agentStop with 20 changed files (the local work, the stub answers at once): at most 3 s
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
