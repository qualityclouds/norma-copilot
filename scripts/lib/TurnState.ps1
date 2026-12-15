# State of the turn: turn_id and the snapshot of the dirty files at the start of the turn.
# The state is in COPILOT_PLUGIN_DATA; when that is not set, it is in the folder of the credential (D8).

function Get-NormaSecretFolder {
    $base = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path $HOME 'AppData\Local' }
    return (Join-Path $base 'Norma\copilot')
}

function Get-NormaStateFolder {
    if ($env:COPILOT_PLUGIN_DATA) { return $env:COPILOT_PLUGIN_DATA }
    return (Get-NormaSecretFolder)
}

function Get-NormaSessionFolder {
    param([string]$SessionId)
    $safe = if ($SessionId) { $SessionId -replace '[^A-Za-z0-9_-]', '_' } else { 'no-session' }
    $folder = Join-Path (Join-Path (Get-NormaStateFolder) 'sessions') $safe
    if (-not (Test-Path -LiteralPath $folder)) { [void][System.IO.Directory]::CreateDirectory($folder) }
    return $folder
}

function Save-NormaTurn {
    param([string]$SessionFolder, [string]$TurnId, $Snapshot)
    $lines = @($TurnId) + @($Snapshot.Keys | ForEach-Object { $Snapshot[$_] + "`t" + $_ })
    [System.IO.File]::WriteAllText((Join-Path $SessionFolder 'turn.txt'), ($lines -join "`n"), $script:NormaUtf8)
}

function Read-NormaTurn {
    param([string]$SessionFolder)
    $path = Join-Path $SessionFolder 'turn.txt'
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    $lines = [System.IO.File]::ReadAllText($path, $script:NormaUtf8) -split "`n"
    $snapshot = @{}
    foreach ($line in ($lines | Select-Object -Skip 1)) {
        $parts = $line -split "`t", 2
        if ($parts.Count -eq 2) { $snapshot[$parts[1]] = $parts[0] }
    }
    return @{ TurnId = $lines[0]; Snapshot = $snapshot }
}

function Save-NormaBlockReason {
    param([string]$SessionFolder, [string]$Reason)
    [System.IO.File]::WriteAllText((Join-Path $SessionFolder 'last-block.txt'), $Reason, $script:NormaUtf8)
}

function Test-NormaBlockContinuation {
    param([string]$SessionFolder, [string]$Prompt)
    $path = Join-Path $SessionFolder 'last-block.txt'
    if (-not $Prompt -or -not (Test-Path -LiteralPath $path)) { return $false }
    $stored = [System.IO.File]::ReadAllText($path, $script:NormaUtf8)
    return (($stored -replace '\s+', ' ').Trim() -ceq ($Prompt -replace '\s+', ' ').Trim())
}

function Find-NormaTurnChange {
    param($Turn, $Dirty, $Hashes)
    $changed = @()
    foreach ($file in @($Dirty)) {
        $before = if ($Turn) { $Turn.Snapshot[$file.Path] } else { $null }
        if (-not $before -or $before -ne $Hashes[$file.Path]) { $changed += $file }
    }
    return $changed
}

function Clear-NormaOldSession {
    $folder = Join-Path (Get-NormaStateFolder) 'sessions'
    if (-not (Test-Path -LiteralPath $folder)) { return }
    $limit = [datetime]::UtcNow.AddDays(-7)
    foreach ($item in (Get-ChildItem -LiteralPath $folder -Directory)) {
        if ($item.LastWriteTimeUtc -lt $limit) { Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
