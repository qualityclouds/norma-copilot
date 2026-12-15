#!/usr/bin/env bash
# Records the multipart requests that the plugin sends to the hook endpoint, as samples for the server side (QSA-2918).
# It runs the real bash hook against the stub of the Norma endpoint and writes one file for each event:
# tests/contract/hook-request-samples/before-commit.multipart and agent-stop.multipart.
# A sample is the Content-Type line, an empty line, and the body exactly as sent (lines end with CRLF).
# Usage: tests/contract/record-samples.sh   (run it again when the request changes, and send the files to the server team)
set -eu

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="$ROOT/tests/contract/hook-request-samples"
WORK=$(mktemp -d)
STUB_PID=''
trap '[ -z "$STUB_PID" ] || kill "$STUB_PID" 2> /dev/null || true; rm -rf "$WORK"' EXIT

PYTHON=python3
command -v python3 > /dev/null 2>&1 && python3 -c 'import sys' > /dev/null 2>&1 || PYTHON=python
"$PYTHON" -I "$ROOT/tests/stub/norma_stub.py" 0 > "$WORK/stub.port" &
STUB_PID=$!
tries=0
while [ ! -s "$WORK/stub.port" ] && [ "$tries" -lt 50 ]; do sleep 0.2; tries=$((tries + 1)); done
PORT=$(cat "$WORK/stub.port")
export NORMA_API_BASE="http://127.0.0.1:$PORT" NORMA_ISSUER="http://127.0.0.1:$PORT/realms/test"
export XDG_CONFIG_HOME="$WORK/config" COPILOT_PLUGIN_DATA="$WORK/data" NORMA_BROWSER_LOG="$WORK/browser.log"

control() { curl -s -X POST "$NORMA_API_BASE/_stub/$1" -H 'Content-Type: application/json' -d '{}' > /dev/null; }
hook() { bash "$ROOT/scripts/norma-hook.sh" "$1" <<< "$2" > /dev/null; }

REPO="$WORK/repo"
git init -q "$REPO"
git -C "$REPO" config user.email t@example.test
git -C "$REPO" config user.name t
git -C "$REPO" remote add origin https://github.com/acme/demo.git
printf 'print(1)\n' > "$REPO/app.py"
git -C "$REPO" add app.py
git -C "$REPO" commit -q -m init
printf 'print(3)\n' > "$REPO/util.py"
git -C "$REPO" add util.py

PRE=$(jq -nc --arg cwd "$REPO" '{sessionId: "sample-session", cwd: $cwd, toolCallId: "sample-call", toolName: "bash", toolArgs: {command: "git commit -m sample"}}')
STOP=$(jq -nc --arg cwd "$REPO" '{sessionId: "sample-session", cwd: $cwd, stopHookActive: false}')

hook preToolUse "$PRE"
control approve
sleep 1.5
hook userPromptSubmitted "$(jq -nc --arg cwd "$REPO" '{sessionId: "sample-session", cwd: $cwd, prompt: "sample prompt"}')"
printf 'print(2)\nTOKEN = "sample-value"\n' > "$REPO/app.py"
hook preToolUse "$PRE"
hook agentStop "$STOP"

mkdir -p "$OUT"
for event in before-commit agent-stop; do
  curl -s "$NORMA_API_BASE/_stub/log" | jq -r --arg e "$event" '[.[] | select(.kind == "hook" and .event == $e)][-1] | .content_type' | tr -d '\r' > "$WORK/$event.type"
  [ -s "$WORK/$event.type" ] && [ "$(cat "$WORK/$event.type")" != null ] || { echo "record-samples: no $event request was recorded" >&2; exit 1; }
  { printf 'Content-Type: %s\r\n\r\n' "$(cat "$WORK/$event.type")"; curl -s "$NORMA_API_BASE/_stub/log" | jq -r --arg e "$event" '[.[] | select(.kind == "hook" and .event == $e)][-1] | .raw' | tr -d '\r\n' | base64 -d; } > "$OUT/$event.multipart"
  echo "recorded $OUT/$event.multipart"
done
