# Entry point of the Norma hooks for Windows PowerShell 5.1: norma-hook.ps1 <event> [policy].
# The second argument is "policy" in the commands of the managed policy hook file, and empty in the plugin.
# It catches every error, prints exactly one final JSON object and always exits 0 (D14b).
param([string]$HookEvent, [string]$Copy)

$ErrorActionPreference = 'Stop'
$script:NormaRoot = Split-Path -Parent $PSScriptRoot
$script:NormaCopy = $Copy
$script:NormaCrashAnswer = $null
$script:NormaLastError = $null
$output = @()
try {
    foreach ($module in (Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'lib') -Filter '*.ps1')) { . $module.FullName }
    $output = @(Invoke-NormaHook -HookEvent $HookEvent)
} catch {
    $script:NormaLastError = $_.Exception.GetType().Name + ': ' + $_.Exception.Message + ' (' + [System.IO.Path]::GetFileName([string]$_.InvocationInfo.ScriptName) + ':' + $_.InvocationInfo.ScriptLineNumber + ')'
    $output = @()
}
if ($HookEvent -ne 'status') {
    $progressPattern = '^\{\s*"type"\s*:\s*"progress"' # the server writes a space after the colon
    $lines = @($output | ForEach-Object { [string]$_ } | Where-Object { $_.StartsWith('{') })
    $progress = @($lines | Where-Object { $_ -match $progressPattern })
    $finals = @($lines | Where-Object { $_ -notmatch $progressPattern })
    $final = if ($finals.Count -gt 0) { $finals[$finals.Count - 1] } elseif ($script:NormaCrashAnswer) { $script:NormaCrashAnswer } else { '{}' }
    $output = $progress + $final
}
if ($script:NormaLastError) {
    try {
        $folder = if ($env:COPILOT_PLUGIN_DATA) { $env:COPILOT_PLUGIN_DATA } else { Join-Path $env:LOCALAPPDATA 'Norma\copilot' }
        [void][System.IO.Directory]::CreateDirectory($folder)
        [System.IO.File]::WriteAllText((Join-Path $folder 'last-error.txt'), $script:NormaLastError)
    } catch { $script:NormaLastError = $null }
}
try {
    $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes((($output | Where-Object { $_ }) -join "`n") + "`n")
    $stream = [Console]::OpenStandardOutput()
    $stream.Write($bytes, 0, $bytes.Length)
    $stream.Flush()
} catch { [Console]::Out.WriteLine('{}') }
exit 0
