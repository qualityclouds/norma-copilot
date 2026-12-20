#!/usr/bin/env bats
# Tests of installers/policy/build-policy-file.sh and installers/runtime-files.sh.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  BUILD=$ROOT/installers/policy/build-policy-file.sh
  OUT=$BATS_TEST_TMPDIR/norma.json
  bash "$BUILD" > "$OUT"
}

@test "every command of the policy file runs the installed copy with the policy argument" {
  [ "$(jq '[.hooks[][] | select(.bash | test("^/bin/bash \"/Library/Application Support/Norma/copilot/scripts/norma-hook.sh\" [A-Za-z]+ policy$"))] | length' "$OUT")" = 4 ]
  [ "$(jq '[.hooks[][] | select(.powershell | test("& .C:.ProgramData.Norma.copilot.scripts.norma-hook.ps1. [A-Za-z]+ policy }"))] | length' "$OUT")" = 4 ]
}

@test "the policy file has the same events, timeouts and matcher as hooks.json" {
  run jq -n --slurpfile a "$OUT" --slurpfile b "$ROOT/com.github.copilot/hooks/hooks.json" \
    '[$a[0].hooks, $b[0].hooks] | map(with_entries(.value |= map({type, timeoutSec, matcher}))) | .[0] == .[1]'
  [ "$output" = true ]
}

@test "the Windows command uses the absolute Windows PowerShell and keeps the PSSecurityException wrapper" {
  run jq -r '.hooks.preToolUse[0].powershell' "$OUT"
  [[ $output == 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "try { & '* ]]
  [[ $output == *"} catch [System.Management.Automation.PSSecurityException] { ([ordered]@{type='progress';message='Norma: the PowerShell policy of this machine blocks the Norma hooks. Code is not checked.'} | ConvertTo-Json -Compress); '{}' }; exit 0\""* ]]
}

@test "the policy file has no carriage return and no plugin variable" {
  [ "$(tr -cd '\r' < "$OUT" | wc -c)" -eq 0 ]
  ! grep -q 'COPILOT_PLUGIN_ROOT' "$OUT"
}

@test "a second build gives the same bytes" {
  bash "$BUILD" > "$BATS_TEST_TMPDIR/again.json"
  cmp "$OUT" "$BATS_TEST_TMPDIR/again.json"
}

@test "the build fails when a command does not hold the text to replace" {
  jq '.hooks.agentStop[0].powershell = "powershell -NoProfile -File x.ps1 agentStop"' "$ROOT/com.github.copilot/hooks/hooks.json" > "$BATS_TEST_TMPDIR/bad.json"
  run bash "$BUILD" "$BATS_TEST_TMPDIR/bad.json"
  [ "$status" -ne 0 ]
}

@test "the runtime list holds the entry scripts, the libraries and the config, and every file exists" {
  run bash "$ROOT/installers/runtime-files.sh"
  [ "$status" -eq 0 ]
  [[ $output == *$'plugin.json\nconfig/norma.json\nscripts/norma-hook.ps1\nscripts/norma-hook.sh\n'* ]]
  [[ $output == *scripts/lib/ManagedPolicy.ps1* && $output == *scripts/lib/managed_policy.sh* ]]
  while IFS= read -r file; do [ -f "$ROOT/$file" ]; done <<< "$output"
}
