#!/usr/bin/env bash
# Builds the policy hook file norma.json of the managed install from the hooks.json of the plugin.
# Usage: build-policy-file.sh [HOOKS_JSON]   (the file goes to the standard output)
# Each command of the plugin is changed to run the installed copy with the extra argument "policy":
#   bash       /bin/bash "/Library/Application Support/Norma/copilot/scripts/norma-hook.sh" <event> policy
#   powershell C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe ... 'C:\ProgramData\Norma\copilot\scripts\norma-hook.ps1' <event> policy
# The build fails when a command does not hold the text that it must replace. jq runs in binary mode, so that Windows
# never adds a carriage return (0x0D) to the file.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOOKS=${1:-$ROOT/com.github.copilot/hooks/hooks.json}

# shellcheck disable=SC2016
PLUGIN_PS_TOKEN="(Join-Path ([Environment]::GetEnvironmentVariable('COPILOT_PLUGIN_ROOT')) 'scripts\\norma-hook.ps1')"
# shellcheck disable=SC2016
PLUGIN_BASH_TOKEN='bash "$COPILOT_PLUGIN_ROOT/scripts/norma-hook.sh"'
INSTALLED_PS="'C:\\ProgramData\\Norma\\copilot\\scripts\\norma-hook.ps1'"
INSTALLED_BASH='/bin/bash "/Library/Application Support/Norma/copilot/scripts/norma-hook.sh"'
PLUGIN_PS_EXE='powershell -NoProfile'
INSTALLED_PS_EXE='C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile'

jq --binary \
  --arg psToken "$PLUGIN_PS_TOKEN" --arg bashToken "$PLUGIN_BASH_TOKEN" \
  --arg psInstalled "$INSTALLED_PS" --arg bashInstalled "$INSTALLED_BASH" \
  --arg psExe "$PLUGIN_PS_EXE" --arg psExeInstalled "$INSTALLED_PS_EXE" '
  def swap($from; $to): if contains($from) then (split($from) | join($to)) else error("missing in the hook command: " + $from) end;
  .hooks |= with_entries(
    .key as $event
    | .value |= map(
        .bash |= swap($bashToken + " " + $event; $bashInstalled + " " + $event + " policy")
        | .powershell |= (swap($psToken + " " + $event; $psInstalled + " " + $event + " policy") | swap($psExe; $psExeInstalled))))
' "$HOOKS"
