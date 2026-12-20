#!/usr/bin/env bats
# Tests of installers/policy/build-policy-file.sh and installers/runtime-files.sh.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  BUILD=$ROOT/installers/policy/build-policy-file.sh
  HOOKS=$ROOT/com.github.copilot/hooks/hooks.json
  WIN=$BATS_TEST_TMPDIR/windows.json
  MAC=$BATS_TEST_TMPDIR/macos.json
  bash "$BUILD" windows "$WIN"
  bash "$BUILD" macos "$MAC"
}

@test "every command of the macOS file runs the installed copy with the policy argument" {
  [ "$(jq '[.hooks[][] | select(.bash | test("^/bin/bash \"/Library/Application Support/Norma/copilot/scripts/norma-hook.sh\" [A-Za-z]+ policy$"))] | length' "$MAC")" = 4 ]
}

@test "every command of the Windows file runs the installed copy with the policy argument" {
  [ "$(jq '[.hooks[][] | select(.powershell | test("& .C:.ProgramData.Norma.copilot.scripts.norma-hook.ps1. [A-Za-z]+ policy }"))] | length' "$WIN")" = 4 ]
}

@test "the Windows file has only powershell fields and the macOS file only bash fields" {
  [ "$(jq '[.hooks[][] | select(has("bash"))] | length' "$WIN")" = 0 ]
  [ "$(jq '[.hooks[][] | select(has("powershell"))] | length' "$WIN")" = 4 ]
  [ "$(jq '[.hooks[][] | select(has("powershell"))] | length' "$MAC")" = 0 ]
  [ "$(jq '[.hooks[][] | select(has("bash"))] | length' "$MAC")" = 4 ]
}

@test "each file has the same events, timeouts and matcher as hooks.json" {
  for file in "$WIN" "$MAC"; do
    run jq -n --slurpfile a "$file" --slurpfile b "$HOOKS" \
      '[$a[0].hooks, $b[0].hooks] | map(with_entries(.value |= map({type, timeoutSec, matcher}))) | .[0] == .[1]'
    [ "$output" = true ]
  done
}

@test "the Windows command uses the absolute Windows PowerShell and the wrapper catch text of the plugin" {
  run jq -r '.hooks.preToolUse[0].powershell' "$WIN"
  [[ $output == 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "try { & '* ]]
  local catch_text
  catch_text=$(jq -r '.hooks.preToolUse[0].powershell | capture("(?<c>\\} catch .*)$").c' "$HOOKS")
  [[ $catch_text == '} catch [System.Management.Automation.PSSecurityException]'* ]]
  [[ $output == *"$catch_text" ]]
}

@test "no file has a carriage return, a byte order mark or the plugin variable, and the first byte is a brace" {
  for file in "$WIN" "$MAC"; do
    [ "$(tr -cd '\r' < "$file" | wc -c)" -eq 0 ]
    [ "$(od -An -tx1 -N1 "$file" | tr -d ' ')" = 7b ]
    [ "$(od -An -tx1 -N3 "$file" | tr -d ' ')" != efbbbf ]
    ! grep -q 'COPILOT_PLUGIN_ROOT' "$file"
    jq -e . "$file" > /dev/null
  done
}

@test "a second build gives the same bytes" {
  bash "$BUILD" windows "$BATS_TEST_TMPDIR/again-w.json"
  bash "$BUILD" macos "$BATS_TEST_TMPDIR/again-m.json"
  cmp "$WIN" "$BATS_TEST_TMPDIR/again-w.json"
  cmp "$MAC" "$BATS_TEST_TMPDIR/again-m.json"
}

@test "the build fails when a command does not hold the text to replace, for both targets" {
  jq '.hooks.agentStop[0].powershell = "powershell -NoProfile -File x.ps1 agentStop" | .hooks.agentStop[0].bash = "bash x.sh agentStop"' "$HOOKS" > "$BATS_TEST_TMPDIR/bad.json"
  for target in windows macos; do
    run bash "$BUILD" "$target" "$BATS_TEST_TMPDIR/bad-$target.json" "$BATS_TEST_TMPDIR/bad.json"
    [ "$status" -ne 0 ]
  done
}

@test "the build fails when a text to replace appears twice in a command" {
  jq '.hooks.agentStop[0].bash += " ; " + .hooks.agentStop[0].bash | .hooks.agentStop[0].powershell += " ; " + .hooks.agentStop[0].powershell' "$HOOKS" > "$BATS_TEST_TMPDIR/twice.json"
  for target in windows macos; do
    run bash "$BUILD" "$target" "$BATS_TEST_TMPDIR/twice-$target.json" "$BATS_TEST_TMPDIR/twice.json"
    [ "$status" -ne 0 ]
  done
}

@test "the build rejects an unknown target" {
  run bash "$BUILD" linux "$BATS_TEST_TMPDIR/x.json"
  [ "$status" -ne 0 ]
}

@test "run_runtime_files gives exactly the expected roots and no test, workflow, installer or doc file" {
  run bash "$ROOT/installers/runtime-files.sh"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -vcE '^(scripts/.+|config/norma\.json|plugin\.json|LICENSE)$')" = 0 ]
  [[ $output != *tests/* && $output != *.github/* && $output != *installers/* && $output != *docs/* ]]
  [[ $output == *$'LICENSE\n'* && $output == *config/norma.json* && $output == *plugin.json* ]]
  [ "$output" = "$( (git -C "$ROOT" ls-files scripts; printf '%s\n' config/norma.json plugin.json LICENSE) | LC_ALL=C sort)" ]
  while IFS= read -r file; do [ -f "$ROOT/$file" ]; done <<< "$output"
}
