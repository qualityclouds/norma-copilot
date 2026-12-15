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
    $limit = [math]::Min($TimeoutSec, (Get-NormaSecondsLeft))
    $gitPath = Get-NormaGitPath
    if (-not $gitPath) { return @{ ExitCode = -1; Bytes = (New-Object byte[] 0) } }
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
    return Wait-NormaGit -Info $info -LimitSec $limit -StdinText $StdinText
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

function Wait-NormaGit {
    param($Info, [double]$LimitSec, [string]$StdinText)
    $failed = @{ ExitCode = -1; Bytes = (New-Object byte[] 0) }
    $script:NormaGitHung = $true
    if ($LimitSec -le 0) { return $failed }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $process = [System.Diagnostics.Process]::Start($Info)
        $memory = New-Object System.IO.MemoryStream
        $copy = $process.StandardOutput.BaseStream.CopyToAsync($memory)
        $errors = $process.StandardError.ReadToEndAsync()
        $limitMs = [int]($LimitSec * 1000)
        if (-not (Write-NormaGitStdin -Process $process -StdinText $StdinText -LimitMs $limitMs)) { Stop-NormaGit $process; return $failed }
        $left = [Math]::Max(1, $limitMs - [int]$clock.ElapsedMilliseconds)
        if (-not $process.WaitForExit($left)) { Stop-NormaGit $process; return $failed }
        Wait-NormaGitOutput $copy $errors
        $script:NormaGitHung = $false
        return @{ ExitCode = $process.ExitCode; Bytes = $memory.ToArray() }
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
function Remove-NormaRemoteCredential {
    param([string]$Url)
    if (-not $Url) { return $Url }
    return ($Url -replace '^(?i)(https?://)[^/@]*@', '$1')
}

function Get-NormaRepository {
    param([string]$Cwd)
    if (-not $Cwd -or -not (Test-Path -LiteralPath $Cwd -PathType Container)) { return $null }
    $root = Get-NormaGitText $Cwd @('rev-parse', '--show-toplevel')
    if (-not $root) { return $null }
    $remote = Get-NormaGitText $root @('remote', 'get-url', 'origin')
    if (-not $remote) {
        $first = Get-NormaGitText $root @('remote')
        if ($first) { $remote = Get-NormaGitText $root @('remote', 'get-url', @($first -split "`n")[0].Trim()) }
    }
    return @{ Root = $root; RemoteUrl = (Remove-NormaRemoteCredential $remote) }
}

function Get-NormaDirtyFile {
    param([string]$Root)
    $result = Invoke-NormaGit $Root @('status', '--porcelain=v1', '-z', '--untracked-files=no')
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

function Get-NormaTrackedMode {
    param([string]$Root)
    $modes = @{}
    $result = Invoke-NormaGit $Root @('ls-files', '-s', '-z')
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
