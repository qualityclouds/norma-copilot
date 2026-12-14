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
    $loaded = @()
    foreach ($file in @($Files)) {
        $bytes = if ($Source -eq 'index') { Limit-NormaPart (Read-NormaBlob $Root (':' + $file.Path)) } else { Read-NormaDiskFile $Root $file.Path }
        if ($null -eq $bytes -or (Test-NormaBinary $bytes)) { continue }
        $basePath = if ($file.OldPath) { $file.OldPath } else { $file.Path }
        $file.New = $bytes
        $file.Base = Limit-NormaPart (Read-NormaBlob $Root ('HEAD:' + $basePath))
        $loaded += $file
    }
    return $loaded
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
