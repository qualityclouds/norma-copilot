<#
.SYNOPSIS
Fails when a PowerShell file has no valid Authenticode signature with a timestamp.
.PARAMETER Path
One or more directories that are searched for files.
.PARAMETER Filter
File name filters. Default is *.ps1 and *.psm1.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string[]]$Path,
    [string[]]$Filter = @('*.ps1', '*.psm1')
)

$ErrorActionPreference = 'Stop'

function Get-SignatureProblem {
    param([string]$File)
    $signature = Get-AuthenticodeSignature -FilePath $File
    if ($signature.Status -ne 'Valid') {
        return "signature status is $($signature.Status)"
    }
    if ($null -eq $signature.TimeStamperCertificate) {
        return 'signature has no timestamp'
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
    param([string[]]$Directory, [string[]]$Pattern)
    $report = @()
    foreach ($file in Get-TargetFile -Directory $Directory -Pattern $Pattern) {
        $reason = Get-SignatureProblem -File $file.FullName
        if ($reason) { $report += "$($file.FullName): $reason" }
    }
    return $report
}

$problems = @(Get-SignatureReport -Directory $Path -Pattern $Filter)
$problems | ForEach-Object { Write-Output $_ }
if ($problems.Count -gt 0) { exit 1 }
exit 0
