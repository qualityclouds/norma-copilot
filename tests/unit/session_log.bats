#!/usr/bin/env bats
# Unit tests of session_log.sh with the transcript fixtures.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  FIXTURES=$ROOT/tests/fixtures/transcripts
  NORMA_TMP=$BATS_TEST_TMPDIR
  # shellcheck source=../../scripts/lib/session_log.sh
  . "$ROOT/scripts/lib/session_log.sh"
}

@test "the model comes from the line of the same toolCallId, not the last one" {
  [ "$(find_model "$FIXTURES/two-calls.jsonl" call-1)" = claude-sonnet-4.5 ]
  [ "$(find_model "$FIXTURES/two-calls.jsonl" call-2)" = gpt-5 ]
}

@test "the last model is used when the call is not in the log" {
  [ "$(find_model "$FIXTURES/two-calls.jsonl" call-9)" = gpt-5 ]
}

@test "a log where every model is null gives unknown" {
  [ "$(find_model "$FIXTURES/model-null.jsonl" call-1)" = unknown ]
}

@test "a null model is skipped and the model of an earlier line is used" {
  [ "$(find_model "$FIXTURES/model-null-then-model.jsonl" call-1)" = gpt-5 ]
}

@test "a model name that is escaped inside a text is ignored" {
  [ "$(find_model "$FIXTURES/model-escaped.jsonl" '')" = real-model ]
}

@test "an empty path or a missing file gives unknown" {
  [ "$(find_model '' call-1)" = unknown ]
  [ "$(find_model "$FIXTURES/missing.jsonl" call-1)" = unknown ]
}

@test "the client is unknown: no signal tells GitHub Copilot CLI and VS Code apart" {
  [ "$(client_name)" = unknown ]
}
