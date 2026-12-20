#!/usr/bin/env bats
# shellcheck disable=SC2016
# (jq filters hold a literal dollar sign)
# Layout of the plugin repository (Agent Plugins 1.0).

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
}

jq_root() {
  jq -r "$2" "$ROOT/$1"
}

@test "every layout path exists" {
  for path in plugin.json mcp.json com.github.copilot/hooks/hooks.json \
    .github/plugin/marketplace.json config/norma.json scripts \
    skills/norma-status/SKILL.md README.md LICENSE; do
    [ -e "$ROOT/$path" ] || { echo "missing $path"; return 1; }
  done
}

@test "plugin.json has the required fields" {
  [ "$(jq_root plugin.json '."$schema"')" = "https://agent-plugins.org/schemas/1.0.0/plugin.schema.json" ]
  [ "$(jq_root plugin.json .name)" = "norma" ]
  [ "$(jq_root plugin.json .author.name)" = "Quality Clouds" ]
  [ "$(jq_root plugin.json .license)" = "Apache-2.0" ]
  jq_root plugin.json .version | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'
}

@test "plugin.json description has at most 500 characters" {
  [ "$(jq_root plugin.json '.description | length')" -le 500 ]
  [ "$(jq_root plugin.json '.description | length')" -gt 0 ]
}

@test "plugin.json has 1 to 10 lowercase keywords and the repository url" {
  [ "$(jq_root plugin.json '.keywords | length')" -ge 1 ]
  [ "$(jq_root plugin.json '.keywords | length')" -le 10 ]
  [ "$(jq_root plugin.json '[.keywords[] | select(. != ascii_downcase)] | length')" = "0" ]
  [ "$(jq_root plugin.json .repository)" = "https://github.com/qualityclouds/norma-copilot" ]
}

@test "mcp.json points to the filtered hooks endpoint over https" {
  [ "$(jq_root mcp.json '."$schema"')" = "https://agent-plugins.org/schemas/1.0.0/mcp.schema.json" ]
  [ "$(jq_root mcp.json .mcpServers.norma.type)" = "streamable-http" ]
  [ "$(jq_root mcp.json .mcpServers.norma.url)" = "$(jq_root config/norma.json .api_base)/mcp/x/hooks" ]
  [ "$(jq_root mcp.json '.mcpServers.norma | has("headers")')" = "false" ]
}

@test "hooks.json registers the four camelCase events and no PascalCase one" {
  [ "$(jq -c '.hooks | keys' "$ROOT/com.github.copilot/hooks/hooks.json")" = '["agentStop","preToolUse","sessionStart","userPromptSubmitted"]' ]
  [ "$(jq '.version' "$ROOT/com.github.copilot/hooks/hooks.json")" = 1 ]
  [ "$(jq '[.hooks | keys[] | select(test("^[A-Z]"))] | length' "$ROOT/com.github.copilot/hooks/hooks.json")" = 0 ]
}

@test "each hook has one command entry with timeoutSec 60" {
  [ "$(jq '[.hooks[] | length] | unique' -c "$ROOT/com.github.copilot/hooks/hooks.json")" = '[1]' ]
  [ "$(jq '[.hooks[][] | select(.type == "command" and .timeoutSec == 60)] | length' "$ROOT/com.github.copilot/hooks/hooks.json")" = 4 ]
}

@test "only preToolUse has a matcher, and it is the text of the spec" {
  [ "$(jq -r '.hooks.preToolUse[0].matcher' "$ROOT/com.github.copilot/hooks/hooks.json")" = 'powershell|bash|.*-live_check|.*-register_applied_actions' ]
  [ "$(jq '[.hooks[][] | select(has("matcher"))] | length' "$ROOT/com.github.copilot/hooks/hooks.json")" = 1 ]
}

@test "the bash command uses COPILOT_PLUGIN_ROOT and the event name" {
  for event in sessionStart userPromptSubmitted agentStop preToolUse; do
    [ "$(jq -r ".hooks.${event}[0].bash" "$ROOT/com.github.copilot/hooks/hooks.json")" = "bash \"\$COPILOT_PLUGIN_ROOT/scripts/norma-hook.sh\" $event" ]
  done
}

@test "the powershell command is the inline wrapper of the spec (D14b) for each event" {
  for event in sessionStart userPromptSubmitted agentStop preToolUse; do
    expected='powershell -NoProfile -ExecutionPolicy Bypass -Command "try { & (Join-Path ([Environment]::GetEnvironmentVariable('"'"'COPILOT_PLUGIN_ROOT'"'"')) '"'"'scripts\norma-hook.ps1'"'"') '"$event"' } catch [System.Management.Automation.PSSecurityException] { ([ordered]@{type='"'"'progress'"'"';message='"'"'Norma: the PowerShell policy of this machine blocks the Norma hooks. Code is not checked.'"'"'} | ConvertTo-Json -Compress); '"'"'{}'"'"' }; exit 0"'
    [ "$(jq -r ".hooks.${event}[0].powershell" "$ROOT/com.github.copilot/hooks/hooks.json")" = "$expected" ]
  done
}

