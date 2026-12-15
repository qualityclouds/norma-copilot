# The credential and the device-flow state of the user. Windows: DPAPI, user scope (D8). One file per issuer.

function Get-NormaIssuerKey {
    param([string]$Issuer)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $hash = $sha.ComputeHash($script:NormaUtf8.GetBytes($Issuer))
    return (($hash | Select-Object -First 6 | ForEach-Object { $_.ToString('x2') }) -join '')
}

function Protect-NormaText {
    param([string]$Text)
    Add-Type -AssemblyName System.Security
    return [System.Security.Cryptography.ProtectedData]::Protect($script:NormaUtf8.GetBytes($Text), $null, 'CurrentUser')
}

function Unprotect-NormaText {
    param([byte[]]$Bytes)
    try {
        Add-Type -AssemblyName System.Security
        return $script:NormaUtf8.GetString([System.Security.Cryptography.ProtectedData]::Unprotect($Bytes, $null, 'CurrentUser'))
    } catch {
        return $null
    }
}

function ConvertTo-NormaPairText {
    param($Pairs)
    return (($Pairs.Keys | Sort-Object | ForEach-Object { $_ + '=' + $Pairs[$_] }) -join "`n")
}

function ConvertFrom-NormaPairText {
    param([string]$Text)
    $pairs = @{}
    foreach ($line in ($Text -split "`n")) {
        $at = $line.IndexOf('=')
        if ($at -gt 0) { $pairs[$line.Substring(0, $at)] = $line.Substring($at + 1).Trim() }
    }
    return $pairs
}

function Save-NormaProtectedPair {
    param([string]$Name, $Pairs)
    $folder = Get-NormaSecretFolder
    if (-not (Test-Path -LiteralPath $folder)) { [void][System.IO.Directory]::CreateDirectory($folder) }
    [System.IO.File]::WriteAllBytes((Join-Path $folder $Name), (Protect-NormaText (ConvertTo-NormaPairText $Pairs)))
}

function Read-NormaProtectedPair {
    param([string]$Name)
    $path = Join-Path (Get-NormaSecretFolder) $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    $text = Unprotect-NormaText ([System.IO.File]::ReadAllBytes($path))
    if (-not $text) { return $null }
    return (ConvertFrom-NormaPairText $text)
}

function Clear-NormaProtectedPair {
    param([string]$Name)
    $path = Join-Path (Get-NormaSecretFolder) $Name
    if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue }
}

function Read-NormaCredential {
    param([string]$Issuer)
    $pairs = Read-NormaProtectedPair ('credential-' + (Get-NormaIssuerKey $Issuer) + '.bin')
    if ($pairs -and $pairs.refresh_token) { return $pairs }
    return $null
}

function Save-NormaCredential {
    param([string]$Issuer, $Pairs)
    Save-NormaProtectedPair ('credential-' + (Get-NormaIssuerKey $Issuer) + '.bin') $Pairs
}

function Clear-NormaCredential {
    param([string]$Issuer)
    Clear-NormaProtectedPair ('credential-' + (Get-NormaIssuerKey $Issuer) + '.bin')
}

function Read-NormaDeviceState {
    param([string]$Issuer)
    return (Read-NormaProtectedPair ('device-' + (Get-NormaIssuerKey $Issuer) + '.bin'))
}

function Save-NormaDeviceState {
    param([string]$Issuer, $Pairs)
    Save-NormaProtectedPair ('device-' + (Get-NormaIssuerKey $Issuer) + '.bin') $Pairs
}

function Clear-NormaDeviceState {
    param([string]$Issuer)
    Clear-NormaProtectedPair ('device-' + (Get-NormaIssuerKey $Issuer) + '.bin')
}

function Use-NormaRefreshLock {
    param([scriptblock]$Action)
    $folder = Get-NormaSecretFolder
    if (-not (Test-Path -LiteralPath $folder)) { [void][System.IO.Directory]::CreateDirectory($folder) }
    $stream = $null
    $until = [datetime]::UtcNow.AddSeconds([math]::Min(10, (Get-NormaSecondsLeft) / 4))
    while ($null -eq $stream -and [datetime]::UtcNow -lt $until) {
        try { $stream = New-Object System.IO.FileStream((Join-Path $folder 'refresh.lock'), 'OpenOrCreate', 'ReadWrite', 'None') } catch { Start-Sleep -Milliseconds 100 }
    }
    if ($null -eq $stream) { return $null }
    try { return (& $Action) } finally { $stream.Dispose() }
}

function Get-NormaInstallationId {
    $path = Join-Path (Get-NormaSecretFolder) 'installation_id'
    if (Test-Path -LiteralPath $path) { return ([System.IO.File]::ReadAllText($path)).Trim() }
    $id = [guid]::NewGuid().ToString()
    [void][System.IO.Directory]::CreateDirectory((Get-NormaSecretFolder))
    [System.IO.File]::WriteAllText($path, $id)
    return $id
}

function Read-NormaWhenUnchecked {
    $path = Join-Path (Get-NormaSecretFolder) 'when_unchecked'
    if (-not (Test-Path -LiteralPath $path)) { return 'allow' }
    $value = ([System.IO.File]::ReadAllText($path)).Trim()
    if ($value -eq 'refuse') { return 'refuse' }
    return 'allow'
}

function Save-NormaWhenUnchecked {
    param([string]$Value)
    if ($Value -ne 'allow' -and $Value -ne 'refuse') { return }
    [void][System.IO.Directory]::CreateDirectory((Get-NormaSecretFolder))
    [System.IO.File]::WriteAllText((Join-Path (Get-NormaSecretFolder) 'when_unchecked'), $Value)
}
