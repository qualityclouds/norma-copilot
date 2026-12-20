# Helpers of the tests of the installed MSI (QSA-2927): run the installed hook commands like Copilot does, with the stub
# of the Norma API, read the uninstall entry, and run commands as a standard local user. They need an administrator.
# Dot-source this file from a BeforeAll block, after helpers\Msi.ps1.

. (Join-Path $PSScriptRoot '..\..\integration\helpers\Repo.ps1')

$script:InstalledRuntime = 'C:\ProgramData\Norma\copilot'
$script:InstalledPolicyFile = 'C:\ProgramData\GitHub\Copilot\policy.d\norma.json'

# The uninstall entries (Apps and features) of the product, in the 64-bit and the 32-bit registry view.
function Get-NormaArpEntry {
    $keys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')
    return @(Get-ChildItem -Path $keys -ErrorAction SilentlyContinue | Get-ItemProperty | Where-Object { $_.DisplayName -eq 'Norma for GitHub Copilot' })
}

# The policy copy reads only the config file of its own folder, so the test writes the stub address in the installed
# config (the account of the test is an administrator, and has the right). It returns the original text.
function Write-NormaInstalledConfig {
    param($Stub)
    $path = Join-Path $script:InstalledRuntime 'config\norma.json'
    $original = [System.IO.File]::ReadAllText($path)
    $config = ConvertFrom-Json $original
    $config.api_base = $Stub.Base
    $config.issuer = $Stub.Base + '/realms/test'
    [System.IO.File]::WriteAllText($path, (ConvertTo-Json $config), (New-Object System.Text.UTF8Encoding($false)))
    return $original
}

