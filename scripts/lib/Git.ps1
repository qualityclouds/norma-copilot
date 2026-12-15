# All git reads. The output is read as bytes and decoded as UTF-8 (the console code page breaks names such as n-tilde).
# Every call has its own timeout, and no call goes past the deadline of the hook call.

$script:NormaUtf8 = New-Object System.Text.UTF8Encoding($false)

function Get-NormaSecondsLeft {
    if ($null -eq $script:NormaDeadline) { return 3600 }
    return [math]::Max(0, ($script:NormaDeadline - [datetime]::UtcNow).TotalSeconds)
}

function ConvertTo-NormaArgument {
    param([string]$Value)
    if ($Value -notmatch '[\s"]' -and $Value) { return $Value }
    $escaped = ($Value -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1'
    return '"' + $escaped + '"'
}

function Read-NormaStreamTask {
    param($Task, [int]$Milliseconds)
    if (-not $Task.Wait($Milliseconds)) { return $false }
    return $true
}

# CreateProcess looks in the current folder before PATH, so a repository could plant a git.exe.
# PowerShell command discovery does not search the current folder: resolve git once, to an absolute path.
function Get-NormaGitPath {
    if ($null -ne $script:NormaGitPath) { return $script:NormaGitPath }
    $command = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $command) { return $null }
    $script:NormaGitPath = $command.Source
    return $script:NormaGitPath
}

function Invoke-NormaGit {
    param([string]$WorkDir, [string[]]$Arguments, [int]$TimeoutSec = 10, [string]$StdinText = $null)
    return Complete-NormaGit (Request-NormaGit -WorkDir $WorkDir -Arguments $Arguments -TimeoutSec $TimeoutSec -StdinText $StdinText)
}

# Starts git and returns at once, so that independent reads run at the same time. Complete-NormaGit gives the result.
function Request-NormaGit {
    param([string]$WorkDir, [string[]]$Arguments, [int]$TimeoutSec = 10, [string]$StdinText = $null)
    $limit = [math]::Min($TimeoutSec, (Get-NormaSecondsLeft))
    $gitPath = Get-NormaGitPath
    if (-not $gitPath) { return @{ Result = @{ ExitCode = -1; Bytes = (New-Object byte[] 0) } } }
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $gitPath
    $info.Arguments = ((@('-c', 'core.quotepath=off', '--no-optional-locks') + $Arguments) | ForEach-Object { ConvertTo-NormaArgument $_ }) -join ' '
    $info.WorkingDirectory = $WorkDir
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.RedirectStandardInput = ($null -ne $StdinText)
    $info.EnvironmentVariables['GIT_TERMINAL_PROMPT'] = '0'
    return Open-NormaGitProcess -Info $info -LimitSec $limit -StdinText $StdinText
}

# Writes the text to the stdin of git within the limit: a git that never reads its stdin must not block the hook.
function Write-NormaGitStdin {
    param($Process, [string]$StdinText, [int]$LimitMs)
    if ($null -eq $StdinText) { return $true }
    $bytes = $script:NormaUtf8.GetBytes($StdinText)
    $task = $Process.StandardInput.BaseStream.WriteAsync($bytes, 0, $bytes.Length)
    if (-not $task.Wait($LimitMs)) { return $false }
    $Process.StandardInput.Close()
    return $true
}

# Gives the readers of the output a short time to finish after git has exited.
function Wait-NormaGitOutput {
    param($Copy, $Errors)
    [void]$Copy.Wait(2000)
    [void]$Errors.Wait(500)
}

function Open-NormaGitProcess {
    param($Info, [double]$LimitSec, [string]$StdinText)
    $script:NormaGitHung = $true
    if ($LimitSec -le 0) { return @{ Result = @{ ExitCode = -1; Bytes = (New-Object byte[] 0) } } }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $process = [System.Diagnostics.Process]::Start($Info)
        $memory = New-Object System.IO.MemoryStream
        $call = @{ Result = $null; Process = $process; Memory = $memory; Clock = $clock; LimitMs = [int]($LimitSec * 1000) }
        $call.Copy = $process.StandardOutput.BaseStream.CopyToAsync($memory)
        $call.Errors = $process.StandardError.ReadToEndAsync()
        if (-not (Write-NormaGitStdin -Process $process -StdinText $StdinText -LimitMs $call.LimitMs)) { Stop-NormaGit $process; $call.Result = @{ ExitCode = -1; Bytes = (New-Object byte[] 0) } }
        return $call
    } catch {
        return @{ Result = @{ ExitCode = -1; Bytes = (New-Object byte[] 0) } }
    }
}

# Waits for a started git within its own limit, counted from its start.
function Complete-NormaGit {
    param($Call)
    if ($Call.Result) { return $Call.Result }
    $failed = @{ ExitCode = -1; Bytes = (New-Object byte[] 0) }
    try {
        $left = [Math]::Max(1, $Call.LimitMs - [int]$Call.Clock.ElapsedMilliseconds)
        if (-not $Call.Process.WaitForExit($left)) { Stop-NormaGit $Call.Process; return $failed }
        Wait-NormaGitOutput $Call.Copy $Call.Errors
        $script:NormaGitHung = $false
        return @{ ExitCode = $Call.Process.ExitCode; Bytes = $Call.Memory.ToArray() }
    } catch {
        return $failed
    }
}

# Stops git and what it started: a child that stays alive keeps the pipes of the hook open and holds back the answer.
function Stop-NormaGit {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'An internal helper of the hook: it must kill git with no prompt.')]
    param($Process)
    try { [void](& (Join-Path $env:SystemRoot 'System32\taskkill.exe') /T /F /PID $Process.Id 2>&1) } catch { $null = $_ }
    try { $Process.Kill() } catch { $null = $_ }
}

