# Which files go to Norma (F-68, F-69), and how they are grouped in batches (the limits of the server).

$script:NormaBatchFiles = 20
$script:NormaBatchBytes = 65536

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

function Add-NormaFileContent {
    param($Files, [string]$Root, [string]$Source)
    $loaded = @()
    foreach ($file in @($Files)) {
        $bytes = if ($Source -eq 'index') { Read-NormaBlob $Root (':' + $file.Path) } else { Read-NormaDiskFile $Root $file.Path }
        if ($null -eq $bytes -or (Test-NormaBinary $bytes)) { continue }
        $basePath = if ($file.OldPath) { $file.OldPath } else { $file.Path }
        $file.New = $bytes
        $file.Base = Read-NormaBlob $Root ('HEAD:' + $basePath)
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
        return , [System.IO.File]::ReadAllBytes($full)
    } catch { return $null }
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
        if (Test-NormaBatchFull $current $size $length) {
            $batches += , $current; $current = @(); $size = 0
        }
        $current += $file
        $size += $length
    }
    if ($current.Count -gt 0) { $batches += , $current }
    return $batches
}
