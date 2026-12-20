# The time limits of the design checklist (item 13) for the PowerShell hook on Windows PowerShell 5.1.
#   preToolUse for a command that is not a commit: at most 1.0 s (median of 5 runs)
#   userPromptSubmitted in a repository with 10000 files: at most 2 s (median of 3 runs)
#   agentStop with 20 changed files (the local work, the stub answers at once): at most 3 s (the first run)
#   managed install (QSA-2927): the stand-down path of the plugin copy, with a 1.5 MB input too, and the non-commit
#   preToolUse take at most 50 ms more than the QSA-2921 hook (median of 10 runs, same machine, same input)
BeforeAll {
    . (Join-Path $PSScriptRoot 'helpers\Repo.ps1')

    function Get-MedianSeconds {
        param($Stub, [string]$HookEvent, $InputObject, [string]$Data, [int]$Runs)
        $times = @(1..$Runs | ForEach-Object { (Invoke-NormaScript $Stub $HookEvent $InputObject $Data).Seconds } | Sort-Object)
        return $times[[int][math]::Floor(($Runs - 1) / 2)]
    }

    function Invoke-Login {
        param($Stub, [string]$Repo, [string]$Data)
        Set-Content -LiteralPath (Join-Path $Repo 'login.py') -Value 'print(3)'
        Invoke-TestGit $Repo @('add', 'login.py')
        $payload = @{ sessionId = 's1'; cwd = $Repo; toolCallId = 'call-1'; toolName = 'powershell'; toolArgs = @{ command = 'git commit -m x' } }
        [void](Invoke-NormaScript $Stub 'preToolUse' $payload $Data)
        Invoke-StubControl $Stub '/_stub/approve'
        Start-Sleep -Milliseconds 1200
        [void](Invoke-NormaScript $Stub 'preToolUse' $payload $Data)
        Invoke-TestGit $Repo @('reset', '-q')
        Remove-Item -LiteralPath (Join-Path $Repo 'login.py') -Force
    }

    # The scripts of the QSA-2921 commit, the baseline of the managed install. $null when the history has no such commit.
    function New-BaselineCopy {
        $ref = if ($env:NORMA_BASELINE_REF) { $env:NORMA_BASELINE_REF } else { 'cb2dda6' }
        $root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
        & git -C $root cat-file -e ($ref + '^{commit}') 2> $null
        if ($LASTEXITCODE -ne 0) { return $null }
        $folder = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-baseline-' + [guid]::NewGuid().ToString('N'))
        [void][System.IO.Directory]::CreateDirectory($folder)
        $archive = Join-Path $folder 'baseline.zip'
        & git -C $root archive --format=zip -o $archive $ref scripts plugin.json config
        Expand-Archive -LiteralPath $archive -DestinationPath $folder -Force
        return $folder
    }

    function Get-MedianSecondsOf {
        param($Stub, $InputObject, [string]$Data, [int]$Runs, [string]$ScriptRoot)
        $times = @(1..$Runs | ForEach-Object { (Invoke-NormaScript $Stub 'preToolUse' $InputObject $Data @{} $ScriptRoot).Seconds } | Sort-Object)
        return $times[[int][math]::Floor(($Runs - 1) / 2)]
    }

    function New-FakeGit {
        param([string]$Mode)
        $folder = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-fakegit-' + [guid]::NewGuid().ToString('N'))
        [void][System.IO.Directory]::CreateDirectory($folder)
        $real = (Get-Command git -CommandType Application | Select-Object -First 1).Source
        $lines = @('@echo off')
        if ($Mode -eq 'All') { $lines += 'ping -n 120 127.0.0.1 > nul' }
        else { $lines += 'echo %* | findstr /c:"hash-object" > nul && (ping -n 120 127.0.0.1 > nul & exit /b 0)'; $lines += ('"' + $real + '" %*') }
        [System.IO.File]::WriteAllText((Join-Path $folder 'git.bat'), (($lines -join "`r`n") + "`r`n"), (New-Object System.Text.ASCIIEncoding))
        return $folder
    }
}

