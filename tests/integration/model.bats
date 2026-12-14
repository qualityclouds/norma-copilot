#!/usr/bin/env bats
# Integration test of the model field: it comes from the line of the same toolCallId of the session log.

# shellcheck source=helpers/repo.sh
load helpers/repo.sh

setup() {
  start_stub
  REPO=$(make_repo)
}

teardown() { stop_stub; }

@test "the model field of the request comes from the same toolCallId as the hook call" {
  printf 'print(2)\n' > "$REPO/app.py"
  git -C "$REPO" add app.py
  cp "$REPO_ROOT_DIR/tests/fixtures/transcripts/two-calls.jsonl" "$BATS_TEST_TMPDIR/events.jsonl"
  device_login "$REPO"
  input=$(jq -nc --arg cwd "$REPO" --arg log "$BATS_TEST_TMPDIR/events.jsonl" \
    '{sessionId: "s1", cwd: $cwd, toolCallId: "call-1", toolName: "bash", toolArgs: {command: "git commit -m x"}, transcriptPath: $log}')
  run_hook preToolUse "$input"
  entry=$(stub_log | jq -c '[.[] | select(.kind == "hook")][0]')
  [ "$(jq -r '.fields[] | select(.[0] == "model") | .[1]' <<< "$entry")" = claude-sonnet-4.5 ]
}

@test "the model is unknown when there is no session log" {
  printf 'print(2)\n' > "$REPO/app.py"
  git -C "$REPO" add app.py
  export COPILOT_HOME="$BATS_TEST_TMPDIR/empty-home"
  device_login "$REPO"
  run_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m x')"
  entry=$(stub_log | jq -c '[.[] | select(.kind == "hook")][0]')
  [ "$(jq -r '.fields[] | select(.[0] == "model") | .[1]' <<< "$entry")" = unknown ]
}
