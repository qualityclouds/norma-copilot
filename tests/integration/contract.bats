#!/usr/bin/env bats
# The recorded requests of tests/contract/hook-request-samples (for the server side, QSA-2918) and the requests
# that the plugin sends now: the same parts in the same order, and the stub reads the samples like a real request.
bats_require_minimum_version 1.5.0

# shellcheck source=helpers/repo.sh
load helpers/repo.sh

SAMPLES="$BATS_TEST_DIRNAME/../contract/hook-request-samples"

setup() {
  start_stub
  REPO=$(make_repo)
  printf 'print(3)\n' > "$REPO/util.py"
  git -C "$REPO" add util.py
  device_login "$REPO"
  run_hook userPromptSubmitted "$(jq -nc --arg cwd "$REPO" '{sessionId: "sample-session", cwd: $cwd, prompt: "p"}')"
  printf 'print(2)\n' > "$REPO/app.py"
  run_hook preToolUse "$(pre_tool_input "$REPO" 'git commit -m sample')"
  run_hook agentStop "$(jq -nc --arg cwd "$REPO" '{sessionId: "sample-session", cwd: $cwd, stopHookActive: false}')"
}

teardown() { stop_stub; }

# sent_parts EVENT: the names of the parts of the last request of the stub for that event, one for each line.
sent_parts() { stub_log | jq -r --arg e "$1" '[.[] | select(.kind == "hook" and .event == $e)][-1].parts[] | "\(.name) \(.filename // "-")"'; }

# sample_body FILE: the body of a sample (after the Content-Type line and the empty line).
sample_body() { tail -c +"$(($(head -n 1 "$1" | wc -c) + 3))" "$1"; }

sample_type() { head -n 1 "$1" | tr -d '\r' | sed 's/^Content-Type: //'; }

# replay FILE EVENT: posts a sample to the stub like the plugin does and prints the parts that the stub read.
replay() {
  local token
  token=$(stub_log | jq -r '[.[] | select(.kind == "hook")][-1].token')
  sample_body "$1" > "$BATS_TEST_TMPDIR/body"
  curl -s -o /dev/null -w '%{http_code}' -X POST "$NORMA_API_BASE/api/v1/plugin/copilot/hooks/$2" \
    -H "Authorization: Bearer $token" -H "Content-Type: $(sample_type "$1")" --data-binary "@$BATS_TEST_TMPDIR/body" > "$BATS_TEST_TMPDIR/status"
  [ "$(cat "$BATS_TEST_TMPDIR/status")" = 200 ]
  sent_parts "$2"
}

@test "the samples exist and are multipart requests with CRLF line ends" {
  for event in before-commit agent-stop; do
    [ -s "$SAMPLES/$event.multipart" ]
    [[ $(sample_type "$SAMPLES/$event.multipart") == multipart/form-data\;\ boundary=* ]]
    [ "$(head -n 1 "$SAMPLES/$event.multipart" | tail -c 2 | od -An -c | tr -d ' ')" = '\r\n' ]
  done
}

@test "the before-commit sample has the call id and the remote, the agent-stop sample has the turn id and the client" {
  grep -aq 'name="tool_call_id"' "$SAMPLES/before-commit.multipart"
  grep -aq 'name="turn_id"' "$SAMPLES/agent-stop.multipart"
  grep -aq 'name="client"' "$SAMPLES/agent-stop.multipart"
  grep -aq 'name="remote_url"' "$SAMPLES/before-commit.multipart"
}

@test "the plugin sends the same parts in the same order as the before-commit sample" {
  grep -ao 'name="[a-z_]*"\(; filename="[a-z0-9]*"\)\?' "$SAMPLES/before-commit.multipart" | sed 's/name="\([a-z_]*\)"; filename="[a-z0-9]*"/\1 f/; s/name="\([a-z_]*\)"/\1 -/' | sed 's/ f$/ FILE/' > "$BATS_TEST_TMPDIR/sample"
  sent_parts before-commit | sed 's/ f[0-9]*$/ FILE/' > "$BATS_TEST_TMPDIR/now"
  diff "$BATS_TEST_TMPDIR/sample" "$BATS_TEST_TMPDIR/now"
}

@test "the plugin sends the same parts in the same order as the agent-stop sample" {
  grep -ao 'name="[a-z_]*"\(; filename="[a-z0-9]*"\)\?' "$SAMPLES/agent-stop.multipart" | sed 's/name="\([a-z_]*\)"; filename="[a-z0-9]*"/\1 f/; s/name="\([a-z_]*\)"/\1 -/' | sed 's/ f$/ FILE/' > "$BATS_TEST_TMPDIR/sample"
  sent_parts agent-stop | sed 's/ f[0-9]*$/ FILE/' > "$BATS_TEST_TMPDIR/now"
  diff "$BATS_TEST_TMPDIR/sample" "$BATS_TEST_TMPDIR/now"
}

@test "the stub reads each sample as a request with the same parts that the plugin sends" {
  for event in before-commit agent-stop; do
    sent_parts "$event" > "$BATS_TEST_TMPDIR/original"
    replay "$SAMPLES/$event.multipart" "$event" > "$BATS_TEST_TMPDIR/replayed"
    diff "$BATS_TEST_TMPDIR/original" "$BATS_TEST_TMPDIR/replayed"
  done
}

@test "the client field is unknown in the samples and in what the plugin sends" {
  for event in before-commit agent-stop; do
    grep -aA2 'name="client"' "$SAMPLES/$event.multipart" | grep -aq '^unknown'
    [ "$(stub_log | jq -r --arg e "$event" '[.[] | select(.kind == "hook" and .event == $e)][-1].fields[] | select(.[0] == "client") | .[1]')" = unknown ]
  done
}

@test "the stub serves the recorded status samples byte for byte, chosen by the remote_url query" {
  local sample remote
  for sample in 'linked https://github.com/acme/demo.git' 'not-in-norma https://github.com/acme/other.git' 'no-remote '; do
    remote=${sample#* }
    curl -s -G --data-urlencode "remote_url=$remote" -H "Authorization: Bearer $(stub_log | jq -r '[.[] | select(.token != null)][-1].token')" \
      "$NORMA_API_BASE/api/v1/plugin/copilot/status" > "$BATS_TEST_TMPDIR/answer.json"
    cmp "$BATS_TEST_TMPDIR/answer.json" "$BATS_TEST_DIRNAME/../contract/status-response-samples/${sample%% *}.json"
  done
}
