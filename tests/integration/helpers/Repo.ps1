# Helpers of the integration tests: temporary git repositories and the stub server.

function Invoke-TestGit {
    param([string]$Repo, [string[]]$GitArguments)
    $output = & git -C $Repo -c user.name=t -c user.email=t@example.com -c core.autocrlf=false -c core.safecrlf=false @GitArguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git $GitArguments failed: $output" }
}

function New-TestRepo {
    param([string]$Remote = 'https://github.com/acme/demo.git')
    $path = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-it-' + [guid]::NewGuid().ToString('N'))
    [void][System.IO.Directory]::CreateDirectory($path)
    Invoke-TestGit $path @('init', '-q')
    Set-Content -LiteralPath (Join-Path $path 'app.py') -Value 'print(1)'
    Invoke-TestGit $path @('add', 'app.py')
    Invoke-TestGit $path @('commit', '-q', '-m', 'init')
    if ($Remote) { Invoke-TestGit $path @('remote', 'add', 'origin', $Remote) }
    return $path
}

function Start-TestStub {
    $script = Join-Path $PSScriptRoot '..\..\stub\norma_stub.py'
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = 'python'
    $info.Arguments = '-I "' + (Resolve-Path $script).Path + '" 0'
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.CreateNoWindow = $true
    $process = [System.Diagnostics.Process]::Start($info)
    $port = [int]$process.StandardOutput.ReadLine()
    return @{ Process = $process; Port = $port; Base = "http://127.0.0.1:$port" }
}

function Stop-TestStub {
    param($Stub)
    try { $Stub.Process.Kill() } catch { Write-Verbose 'stub already ended' }
}

function Invoke-StubControl {
    param($Stub, [string]$Path, $Body = @{})
    [void](Invoke-RestMethod -Method Post -Uri ($Stub.Base + $Path) -Body ($Body | ConvertTo-Json) -ContentType 'application/json')
}

function Get-StubLog {
    param($Stub)
    $body = [System.Text.Encoding]::UTF8.GetString((Invoke-WebRequest -UseBasicParsing -Uri ($Stub.Base + '/_stub/log')).RawContentStream.ToArray())
    return @(ConvertFrom-Json $body | ForEach-Object { $_ })
}

function Invoke-NormaScript {
    param($Stub, [string]$HookEvent, $InputObject, [string]$DataDir, [hashtable]$ExtraEnv = @{}, [string]$ScriptRoot = '')
    if (-not $ScriptRoot) { $ScriptRoot = Join-Path $PSScriptRoot '..\..\..' }
    $script = (Resolve-Path (Join-Path $ScriptRoot 'scripts\norma-hook.ps1')).Path
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = 'powershell'
    $info.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $script + '" ' + $HookEvent
    $info.UseShellExecute = $false
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.CreateNoWindow = $true
    $info.EnvironmentVariables['NORMA_API_BASE'] = $Stub.Base
    $info.EnvironmentVariables['NORMA_ISSUER'] = $Stub.Base + '/realms/test'
    $info.EnvironmentVariables['LOCALAPPDATA'] = $DataDir
    $info.EnvironmentVariables['COPILOT_PLUGIN_DATA'] = (Join-Path $DataDir 'plugin-data')
    $info.EnvironmentVariables['NORMA_BROWSER_LOG'] = (Join-Path $DataDir 'browser.log')
    foreach ($key in $ExtraEnv.Keys) { $info.EnvironmentVariables[$key] = $ExtraEnv[$key] }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $process = [System.Diagnostics.Process]::Start($info)
    $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes(($InputObject | ConvertTo-Json -Compress -Depth 5))
    $process.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    $process.StandardInput.Close()
    $text = $process.StandardOutput.ReadToEnd()
    $process.WaitForExit()
    return @{ Output = @($text -split "`n" | Where-Object { $_ }); ExitCode = $process.ExitCode; Seconds = $clock.Elapsed.TotalSeconds }
}