function ConvertFrom-NormaGitByte {
    param([byte[]]$Bytes)
    return $script:NormaUtf8.GetString($Bytes)
}

function Get-NormaGitText {
    param([string]$WorkDir, [string[]]$Arguments)
    $result = Invoke-NormaGit $WorkDir $Arguments
    if ($result.ExitCode -ne 0) { return $null }
    return (ConvertFrom-NormaGitByte $result.Bytes).Trim()
}

# The URL without the user and password of an http(s) remote (the scp-like ssh form stays).
function Get-NormaRemoteWithoutCredential {
    param([string]$Url)
    if (-not $Url) { return $Url }
    return ($Url -replace '^(?i)(https?://)[^/@]*@', '$1')
}

function Get-NormaCallText {
    param($Call)
    $result = Complete-NormaGit $Call
    if ($result.ExitCode -ne 0) { return $null }
    return (ConvertFrom-NormaGitByte $result.Bytes).Trim()
}

# The top folder and the origin are asked at the same time: they do not depend on each other.
function Get-NormaRepository {
    param([string]$Cwd)
    if (-not $Cwd -or -not (Test-Path -LiteralPath $Cwd -PathType Container)) { return $null }
    $rootCall = Request-NormaGit $Cwd @('rev-parse', '--show-toplevel')
    $originCall = Request-NormaGit $Cwd @('remote', 'get-url', 'origin')
    $root = Get-NormaCallText $rootCall
    $remote = Get-NormaCallText $originCall
    if (-not $root) { return $null }
    if (-not $remote) {
        $first = Get-NormaGitText $root @('remote')
        if ($first) { $remote = Get-NormaGitText $root @('remote', 'get-url', @($first -split "`n")[0].Trim()) }
    }
    return @{ Root = $root; RemoteUrl = (Get-NormaRemoteWithoutCredential $remote) }
}

# The paths of porcelain v1 are relative to the top folder of the repository, whatever the folder where git runs.
function Request-NormaDirtyFile {
    param([string]$WorkDir)
    return Request-NormaGit $WorkDir @('status', '--porcelain=v1', '-z', '--untracked-files=no')
}

function Get-NormaDirtyFile {
    param([string]$Root, $Call = $null)
    if ($null -eq $Call) { $Call = Request-NormaDirtyFile $Root }
    $result = Complete-NormaGit $Call
    if ($result.ExitCode -ne 0) { return @() }
    $entries = (ConvertFrom-NormaGitByte $result.Bytes) -split "`0"
    $files = @()
    for ($i = 0; $i -lt $entries.Count; $i++) {
        if ($entries[$i].Length -lt 4) { continue }
        $status = $entries[$i].Substring(0, 2)
        $path = $entries[$i].Substring(3)
        $old = $null
        if ($status -match '[RC]') { $i++; $old = $entries[$i] }
        if ($status -notmatch 'D') { $files += @{ Path = $path; OldPath = $old } }
    }
    return $files
}

function Get-NormaStagedFile {
    param([string]$Root)
    $result = Invoke-NormaGit $Root @('diff', '--cached', '--raw', '-z', '-M', '--diff-filter=ACMR', '--no-ext-diff')
    if ($result.ExitCode -ne 0) { return @() }
    $entries = (ConvertFrom-NormaGitByte $result.Bytes) -split "`0"
    $files = @()
    for ($i = 0; $i -lt $entries.Count; $i++) {
        if (-not $entries[$i].StartsWith(':')) { continue }
        $fields = $entries[$i].Substring(1) -split ' '
        $status = $fields[4].Substring(0, 1)
        $old = $null
        if ($status -match '[RC]') { $old = $entries[++$i] }
        $files += @{ Path = $entries[++$i]; OldPath = $old; Mode = $fields[1] }
    }
    return $files
}

function Request-NormaTrackedMode {
    param([string]$WorkDir)
    return Request-NormaGit $WorkDir @('ls-files', '-s', '-z', '--full-name')
}

function Get-NormaTrackedMode {
    param([string]$Root, $Call = $null)
    $modes = @{}
    if ($null -eq $Call) { $Call = Request-NormaTrackedMode $Root }
    $result = Complete-NormaGit $Call
    if ($result.ExitCode -ne 0) { return $modes }
    foreach ($entry in ((ConvertFrom-NormaGitByte $result.Bytes) -split "`0")) {
        $match = [regex]::Match($entry, '^(\d{6}) [0-9a-f]+ \d\t(.*)$')
        if ($match.Success) { $modes[$match.Groups[2].Value] = $match.Groups[1].Value }
    }
    return $modes
}

function Read-NormaBlob {
    param([string]$Root, [string]$Spec)
    $result = Invoke-NormaGit $Root @('cat-file', 'blob', $Spec)
    if ($result.ExitCode -ne 0) { return $null }
    return , $result.Bytes
}

function Get-NormaWorktreeHash {
    param([string]$Root, [string[]]$Paths)
    $hashes = @{}
    if ($Paths.Count -eq 0) { return $hashes }
    $result = Invoke-NormaGit -WorkDir $Root -Arguments @('hash-object', '--stdin-paths') -TimeoutSec 10 -StdinText (($Paths -join "`n") + "`n")
    if ($result.ExitCode -ne 0) { return $hashes }
    $lines = @((ConvertFrom-NormaGitByte $result.Bytes) -split "`n" | Where-Object { $_ })
    for ($i = 0; $i -lt [math]::Min($lines.Count, $Paths.Count); $i++) { $hashes[$Paths[$i]] = $lines[$i].Trim() }
    return $hashes
}