@test "the powershell command has no dollar sign and no escaped quote: the CLI runs it through PowerShell, which would read them" {
  ! jq -r '.hooks[][].powershell' "$ROOT/com.github.copilot/hooks/hooks.json" | grep -F -e '$' -e '\"'
}

@test "the scripts never bypass the policy: no encoded command, no Invoke-Expression, no Set-ExecutionPolicy" {
  ! grep -rEn 'EncodedCommand|Invoke-Expression|Set-ExecutionPolicy|\biex\b' "$ROOT/scripts"
}

@test "marketplace names the catalog and installs the plugin from a release tag" {
  [ "$(jq_root .github/plugin/marketplace.json .name)" = "norma-copilot" ]
  [ "$(jq_root .github/plugin/marketplace.json '.plugins[0].name')" = "norma" ]
  [ "$(jq_root .github/plugin/marketplace.json '.plugins[0].source.source')" = "github" ]
  [ "$(jq_root .github/plugin/marketplace.json '.plugins[0].source.repo')" = "qualityclouds/norma-copilot" ]
  jq_root .github/plugin/marketplace.json '.plugins[0].source.ref' | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$'
  [ "$(jq_root .github/plugin/marketplace.json '.plugins[0].description')" = "$(jq_root plugin.json .description)" ]
  [ "$(jq_root .github/plugin/marketplace.json '.plugins[0].repository')" = "$(jq_root plugin.json .repository)" ]
}

@test "config/norma.json has exactly the three production values" {
  [ "$(jq_root config/norma.json 'keys | length')" = "3" ]
  [ "$(jq_root config/norma.json .api_base)" = "https://api.qualityclouds.ai" ]
  [ "$(jq_root config/norma.json .issuer)" = "https://account.qualityclouds.com/realms/ai-production" ]
  [ "$(jq_root config/norma.json .client_id)" = "norma-copilot-plugin" ]
}

@test "LICENSE starts with the Apache License header" {
  head -n 1 "$ROOT/LICENSE" | grep -q 'Apache License'
}

@test "the skill has a name and a description in its frontmatter" {
  grep -q '^name: norma-status$' "$ROOT/skills/norma-status/SKILL.md"
  grep -q '^description: .\+' "$ROOT/skills/norma-status/SKILL.md"
}

@test "no committed json file starts with a BOM" {
  cd "$ROOT"
  local count=0 f
  while IFS= read -r f; do
    count=$((count + 1))
    [ "$(head -c 3 "$f" | od -An -tx1 | tr -d ' ')" != "efbbbf" ] || { echo "BOM in $f"; return 1; }
  done < <(git ls-files '*.json')
  [ "$count" -ge 10 ]
}

@test "docs/managed-deployment.md covers the managed install and its settings" {
  doc="$ROOT/docs/managed-deployment.md"
  for text in 'msiexec /i' 'msiexec /x' 'C:\ProgramData\GitHub\Copilot\policy.d\norma.json' '/etc/github-copilot/policy.d/norma.json' \
    'strictKnownMarketplaces' 'disableAllHooks' 'ChatEnabledPlugins' 'vscode.temporaryAllowLocalHarness' '`false`' 'Intune' 'AllSigned' 'AppLocker' \
    'uninstall.sh'; do
    grep -qF -- "$text" "$doc" || { echo "the doc does not mention: $text"; return 1; }
  done
}

@test "every setting name of the doc is a line that check-policy-names.sh reads" {
  [ "$(grep -c '^- Name: `' "$ROOT/docs/managed-deployment.md")" -eq 4 ]
  grep -q 'managed-deployment.md' "$ROOT/tests/e2e/vscode/check-policy-names.sh"
}

@test "the doc gives the exact enabledPlugins block that turns the plugin on" {
  grep -qxF '    { "enabledPlugins": { "norma@awesome-copilot": true } }' "$ROOT/docs/managed-deployment.md"
}

@test "the doc says where each system reads the VS Code policy and that a user cannot turn off a policy hook" {
  doc="$ROOT/docs/managed-deployment.md"
  for text in 'HKLM\SOFTWARE\Policies\Microsoft\VSCode' 'ADMX' 'configuration profile' '/etc/vscode/policy.json' 'macOS app of the PKG type' \
    'not the hooks of a policy file' 'stays in the profile of the user after the uninstall'; do
    grep -qF -- "$text" "$doc" || { echo "the doc does not mention: $text"; return 1; }
  done
}

@test "check-policy-names.sh downloads a fresh VS Code and does not read an installed one" {
  script="$ROOT/tests/e2e/vscode/check-policy-names.sh"
  grep -q 'update.code.visualstudio.com/latest/win32-x64-archive/stable' "$script"
  grep -q 'mktemp -d' "$script"
  ! grep -q 'command -v code' "$script"
  ! grep -q 'no VS Code found, nothing to check' "$script"
}
