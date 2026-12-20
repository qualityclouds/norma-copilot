#!/usr/bin/env bash
# Builds the policy hook file norma.json of the managed install from the hooks.json of the plugin.
# Usage: build-policy-file.sh TARGET OUT [HOOKS_JSON]   (TARGET is windows or macos; OUT is the file to write)
# The file keeps only the shell field of the target: "powershell" for windows, "bash" for macos.
# Each command of the plugin is changed to run the installed copy with the extra argument "policy":
#   bash       /bin/bash "/Library/Application Support/Norma/copilot/scripts/norma-hook.sh" <event> policy
#   powershell C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe ... 'C:\ProgramData\Norma\copilot\scripts\norma-hook.ps1' <event> policy
# Each text is replaced exactly once; the build fails when it is missing or appears twice. jq runs in binary mode (-b; the long name --binary exists only in the Windows build), so that Windows
# never adds a carriage return (0x0D) to the file.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TARGET=${1:?usage: build-policy-file.sh windows|macos OUT [HOOKS_JSON]}
OUT=${2:?usage: build-policy-file.sh windows|macos OUT [HOOKS_JSON]}
HOOKS=${3:-$ROOT/com.github.copilot/hooks/hooks.json}
case "$TARGET" in
  windows) DROP=bash ;;
  macos) DROP=powershell ;;
  *) echo "build-policy-file.sh: TARGET must be windows or macos, not $TARGET" >&2; exit 2 ;;
esac

# shellcheck disable=SC2016
PLUGIN_PS_TOKEN="(Join-Path ([Environment]::GetEnvironmentVariable('COPILOT_PLUGIN_ROOT')) 'scripts\\norma-hook.ps1')"
# shellcheck disable=SC2016
PLUGIN_BASH_TOKEN='bash "$COPILOT_PLUGIN_ROOT/scripts/norma-hook.sh"'
INSTALLED_PS="'C:\\ProgramData\\Norma\\copilot\\scripts\\norma-hook.ps1'"
INSTALLED_BASH='/bin/bash "/Library/Application Support/Norma/copilot/scripts/norma-hook.sh"'
PLUGIN_PS_EXE='powershell -NoProfile'
INSTALLED_PS_EXE='C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile'

jq -b --arg drop "$DROP" \
  --arg psToken "$PLUGIN_PS_TOKEN" --arg bashToken "$PLUGIN_BASH_TOKEN" \
  --arg psInstalled "$INSTALLED_PS" --arg bashInstalled "$INSTALLED_BASH" \
  --arg psExe "$PLUGIN_PS_EXE" --arg psExeInstalled "$INSTALLED_PS_EXE" '
  def swap($from; $to): (split($from)) as $parts
    | if ($parts | length) == 2 then $parts | join($to) else error("the text must appear exactly once in the hook command: " + $from) end;
  .hooks |= with_entries(
    .key as $event
    | .value |= map(
        (.bash |= swap($bashToken + " " + $event; $bashInstalled + " " + $event + " policy"))
        | (.powershell |= (swap($psToken + " " + $event; $psInstalled + " " + $event + " policy") | swap($psExe; $psExeInstalled)))
        | del(.[$drop])))
' "$HOOKS" > "$OUT"
