#!/usr/bin/env bats
# Unit tests of hook_input.sh with the hook input fixtures of Copilot CLI (camelCase) and VS Code (snake_case).
bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  FIXTURES=$ROOT/tests/fixtures/hook-input
  # shellcheck source=../../scripts/lib/json.sh
  . "$ROOT/scripts/lib/json.sh"
  # shellcheck source=../../scripts/lib/hook_input.sh
  . "$ROOT/scripts/lib/hook_input.sh"
}

@test "hook_field reads the camelCase name and the snake_case name" {
  [ "$(hook_field "$(cat "$FIXTURES/copilot-cli/pre-tool-use-object.json")" sessionId session_id)" = s1 ]
  [ "$(hook_field "$(cat "$FIXTURES/vscode/pre-tool-use.json")" sessionId session_id)" = s2 ]
  [ "$(hook_field "$(cat "$FIXTURES/vscode/pre-tool-use.json")" toolCallId tool_use_id)" = call-3 ]
}

@test "a transcriptPath that is null and a missing stopHookActive give empty values" {
  json=$(cat "$FIXTURES/copilot-cli/agent-stop-old-shape.json")
  [ -z "$(hook_field "$json" transcriptPath transcript_path)" ]
  [ "$(json_get_bool stopHookActive "$json")" != true ]
  [ "$(json_get_bool stop_hook_active "$json")" != true ]
}

@test "stop_hook_active of VS Code is true" {
  [ "$(json_get_bool stop_hook_active "$(cat "$FIXTURES/vscode/agent-stop.json")")" = true ]
}

@test "hook_tool_command reads toolArgs as an object" {
  [ "$(hook_tool_command "$(cat "$FIXTURES/copilot-cli/pre-tool-use-object.json")")" = 'git commit -m x' ]
}

@test "hook_tool_command reads toolArgs as a JSON string" {
  [ "$(hook_tool_command "$(cat "$FIXTURES/copilot-cli/pre-tool-use-string-args.json")")" = 'git commit -m "a b"' ]
}

@test "hook_tool_command reads tool_input of VS Code" {
  [ "$(hook_tool_command "$(cat "$FIXTURES/vscode/pre-tool-use.json")")" = 'git commit -m x' ]
}

@test "hook_tool_command is empty when there are no tool arguments" {
  [ -z "$(hook_tool_command "$(cat "$FIXTURES/copilot-cli/agent-stop-old-shape.json")")" ]
}

@test "is_refused_tool matches the Norma MCP tools by their suffix only" {
  is_refused_tool norma-live_check
  is_refused_tool x-register_applied_actions
  run ! is_refused_tool bash
  run ! is_refused_tool ''
}
