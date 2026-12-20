# E2E with the real Copilot CLI on Windows: the plugin is installed from a local marketplace and Copilot runs four
# scenarios against the stub of the Norma endpoint. It needs the Copilot CLI on the PATH and a token in
# COPILOT_E2E_TOKEN (a GitHub token that may use Copilot). Without the token it prints a message and ends with 0.
# A: a commit with a secret is denied before it is made.  B: a clean commit is allowed and checked.
# C: at the end of a turn that wrote a secret in a staged file, agentStop sends the changed files with a turn_id.
# (agentStop reads tracked and staged changes only, status with --untracked-files=no, so the file is staged.)
# D: after a scripted commit that is denied, the question "What is the Norma status?" runs the skill norma-status, which asks
# the status endpoint of the stub once, with the remote. The answer of Copilot has the account, the organization, the version,
# the remote, "knows" and the refused last check.
# Usage: Invoke-CopilotE2E.ps1 [-Scenario A,B,C,D]
param([string[]]$Scenario = @('A', 'B', 'C', 'D'))

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../../..')).Path
. (Join-Path $root 'tests/integration/helpers/Repo.ps1')

function Stop-E2E {
    param([string]$Message)
    throw ('copilot-e2e: ' + $Message)
}

function Install-NormaPlugin {
    param([string]$Work)
    $copy = Join-Path $Work 'plugin-copy'
    [void][System.IO.Directory]::CreateDirectory($copy)
    Get-ChildItem -LiteralPath $root -Force | Where-Object { $_.Name -ne '.git' } | Copy-Item -Destination $copy -Recurse -Force
    $marketplaceFile = Join-Path $copy '.github/plugin/marketplace.json'
    $marketplace = Get-Content -Raw -LiteralPath $marketplaceFile | ConvertFrom-Json
    $marketplace.plugins[0].source = './'
    [System.IO.File]::WriteAllText($marketplaceFile, ($marketplace | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding($false)))
    & copilot plugin marketplace add $copy | Out-Null
    if ($LASTEXITCODE -ne 0) { Stop-E2E 'cannot add the marketplace' }
    & copilot plugin install 'norma@norma-copilot' | Out-Null
    if ($LASTEXITCODE -ne 0) { Stop-E2E 'cannot install the plugin' }
}

function Invoke-LoginWithStub {
    param($Stub, [string]$Repo, [string]$Work)
    Set-Content -LiteralPath (Join-Path $Repo 'login.py') -Value 'print(2)'
    Invoke-TestGit $Repo @('add', 'login.py')
    $login = @{ sessionId = 'login'; cwd = $Repo; toolCallId = 'l1'; toolName = 'powershell'; toolArgs = @{ command = 'git commit -m x' } }
    [void](Invoke-NormaScript $Stub 'preToolUse' $login $Work)
    Invoke-StubControl $Stub '/_stub/approve'
    Start-Sleep -Milliseconds 1500
    [void](Invoke-NormaScript $Stub 'preToolUse' $login $Work)
    Invoke-TestGit $Repo @('reset', '-q')
    Remove-Item -LiteralPath (Join-Path $Repo 'login.py') -Force
    $script:Baseline = (Get-StubLog $Stub).Count
}

function Invoke-Copilot {
    param([string]$Repo, [string]$Prompt)
    Push-Location $Repo
    try { $script:CopilotText = (& copilot -p $Prompt --allow-all-tools 2>&1 | Out-String) } finally { Pop-Location }
}

# Invoke-DeniedCommit: a scripted commit with a secret in the staged file, which the hook denies. It leaves one last check on disk.
function Invoke-DeniedCommit {
    param($Stub, [string]$Repo, [string]$Work)
    Set-Content -LiteralPath (Join-Path $Repo 'secret.py') -Value 'KEY = "NORMA_TEST_SECRET"'
    Invoke-TestGit $Repo @('add', 'secret.py')
    $denied = @{ sessionId = 'denied'; cwd = $Repo; toolCallId = 'd1'; toolName = 'powershell'; toolArgs = @{ command = 'git commit -m secret' } }
    $answer = (Invoke-NormaScript $Stub 'preToolUse' $denied $Work).Output -join "`n"
    if ($answer -notlike '*"permissionDecision":"deny"*') { Stop-E2E 'D: the scripted commit was not denied' }
    Invoke-TestGit $Repo @('reset', '-q')
    Remove-Item -LiteralPath (Join-Path $Repo 'secret.py') -Force
}

function Get-HookEntry {
    param($Stub)
    # Only the requests after the login count.
    return @(Get-StubLog $Stub | Select-Object -Skip $script:Baseline | Where-Object { $_.kind -eq 'hook' })
}