# Gives the hook scripts a private data folder (the login of the test must not touch the real one). It returns the old values.
function Enter-NormaTestEnvironment {
    param([string]$Data)
    $saved = @{}
    foreach ($name in @('LOCALAPPDATA', 'COPILOT_PLUGIN_DATA', 'NORMA_BROWSER_LOG', 'COPILOT_PLUGIN_ROOT')) { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
    [void][System.IO.Directory]::CreateDirectory($Data)
    [Environment]::SetEnvironmentVariable('LOCALAPPDATA', $Data)
    [Environment]::SetEnvironmentVariable('COPILOT_PLUGIN_DATA', (Join-Path $Data 'plugin-data'))
    [Environment]::SetEnvironmentVariable('NORMA_BROWSER_LOG', (Join-Path $Data 'browser.log'))
    return $saved
}

function Exit-NormaTestEnvironment {
    param($Saved)
    foreach ($name in $Saved.Keys) { [Environment]::SetEnvironmentVariable($name, $Saved[$name]) }
}

# The command of one event in a hook file, for the shell of Windows.
function Get-HookCommand {
    param([string]$HooksFile, [string]$HookEvent)
    return (Get-Content -LiteralPath $HooksFile -Raw | ConvertFrom-Json).hooks.$HookEvent[0].powershell
}

# Runs a hook command exactly as the Copilot runtime does: through cmd.exe, the JSON input on stdin.
function Invoke-HookCommand {
    param([string]$Command, $InputObject, [string]$Work)
    $inputFile = Join-Path $Work ([guid]::NewGuid().ToString('N') + '.json')
    [System.IO.File]::WriteAllText($inputFile, ($InputObject | ConvertTo-Json -Compress -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
    $output = & cmd.exe /c "$Command < `"$inputFile`""
    return @{ Output = @($output); ExitCode = $LASTEXITCODE }
}

function Get-HookRequestCount {
    param($Stub)
    return @(Get-StubLog $Stub | Where-Object { $_.kind -eq 'hook' }).Count
}

# The input of the preToolUse event for a commit in a repository.
function Get-CommitEventInput {
    param([string]$Repo)
    return @{ sessionId = 's1'; cwd = $Repo; toolCallId = 'call-1'; toolName = 'powershell'; toolArgs = @{ command = 'git commit -m x' } }
}

# A repository with one staged file: the content is a hardcoded secret that the stub denies, or clean code.
function Initialize-StagedRepo {
    param([bool]$WithSecret)
    $repo = New-TestRepo
    $content = if ($WithSecret) { 'KEY = "NORMA_TEST_SECRET"' } else { 'VALUE = 1' }
    Set-Content -LiteralPath (Join-Path $repo 'change.py') -Value $content
    Invoke-TestGit $repo @('add', 'change.py')
    return $repo
}

# The first commit event starts the device login at the stub; the test approves it and the next run has a token.
function Connect-InstalledPolicy {
    param($Stub, [string]$Command, [string]$Repo, [string]$Work)
    [void](Invoke-HookCommand -Command $Command -InputObject (Get-CommitEventInput $Repo) -Work $Work)
    Invoke-StubControl $Stub '/_stub/approve'
    Start-Sleep -Milliseconds 1500
}

# A standard local user (member of Users only) and a folder where it can write, for the tests of the folder locks.
function Initialize-StandardTestUser {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'A throwaway account of the test, removed at the end.')]
    param()
    $name = 'normatest' + (Get-Random -Maximum 99999)
    $plain = 'Nt!' + [guid]::NewGuid().ToString('N')
    $secure = ConvertTo-SecureString -String $plain -AsPlainText -Force
    [void](New-LocalUser -Name $name -Password $secure -AccountNeverExpires -PasswordNeverExpires)
    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $name
    $share = 'C:\ProgramData\norma-user-test-' + [guid]::NewGuid().ToString('N')
    [void][System.IO.Directory]::CreateDirectory($share)
    & icacls.exe $share /grant "${name}:(OI)(CI)M" | Out-Null
    return @{ Name = $name; Credential = (New-Object System.Management.Automation.PSCredential -ArgumentList $name, $secure); Share = $share }
}

function Clear-StandardTestUser {
    param($User)
    Remove-LocalUser -Name $User.Name -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $User.Share -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Join-Path (Split-Path $env:USERPROFILE -Parent) $User.Name) -Recurse -Force -ErrorAction SilentlyContinue
}

# Runs PowerShell text as the standard user. The text must put a hashtable in the file named by its first argument as JSON.
function Invoke-AsStandardUser {
    param($User, [string]$ScriptText)
    $script = Join-Path $User.Share 'as-user.ps1'
    $result = Join-Path $User.Share 'as-user.json'
    Remove-Item -LiteralPath $result -Force -ErrorAction SilentlyContinue
    Set-Content -LiteralPath $script -Value $ScriptText
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$script`"", "`"$result`"")
    $process = Start-Process -FilePath powershell.exe -ArgumentList $arguments -Credential $User.Credential -WorkingDirectory $env:SystemRoot -LoadUserProfile -WindowStyle Hidden -Wait -PassThru
    if (-not (Test-Path -LiteralPath $result)) { throw "the script of the standard user wrote no result (exit code $($process.ExitCode))" }
    return (Get-Content -LiteralPath $result -Raw | ConvertFrom-Json)
}

# A copy of the tracked files that the MSI needs, in a new git repository, with every script signed by the certificate.
# Returns the path of the copy; Build-Msi.ps1 of the copy builds the MSI from it, so the working tree stays untouched.
function Copy-SignedSourceTree {
    param([string]$Root, $Certificate)
    $destination = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-signed-' + [guid]::NewGuid().ToString('N'))
    $tracked = @(& git -C $Root ls-files -- scripts config installers com.github.copilot plugin.json LICENSE)
    foreach ($file in $tracked) {
        $target = Join-Path $destination ($file -replace '/', '\')
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Path $target -Parent))
        Copy-Item -LiteralPath (Join-Path $Root ($file -replace '/', '\')) -Destination $target
    }
    & git -C $destination init -q
    & git -C $destination add -A
    foreach ($script in (Get-ChildItem -LiteralPath (Join-Path $destination 'scripts') -Recurse -Filter '*.ps1')) {
        $signature = Set-AuthenticodeSignature -FilePath $script.FullName -Certificate $Certificate -HashAlgorithm SHA256
        if ($signature.Status -ne 'Valid' -and $signature.Status -ne 'UnknownError') { throw "could not sign $($script.FullName): $($signature.StatusMessage)" }
    }
    return $destination
}
