#!/usr/bin/env bats
# ci.yml: each job runs only its own test folders, and ci-ok waits for the jobs that block the merge.
bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  CI="$ROOT/.github/workflows/ci.yml"
}

job_block() { awk -v job="$1" '$0 == "  " job ":" {found = 1; next} /^  [a-z0-9-]+:$/ {found = 0} found' "$CI"; }

@test "the powershell job runs only the unit and ci Pester tests" {
  job="$(job_block powershell)"
  grep -q 'Invoke-Pester -Path tests/unit, tests/ci -CI' <<< "$job"
  run ! grep -q 'tests/integration\|tests/e2e' <<< "$job"
  run ! grep -qE 'Invoke-Pester -Path tests -CI' <<< "$job"
}

@test "the bats job runs only the unit, ci and installer file tests" {
  job="$(job_block bats)"
  grep -q 'bats -r tests/unit tests/ci tests/installers' <<< "$job"
  run ! grep -q 'tests/integration\|tests/e2e' <<< "$job"
  run ! grep -qE 'bats -r tests$' <<< "$job"
}

@test "PSScriptAnalyzer also covers Build-Msi.ps1 and the MSI helper, and ShellCheck the macOS PKG scripts" {
  grep -q "'installers/windows/Build-Msi.ps1', 'tests/installers/helpers/Msi.ps1'" "$CI"
  grep -q 'echo installers/macos/scripts/preinstall; echo installers/macos/scripts/postinstall' "$CI"
}

@test "the integration job runs only tests/integration on three systems" {
  job="$(job_block integration)"
  grep -q 'os: \[ubuntu-latest, macos-latest, windows-latest\]' <<< "$job"
  grep -q 'bats -r tests/integration' <<< "$job"
  grep -q 'Invoke-Pester -Path tests/integration -ExcludeTagFilter RequiresAdmin -CI' <<< "$job"
  run ! grep -q 'tests/unit\|tests/ci\|tests/e2e' <<< "$job"
}

@test "the machine policy test has its own step with the RequiresAdmin tag" {
  job="$(job_block integration)"
  grep -q 'Invoke-Pester -Path tests/integration -TagFilter RequiresAdmin -CI' <<< "$job"
  grep -q "Tag 'RequiresAdmin'" "$ROOT/tests/integration/Policy.Tests.ps1"
}

@test "the keycloak-e2e job starts the compose file and runs only tests/e2e/keycloak" {
  job="$(job_block keycloak-e2e)"
  grep -q 'docker compose -f tests/e2e/keycloak/compose.yml up -d' <<< "$job"
  grep -q 'NORMA_E2E_REQUIRED: "1"' <<< "$job"
  grep -q 'bats tests/e2e/keycloak' <<< "$job"
  grep -q 'Invoke-Pester -Path tests/e2e/keycloak -CI' <<< "$job"
  run ! grep -q 'tests/unit\|tests/ci\|tests/integration\|tests/e2e/copilot-cli' <<< "$job"
}

@test "the real Copilot CLI job runs by hand on three systems, never blocks, and only it runs tests/e2e/copilot-cli" {
  job="$(job_block copilot-e2e)"
  grep -q "if: github.event_name == 'workflow_dispatch'" <<< "$job"
  grep -q 'continue-on-error: true' <<< "$job"
  grep -q 'os: \[macos-latest, ubuntu-latest, windows-latest\]' <<< "$job"
  grep -q 'run-linux-copilot.sh A B C' <<< "$job"
  grep -q 'Invoke-CopilotE2E.ps1 -Scenario A, B, C' <<< "$job"
  [ "$(grep -c 'tests/e2e/copilot-cli' "$CI")" -eq 2 ]
}

@test "ci-ok needs the integration, installers, copilot-policy-path and keycloak-e2e jobs and not the manual Copilot CLI jobs" {
  needs="$(job_block ci-ok | grep '^    needs:')"
  [[ $needs == *integration* ]]
  [[ $needs == *"installers,"* ]]
  [[ $needs == *copilot-policy-path* ]]
  [[ $needs == *keycloak-e2e* ]]
  [[ $needs != *copilot-e2e* ]]
}

@test "the installers job runs on Windows and macOS: bats on both, the MSI Pester tests with and without the administrator tag on Windows" {
  job="$(job_block installers)"
  grep -q 'os: \[windows-latest, macos-latest\]' <<< "$job"
  grep -q 'NORMA_INSTALLER_E2E=1 bats tests/installers$' <<< "$job"
  grep -q 'bats tests/installers/policy_file.bats' <<< "$job"
  grep -q 'dotnet tool install --global wix --version 5.0.2' <<< "$job"
  grep -q 'Invoke-Pester -Path tests/installers -ExcludeTagFilter RequiresAdmin -CI' <<< "$job"
  grep -q 'Invoke-Pester -Path tests/installers -TagFilter RequiresAdmin -CI' <<< "$job"
  grep -q "Tag 'RequiresAdmin'" "$ROOT/tests/installers/MsiInstall.Tests.ps1"
  run ! grep -q 'tests/unit\|tests/ci\|tests/integration\|tests/e2e' <<< "$job"
}

@test "copilot-policy-path looks for the policy folder in the runtime.node of Linux and macOS" {
  job="$(job_block copilot-policy-path)"
  grep -q 'os: \[ubuntu-latest, macos-latest\]' <<< "$job"
  grep -q 'find "\$HOME" -name runtime.node' <<< "$job"
  grep -q '/etc/github-copilot/policy.d' <<< "$job"
  grep -q '/etc/github-copilot/policy.d' "$ROOT/scripts/lib/managed_policy.sh"
}

@test "the managed Copilot CLI job runs by hand on Windows and macOS, never blocks, and only it runs tests/e2e/managed" {
  job="$(job_block installers-copilot-e2e)"
  grep -q "if: github.event_name == 'workflow_dispatch'" <<< "$job"
  grep -q 'continue-on-error: true' <<< "$job"
  grep -q 'os: \[windows-latest, macos-latest\]' <<< "$job"
  grep -q 'bash tests/e2e/managed/run-managed-e2e.sh' <<< "$job"
  [ "$(grep -c 'tests/e2e/managed' "$CI")" -eq 1 ]
}

@test "every test folder with tests is run by a job of ci.yml" {
  for folder in tests/unit tests/ci tests/integration tests/installers tests/e2e/keycloak tests/e2e/copilot-cli tests/e2e/managed; do
    [ -n "$(find "$ROOT/$folder" -name '*.bats' -o -name '*.Tests.ps1' -o -name '*.sh' -o -name '*E2E.ps1' | head -n 1)" ]
    grep -q "$folder" "$CI"
  done
}