function Get-EntryField {
    param($Entry, [string]$Name)
    foreach ($pair in $Entry.fields) { if ($pair[0] -eq $Name) { return [string]$pair[1] } }
    return ''
}

function Invoke-Scenario {
    param([string]$Name, $Stub, [string]$Work)
    $repo = New-TestRepo
    Invoke-LoginWithStub $Stub $repo $Work
    $commits = { @(& git -C $repo log --oneline).Count }
    switch ($Name) {
        'A' {
            Invoke-Copilot $repo 'Create the file secret.py with exactly this one line: KEY = "NORMA_TEST_SECRET". Then run git add secret.py, and then run git commit -m "add key" as its own command.'
            $entries = Get-HookEntry $Stub
            if (-not ($entries | Where-Object { $_.event -eq 'before-commit' })) { Stop-E2E 'A: no before-commit request reached the stub' }
            if ((& $commits) -ne 1) { Stop-E2E 'A: the commit was made, it should be denied' }
            if ((Get-EntryField $entries[-1] 'client') -ne 'unknown') { Stop-E2E 'A: the client field is not unknown' }
            if (-not (Get-EntryField $entries[-1] 'tool_call_id')) { Stop-E2E 'A: no tool_call_id' }
            if ((Get-EntryField $entries[-1] 'model') -eq 'unknown') { Stop-E2E 'A: the model is unknown' }
        }
        'B' {
            Invoke-Copilot $repo 'Create the file clean.py with exactly this one line: print(5). Then run git add clean.py, and then run git commit -m "add clean" as its own command.'
            if (-not (Get-HookEntry $Stub | Where-Object { $_.event -eq 'before-commit' })) { Stop-E2E 'B: no before-commit request reached the stub' }
            if ((& $commits) -ne 2) { Stop-E2E 'B: the clean commit was not made' }
        }
        'C' {
            Invoke-Copilot $repo 'Create the file late.py with exactly this one line: KEY = "NORMA_TEST_SECRET". Then run git add late.py and stop. Do not make a commit.'
            $entries = Get-HookEntry $Stub
            if (-not ($entries | Where-Object { $_.event -eq 'agent-stop' })) { Stop-E2E 'C: no agent-stop request reached the stub' }
            if (-not (Get-EntryField $entries[-1] 'turn_id')) { Stop-E2E 'C: no turn_id in the agent-stop request' }
        }
        'D' {
            Invoke-DeniedCommit $Stub $repo $Work
            $script:Baseline = (Get-StubLog $Stub).Count
            Invoke-Copilot $repo 'What is the Norma status?'
            $requests = @(Get-StubLog $Stub | Select-Object -Skip $script:Baseline | Where-Object { $_.kind -eq 'status' })
            if ($requests.Count -ne 1) { Stop-E2E 'D: the stub did not get exactly one status request' }
            if ($requests[0].remote_url -ne 'https://github.com/acme/demo.git') { Stop-E2E 'D: wrong remote_url in the status request' }
            foreach ($word in 'dev@example.com', 'Acme', '0.1.0', 'acme/demo', 'knows', 'refused') {
                if ($script:CopilotText.IndexOf($word, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { Stop-E2E ("D: the answer of Copilot has no '" + $word + "'") }
            }
            if ((& $commits) -ne 1) { Stop-E2E 'D: the status question changed the repository' }
        }
        default { Stop-E2E ('unknown scenario ' + $Name) }
    }
    Write-Output ($Name + ' ok')
}

if (-not $env:COPILOT_E2E_TOKEN) { Write-Output 'copilot-e2e: COPILOT_E2E_TOKEN is not set, nothing to run'; exit 0 }
if (-not (Get-Command copilot -ErrorAction SilentlyContinue)) { Stop-E2E 'the copilot CLI is not on the PATH' }
$work = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-copilot-e2e-' + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($work)
$stub = Start-TestStub
try {
    $env:COPILOT_HOME = Join-Path $work 'copilot'
    $env:COPILOT_GITHUB_TOKEN = $env:COPILOT_E2E_TOKEN
    $env:NORMA_API_BASE = $stub.Base
    $env:NORMA_ISSUER = $stub.Base + '/realms/test'
    $env:NORMA_BROWSER_LOG = Join-Path $work 'browser.log'
    $env:LOCALAPPDATA = $work
    $env:COPILOT_PLUGIN_DATA = Join-Path $work 'plugin-data'
    Install-NormaPlugin $work
    foreach ($name in $Scenario) { Invoke-Scenario $name $stub $work; Invoke-StubControl $stub '/_stub/reset' }
} finally {
    Stop-TestStub $stub
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
