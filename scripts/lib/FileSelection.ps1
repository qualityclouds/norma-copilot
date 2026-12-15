# Which files go to Norma (F-68, F-69), and how they are grouped in batches (the limits of the server).

$script:NormaBatchFiles = 20
$script:NormaBatchBytes = 65536
$script:NormaPartBytes = 1048577 # the server reads at most 1 MB + 1 byte of a part and answers "too large" for a bigger one

function Read-NormaExcludeRule {
    $path = Join-Path $script:NormaRoot 'scripts\excluded-files.txt'
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    return @(Get-Content -LiteralPath $path | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
}

function Test-NormaExcludedName {
    param([string]$Path, [string[]]$Rules)
    $name = $Path -replace '^.*[\\/]', ''
    if ($name -eq '.env' -or $name -like '.env.*') { return $true }
    $excluded = $false
    foreach ($rule in $Rules) {
        if ($rule.StartsWith('!')) { if ($name -like $rule.Substring(1)) { $excluded = $false } }
        elseif ($name -like $rule) { $excluded = $true }
    }
    return $excluded
}

function Select-NormaSentFile {
    param($Files, $Modes = @{})
    $rules = Read-NormaExcludeRule
    $selected = @()
    foreach ($file in @($Files)) {
        if ($null -eq $file) { continue }
        $mode = if ($file.Mode) { $file.Mode } else { $Modes[$file.Path] }
        if ($mode -and $mode -ne '100644' -and $mode -ne '100755') { continue }
        if (Test-NormaExcludedName $file.Path $rules) { continue }
        $selected += $file
    }
    return $selected
}

function Test-NormaBinary {
    param([byte[]]$Bytes)
    $limit = [math]::Min($Bytes.Length, 8000)
    for ($i = 0; $i -lt $limit; $i++) { if ($Bytes[$i] -eq 0) { return $true } }
    return $false
}

function Limit-NormaPart {
    param([byte[]]$Bytes)
    if ($null -eq $Bytes) { return $null }
    if ($Bytes.Length -le $script:NormaPartBytes) { return , $Bytes }
    $capped = New-Object byte[] $script:NormaPartBytes
    [Array]::Copy($Bytes, $capped, $script:NormaPartBytes)
    return , $capped
}

function Add-NormaFileContent {
    param($Files, [string]$Root, [string]$Source)
    $specs = @()
    foreach ($file in @($Files)) {
        $base = if ($file.OldPath) { $file.OldPath } else { $file.Path }
        $specs += ('HEAD:' + $base)
        if ($Source -eq 'index') { $specs += (':' + $file.Path) }
    }
    $blobs = Read-NormaBlobSet $Root $specs
    $loaded = @()
    foreach ($file in @($Files)) {
        $bytes = if ($Source -eq 'index') { $blobs[(':' + $file.Path)] } else { Read-NormaDiskFile $Root $file.Path }
        if ($null -eq $bytes -or (Test-NormaBinary $bytes)) { continue }
        $basePath = if ($file.OldPath) { $file.OldPath } else { $file.Path }
        $file.New = $bytes
        $file.Base = $blobs[('HEAD:' + $basePath)]
        $loaded += $file
    }
    return $loaded
}

# Reads many blobs with two git calls (the size check, then the content) in place of one git process for each:
# a process costs about 0.1 s on Windows. A blob over the cap or a name with a line break is read alone.
function Read-NormaBlobSet {
    param([string]$Root, [string[]]$Specs)
    $blobs = @{}
    $unique = @($Specs | Select-Object -Unique)
    $small = @()
    $check = Invoke-NormaGit $Root @('cat-file', '--batch-check') -StdinText (($unique -join "`n") + "`n")
    $lines = if ($check.ExitCode -eq 0) { @((ConvertFrom-NormaGitByte $check.Bytes) -split "`n") } else { @() }
    for ($i = 0; $i -lt $unique.Count; $i++) {
        $line = if ($i -lt $lines.Count) { $lines[$i].TrimEnd("`r") } else { '' }
        if ($unique[$i] -match '[\r\n]' -or -not $line) { $blobs[$unique[$i]] = Limit-NormaPart (Read-NormaBlob $Root $unique[$i]) }
        elseif ($line -match ' blob (\d+)$' -and [long]$Matches[1] -le $script:NormaPartBytes) { $small += $unique[$i] }
        elseif ($line -match ' blob \d+$') { $blobs[$unique[$i]] = Limit-NormaPart (Read-NormaBlob $Root $unique[$i]) }
        else { $blobs[$unique[$i]] = $null }
    }
    Read-NormaBlobContent -Root $Root -Small $small -Blobs $blobs
    return $blobs
}

# Fills $Blobs with the content of the blobs of $Small (all at most the cap): git writes "oid blob size", the bytes, a line break.
function Read-NormaBlobContent {
    param([string]$Root, [string[]]$Small, $Blobs)
    if ($Small.Count -eq 0) { return }
    $result = Invoke-NormaGit $Root @('cat-file', '--batch') -StdinText (($Small -join "`n") + "`n")
    $bytes = $result.Bytes
    $position = 0
    foreach ($spec in $Small) {
        $end = if ($result.ExitCode -eq 0) { [Array]::IndexOf($bytes, [byte]10, $position) } else { -1 }
        $size = if ($end -gt 0) { [long](([System.Text.Encoding]::ASCII.GetString($bytes, $position, $end - $position)) -split ' ')[-1] } else { -1 }
        if ($size -lt 0 -or $end + 1 + $size -gt $bytes.Length) { $Blobs[$spec] = Limit-NormaPart (Read-NormaBlob $Root $spec); continue }
        $content = New-Object byte[] $size
        [Array]::Copy($bytes, $end + 1, $content, 0, $size)
        $Blobs[$spec] = $content
        $position = $end + 1 + $size + 1
    }
}

function Read-NormaDiskFile {
    param([string]$Root, [string]$Path)
    try {
        $full = Join-Path $Root $Path
        # A link on disk can point to a file outside the repository.
        if ((Get-Item -LiteralPath $full -Force).Attributes -band [System.IO.FileAttributes]::ReparsePoint) { return $null }
        return , (Read-NormaFilePrefix $full)
    } catch { return $null }
}

function Read-NormaFilePrefix {
    param([string]$Full)
    $stream = [System.IO.File]::OpenRead($Full)
    try {
        $buffer = New-Object byte[] ([math]::Min($stream.Length, $script:NormaPartBytes))
        $count = 0
        while ($count -lt $buffer.Length) {
            $read = $stream.Read($buffer, $count, $buffer.Length - $count)
            if ($read -le 0) { break }
            $count += $read
        }
        if ($count -lt $buffer.Length) { [Array]::Resize([ref]$buffer, $count) }
        return , $buffer
    } finally { $stream.Dispose() }
}

function Test-NormaBatchFull {
    param($Current, [int]$Size, [int]$Length)
    if ($Current.Count -ge $script:NormaBatchFiles) { return $true }
    return ($Current.Count -gt 0 -and $Size + $Length -gt $script:NormaBatchBytes)
}

function Split-NormaBatch {
    param($Files)
    $batches = @(); $current = @(); $size = 0
    foreach ($file in @($Files)) {
        $length = $file.New.Length
        if ($length -gt $script:NormaBatchBytes) {
            if ($current.Count -gt 0) { $batches += , $current; $current = @(); $size = 0 }
            $batches += , @($file)
            continue
        }
        if (Test-NormaBatchFull -Current $current -Size $size -Length $length) {
            $batches += , $current; $current = @(); $size = 0
        }
        $current += $file
        $size += $length
    }
    if ($current.Count -gt 0) { $batches += , $current }
    return $batches
}
