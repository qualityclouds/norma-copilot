# The time limits of the design checklist (item 13) for the PowerShell hook on Windows PowerShell 5.1.
#   preToolUse for a command that is not a commit: at most 1.0 s (median of 5 runs)
#   userPromptSubmitted in a repository with 10000 files: at most 2 s (median of 3 runs)
#   agentStop with 20 changed files (the local work, the stub answers at once): at most 3 s (the first run)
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
}
