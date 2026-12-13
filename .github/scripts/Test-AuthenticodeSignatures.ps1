<#
.SYNOPSIS
Fails when a PowerShell file has no valid Authenticode signature with a timestamp, or when the
signer is not the expected Quality Clouds certificate (code-signing R1 and R3).
.PARAMETER Path
One or more directories that are searched for files.
.PARAMETER ExpectedThumbprint
Thumbprint of the Quality Clouds code-signing certificate (repository variable CODE_SIGNING_THUMBPRINT).
A valid signature of any other certificate fails. Spaces and case are ignored.
.PARAMETER Filter
File name filters. Default is *.ps1 and *.psm1.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string[]]$Path,
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$ExpectedThumbprint,
    [string[]]$Filter = @('*.ps1', '*.psm1')
)

$ErrorActionPreference = 'Stop'

function Get-SignatureProblem {
    param([string]$File, [string]$Thumbprint)
    $signature = Get-AuthenticodeSignature -FilePath $File
    if ($signature.Status -ne 'Valid') {
        return "signature status is $($signature.Status)"
    }
    if ($null -eq $signature.TimeStamperCertificate) {
        return 'signature has no timestamp'
    }
    $signer = $signature.SignerCertificate.Thumbprint
    if ($signer -ne ($Thumbprint -replace '\s', '').ToUpperInvariant()) {
        return "signer thumbprint is $signer, not the expected certificate"
    }
    return $null
}

function Get-TargetFile {
    param([string[]]$Directory, [string[]]$Pattern)
    foreach ($item in $Pattern) {
        Get-ChildItem -Path $Directory -Filter $item -Recurse -File
    }
}

function Get-SignatureReport {
    param([string[]]$Directory, [string[]]$Pattern, [string]$Thumbprint)
    $report = @()
    foreach ($file in Get-TargetFile -Directory $Directory -Pattern $Pattern) {
        $reason = Get-SignatureProblem -File $file.FullName -Thumbprint $Thumbprint
        if ($reason) { $report += "$($file.FullName): $reason" }
    }
    return $report
}

$problems = @(Get-SignatureReport -Directory $Path -Pattern $Filter -Thumbprint $ExpectedThumbprint)
$problems | ForEach-Object { Write-Output $_ }
if ($problems.Count -gt 0) { exit 1 }
exit 0