Describe 'the time limits of the PowerShell hook' -Tag 'Performance' {
    BeforeEach {
        $script:Stub = Start-TestStub
        $script:Data = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-data-' + [guid]::NewGuid().ToString('N'))
        $script:Repo = New-TestRepo
    }

    AfterEach {
        Stop-TestStub $script:Stub
        Remove-Item -LiteralPath $script:Repo -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'preToolUse for a command that is not a commit takes at most 1.0 s' {
        $payload = @{ sessionId = 's1'; cwd = $Repo; toolCallId = 'call-1'; toolName = 'powershell'; toolArgs = @{ command = 'Get-ChildItem' } }
        $seconds = Get-MedianSeconds $Stub 'preToolUse' $payload $Data 5
        Write-Host ('median: {0:N2} s' -f $seconds)
        $seconds | Should -BeLessOrEqual 1.0
    }

    It 'userPromptSubmitted in a repository with 10000 files takes at most 2 s' {
        foreach ($n in 0..9999) {
            $folder = Join-Path $Repo ('big\d{0:D2}' -f ($n % 100))
            if (-not (Test-Path -LiteralPath $folder)) { [void][System.IO.Directory]::CreateDirectory($folder) }
            [System.IO.File]::WriteAllText((Join-Path $folder ('f{0:D5}.py' -f $n)), "value = $n`n")
        }
        Invoke-TestGit $Repo @('add', '-A')
        Invoke-TestGit $Repo @('commit', '-q', '-m', 'big')
        Invoke-Login $Stub $Repo $Data
        [System.IO.File]::WriteAllText((Join-Path $Repo 'big\d00\f00000.py'), "value = 1`n")
        $payload = @{ sessionId = 's1'; cwd = $Repo; prompt = 'p' }
        $seconds = Get-MedianSeconds $Stub 'userPromptSubmitted' $payload $Data 3
        Write-Host ('median: {0:N2} s' -f $seconds)
        $seconds | Should -BeLessOrEqual 2.0
    }

    It 'agentStop with 20 changed files takes at most 3 s' {
        foreach ($n in 1..20) { Set-Content -LiteralPath (Join-Path $Repo "file$n.py") -Value 'value = 0' }
        Invoke-TestGit $Repo @('add', '-A')
        Invoke-TestGit $Repo @('commit', '-q', '-m', 'files')
        Invoke-Login $Stub $Repo $Data
        [void](Invoke-NormaScript $Stub 'userPromptSubmitted' @{ sessionId = 's1'; cwd = $Repo; prompt = 'p' } $Data)
        foreach ($n in 1..20) { Set-Content -LiteralPath (Join-Path $Repo "file$n.py") -Value "value = $n" }
        $result = Invoke-NormaScript $Stub 'agentStop' @{ sessionId = 's1'; cwd = $Repo; stopHookActive = $false } $Data
        Write-Host ('first run: {0:N2} s' -f $result.Seconds)
        $result.Seconds | Should -BeLessOrEqual 3.0
        @(Get-StubLog $Stub | Where-Object { $_.kind -eq 'hook' -and $_.event -eq 'agent-stop' }).Count | Should -BeGreaterThan 0
    }

    # A git.bat first on the PATH of the hook. Mode All hangs at every call; mode Stdin hangs at hash-object and never reads its stdin.
    It 'a git that hangs gives the progress line and {} at the end of the turn before 60 s' {
        $fake = New-FakeGit 'All'
        $result = Invoke-NormaScript $Stub 'agentStop' @{ sessionId = 's1'; cwd = $Repo; stopHookActive = $false } $Data @{ PATH = ($fake + ';' + $env:PATH) }
        Write-Host ('agentStop with a hung git: {0:N1} s' -f $result.Seconds)
        $result.ExitCode | Should -Be 0
        $result.Seconds | Should -BeLessThan 55
        $result.Output[0] | Should -BeLike '{"type":"progress"*'
        $result.Output[0] | Should -BeLike '*not available*'
        $result.Output[-1] | Should -BeExactly '{}'
    }

    It 'a git that never reads its stdin does not hold userPromptSubmitted past its limit (10000 paths)' {
        foreach ($n in 0..9999) {
            $folder = Join-Path $Repo ('big\d{0:D2}' -f ($n % 100))
            if (-not (Test-Path -LiteralPath $folder)) { [void][System.IO.Directory]::CreateDirectory($folder) }
            [System.IO.File]::WriteAllText((Join-Path $folder ('f{0:D5}.py' -f $n)), "value = $n`n")
        }
        Invoke-TestGit $Repo @('add', '-A')
        Invoke-TestGit $Repo @('commit', '-q', '-m', 'big')
        Invoke-Login $Stub $Repo $Data
        # Every file is dirty, so the paths that go to hash-object are far above the size of a pipe.
        Get-ChildItem -LiteralPath (Join-Path $Repo 'big') -Recurse -File | ForEach-Object { [System.IO.File]::AppendAllText($_.FullName, "changed`n") }
        $fake = New-FakeGit 'Stdin'
        $result = Invoke-NormaScript $Stub 'userPromptSubmitted' @{ sessionId = 's1'; cwd = $Repo; prompt = 'p' } $Data @{ PATH = ($fake + ';' + $env:PATH) }
        Write-Host ('userPromptSubmitted with a git that ignores stdin: {0:N1} s' -f $result.Seconds)
        $result.ExitCode | Should -Be 0
        $result.Seconds | Should -BeLessThan 55
        $result.Output[-1] | Should -BeExactly '{}'
    }
}

Describe 'the time of the plugin copy against the QSA-2921 baseline' -Tag 'Performance', 'RequiresAdmin' {
    BeforeAll {
        $script:PolicyFolder = 'C:\ProgramData\GitHub\Copilot\policy.d'
        $script:PolicyFile = Join-Path $PolicyFolder 'norma.json'
        $script:KeepGitHub = Test-Path 'C:\ProgramData\GitHub'
        $script:KeepNorma = Test-Path 'C:\ProgramData\Norma'
        $script:Baseline = New-BaselineCopy
        $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    }

    BeforeEach {
        $script:Stub = Start-TestStub
        $script:Data = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-data-' + [guid]::NewGuid().ToString('N'))
        $script:Repo = New-TestRepo
    }

    AfterEach {
        Stop-TestStub $script:Stub
        Remove-Item -LiteralPath $PolicyFile -Force -ErrorAction SilentlyContinue
        if (-not $KeepGitHub) { Remove-Item -LiteralPath 'C:\ProgramData\GitHub' -Recurse -Force -ErrorAction SilentlyContinue }
        if (-not $KeepNorma) { Remove-Item -LiteralPath 'C:\ProgramData\Norma' -Recurse -Force -ErrorAction SilentlyContinue }
        Remove-Item -LiteralPath $script:Repo -Recurse -Force -ErrorAction SilentlyContinue
    }

    AfterAll {
        if ($Baseline) { Remove-Item -LiteralPath $Baseline -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'a non-commit preToolUse takes at most 50 ms more than the QSA-2921 hook' {
        if (-not $Baseline) { Set-ItResult -Skipped -Because 'the history has no QSA-2921 commit'; return }
        $payload = @{ sessionId = 's1'; cwd = $Repo; toolCallId = 'call-1'; toolName = 'powershell'; toolArgs = @{ command = 'Get-ChildItem' } }
        $before = Get-MedianSecondsOf $Stub $payload $Data 10 $Baseline
        $after = Get-MedianSecondsOf $Stub $payload $Data 10 $Root
        Write-Host ('baseline: {0:N3} s, now: {1:N3} s' -f $before, $after)
        $after | Should -BeLessOrEqual ($before + 0.05)
    }

    It 'the stand-down path takes at most 50 ms more than the QSA-2921 hook, also with an input above 1 MB' {
        if (-not $Baseline) { Set-ItResult -Skipped -Because 'the history has no QSA-2921 commit'; return }
        $large = @{ sessionId = 's1'; cwd = $Repo; toolCallId = 'call-1'; toolName = 'powershell'; toolArgs = @{ command = ('echo ' + ('a' * 1500000)) } }
        $before = Get-MedianSecondsOf $Stub $large $Data 10 $Baseline
        foreach ($folder in @('C:\ProgramData\GitHub', 'C:\ProgramData\GitHub\Copilot', $PolicyFolder, 'C:\ProgramData\Norma', 'C:\ProgramData\Norma\copilot', 'C:\ProgramData\Norma\copilot\scripts')) {
            [void][System.IO.Directory]::CreateDirectory($folder)
            & icacls.exe $folder /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
        }
        [System.IO.File]::WriteAllText($PolicyFile, '{"version":1}', (New-Object System.Text.UTF8Encoding($false)))
        $after = Get-MedianSecondsOf $Stub $large $Data 10 $Root
        Write-Host ('baseline: {0:N3} s, stand-down: {1:N3} s' -f $before, $after)
        $after | Should -BeLessOrEqual ($before + 0.05)
    }
}
