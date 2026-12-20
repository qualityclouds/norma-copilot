#!/usr/bin/env bats
# skills/norma-status/SKILL.md: the shell of the agent has no COPILOT_PLUGIN_ROOT, and vally lint refuses links outside the skill folder.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SKILL="$ROOT/skills/norma-status/SKILL.md"
}

@test "the skill runs the status command on both systems" {
  grep -qF 'bash "<plugin folder>/scripts/norma-hook.sh" status' "$SKILL"
  grep -qF -- '-File "<plugin folder>\scripts\norma-hook.ps1" status' "$SKILL"
}

@test "the skill does not read COPILOT_PLUGIN_ROOT in a command" {
  [ -z "$(grep -E '\$(env:)?COPILOT_PLUGIN_ROOT|\$\{COPILOT_PLUGIN_ROOT' "$SKILL")" ]
}

@test "the skill has no markdown link outside its folder" {
  [ -z "$(grep -E '\]\((\.\./|/|[A-Za-z]:)' "$SKILL")" ]
}

@test "the skill names the five items of the status" {
  for word in account organization version repository 'last live check'; do
    grep -qi "$word" "$SKILL"
  done
}
