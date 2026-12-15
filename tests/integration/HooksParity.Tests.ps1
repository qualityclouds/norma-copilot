# Integration tests of norma-hook.ps1 that the bash suite (hooks.bats) also has: model, rename, batches, 401,
# concurrent refresh, remote forms and the slow server. Same stub, same expectations.
BeforeAll {
    . (Join-Path $PSScriptRoot 'helpers\Repo.ps1')
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:Utf8 = New-Object System.Text.UTF8Encoding($false)
    $script:HelperPath = Join-Path $PSScriptRoot 'helpers\Repo.ps1'

    function Get-CommitInput {
        param($Repo, [string]$Command = 'git commit -m x', $Extra = @{})
        $result = @{ sessionId = 's1'; cwd = $Repo; toolCallId = 'call-1'; toolName = 'powershell'; toolArgs = @{ command = $Command } }
        foreach ($key in $Extra.Keys) { $result[$key] = $Extra[$key] }
        return $result
    }

    function Get-HookLog {
        return @(Get-StubLog $Stub | Where-Object { $_.kind -eq 'hook' })
    }

    function Get-LogField {
        param($Entry, [string]$Name)
        foreach ($pair in $Entry.fields) { if ($pair[0] -eq $Name) { return [string]$pair[1] } }
        return $null
    }

    function ConvertFrom-PathPart {
        param([string]$Base64)
        return $Utf8.GetString([Convert]::FromBase64String($Base64))
    }

    function Invoke-DeviceLogin {
        [void](Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data)
        Invoke-StubControl $Stub '/_stub/approve'
        Start-Sleep -Milliseconds 1200
    }

    function Invoke-AgentStopWithLogin {
        param([string]$Folder)
        $stop = @{ sessionId = 's1'; cwd = $Folder }
        [void](Invoke-NormaScript $Stub 'agentStop' $stop $Data)
        Invoke-StubControl $Stub '/_stub/approve'
        Start-Sleep -Milliseconds 1200
        return (Invoke-NormaScript $Stub 'agentStop' $stop $Data)
    }
}

Describe 'norma-hook.ps1 parity with the bash hook' -Tag 'Integration' {
    BeforeEach {
        $script:Stub = Start-TestStub
        $script:Data = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-data-' + [guid]::NewGuid().ToString('N'))
        $script:Repo = New-TestRepo
    }

    AfterEach {
        Stop-TestStub $script:Stub
    }

    It 'sends the model of the line of the same toolCallId' {
        $log = Join-Path $Data 'events.jsonl'
        [void][System.IO.Directory]::CreateDirectory($Data)
        Copy-Item -LiteralPath (Join-Path $Root 'tests\fixtures\transcripts\two-calls.jsonl') -Destination $log
        Set-Content -LiteralPath (Join-Path $Repo 'app.py') -Value 'print(2)'
        Invoke-TestGit $Repo @('add', 'app.py')
        Invoke-DeviceLogin
        [void](Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo 'git commit -m x' @{ transcriptPath = $log }) $Data)
        Get-LogField (Get-HookLog)[0] 'model' | Should -BeExactly 'claude-sonnet-4.5'
    }

    It 'sends the old path of a rename as base' {
        Invoke-TestGit $Repo @('mv', 'app.py', 'renamed.py')
        Invoke-DeviceLogin
        [void](Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data)
        $file = @((Get-HookLog)[0].files)[0]
        ConvertFrom-PathPart $file.path | Should -BeExactly 'renamed.py'
        ConvertFrom-PathPart $file.base | Should -BeLike 'print(1)*'
    }

    It 'makes 2 batches with one hook_call_id for 25 changed files' {
        1..25 | ForEach-Object { Set-Content -LiteralPath (Join-Path $Repo "f$_.py") -Value "v = $_" }
        Invoke-TestGit $Repo @('add', '.')
        Invoke-TestGit $Repo @('commit', '-q', '-m', 'many')
        [void](Invoke-NormaScript $Stub 'userPromptSubmitted' @{ sessionId = 's1'; cwd = $Repo; prompt = 'go' } $Data)
        1..25 | ForEach-Object { Set-Content -LiteralPath (Join-Path $Repo "f$_.py") -Value "v = ${_}0" }
        [void](Invoke-AgentStopWithLogin $Repo)
        $log = Get-HookLog
        $log.Count | Should -Be 2
        @($log | ForEach-Object { Get-LogField $_ 'hook_call_id' } | Sort-Object -Unique).Count | Should -Be 1
        (@($log | ForEach-Object { @($_.files).Count }) -join ',') | Should -BeExactly '20,5'
    }

    It 'stops at the first batch that blocks: one hook call is one correction' {
        10..34 | ForEach-Object { Set-Content -LiteralPath (Join-Path $Repo "f$_.py") -Value "v = $_" }
        Invoke-TestGit $Repo @('add', '.')
        Invoke-TestGit $Repo @('commit', '-q', '-m', 'many')
        [void](Invoke-NormaScript $Stub 'userPromptSubmitted' @{ sessionId = 's1'; cwd = $Repo; prompt = 'go' } $Data)
        10..34 | ForEach-Object { Set-Content -LiteralPath (Join-Path $Repo "f$_.py") -Value "token = `"NORMA_TEST_SECRET_$_`"" }
        $result = Invoke-AgentStopWithLogin $Repo
        @(Get-HookLog).Count | Should -Be 1
        @($result.Output | Where-Object { $_ -match '"decision"' }).Count | Should -Be 1
    }

    It 'makes 1 batch for 3 files of 30 KB' {
        1..3 | ForEach-Object { [System.IO.File]::WriteAllText((Join-Path $Repo "big$_.py"), ('a' * 30000)) }
        Invoke-TestGit $Repo @('add', '.')
        Invoke-DeviceLogin
        [void](Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data)
        $log = @(Get-HookLog)
        $log.Count | Should -Be 1
        @($log[0].files).Count | Should -Be 3
    }

    It 'passes a progress line of the server to the developer' {
        Set-Content -LiteralPath (Join-Path $Repo 'app.py') -Value 'print(2)'
        Invoke-TestGit $Repo @('add', 'app.py')
        Invoke-DeviceLogin
        Invoke-StubControl $Stub '/_stub/config' @{ mode = 'unchecked' }
        $result = Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data
        ($result.Output -join "`n") | Should -BeLike '*Norma: Norma is not available. 1 file is not checked.*'
        $result.Output[-1] | Should -BeExactly '{}'
    }

    It 'clears the credential on a 401 and starts the device flow again' {
        Set-Content -LiteralPath (Join-Path $Repo 'app.py') -Value 'print(2)'
        Invoke-TestGit $Repo @('add', 'app.py')
        Invoke-DeviceLogin
        [void](Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data)
        Invoke-StubControl $Stub '/_stub/config' @{ mode = '401' }
        $result = Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data
        ($result.Output -join "`n") | Should -BeLike '*Norma: log in to check the code of GitHub Copilot*'
    }

    It 'makes no invalid refresh when two hook calls run at the same time with an expired token' {
        Set-Content -LiteralPath (Join-Path $Repo 'app.py') -Value 'print(2)'
        Invoke-TestGit $Repo @('add', 'app.py')
        Invoke-StubControl $Stub '/_stub/config' @{ expires_in = 1 }
        Invoke-DeviceLogin
        [void](Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data)
        Invoke-StubControl $Stub '/_stub/config' @{ expires_in = 300 }
        $arguments = @($HelperPath, $Stub.Base, (Get-CommitInput $Repo), $Data)
        $work = { param($helper, $base, $commitInput, $data) . $helper; Invoke-NormaScript @{ Base = $base } 'preToolUse' $commitInput $data | Out-Null }
        $jobs = 1..2 | ForEach-Object { Start-Job -ScriptBlock $work -ArgumentList $arguments }
        [void](Wait-Job $jobs -Timeout 120)
        Remove-Job $jobs -Force
        @(Get-StubLog $Stub | Where-Object { $_.kind -eq 'refresh_result' -and $_.result -eq 'invalid_grant' }).Count | Should -Be 0
    }

    It 'sends the remote forms unchanged, and the first remote when there is no origin' {
        Set-Content -LiteralPath (Join-Path $Repo 'app.py') -Value 'print(2)'
        Invoke-TestGit $Repo @('add', 'app.py')
        Invoke-DeviceLogin
        $remotes = 'git@bitbucket.org:acme/demo.git', 'https://dev.azure.com/acme/proj/_git/demo', 'git@ssh.dev.azure.com:v3/acme/proj/demo'
        Invoke-TestGit $Repo @('remote', 'remove', 'origin')
        foreach ($remote in $remotes) {
            Invoke-TestGit $Repo @('remote', 'add', 'upstream', $remote)
            [void](Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data)
            Get-LogField (Get-HookLog)[-1] 'remote_url' | Should -BeExactly $remote
            Invoke-TestGit $Repo @('remote', 'remove', 'upstream')
        }
    }

    It 'answers after about 45 seconds with the not available message when the server is slow' {
        Set-Content -LiteralPath (Join-Path $Repo 'app.py') -Value 'print(2)'
        Invoke-TestGit $Repo @('add', 'app.py')
        Invoke-DeviceLogin
        Invoke-StubControl $Stub '/_stub/config' @{ mode = 'slow'; delay = 60 }
        $result = Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data
        $result.Seconds | Should -BeGreaterThan 40
        $result.Seconds | Should -BeLessThan 55
        ($result.Output -join "`n") | Should -BeLike '*Norma: Norma is not available. 1 file is not checked.*'
        $result.Output[-1] | Should -BeExactly '{}'
    }

    It 'prints the same progress lines and refuse text as the bash hook (F-56, F-52)' {
        Set-Content -LiteralPath (Join-Path $Repo 'app.py') -Value 'print(2)'
        Invoke-TestGit $Repo @('add', 'app.py')
        Invoke-DeviceLogin
        $result = Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data
        $result.Output[0] | Should -BeExactly '{"type":"progress","message":"Norma: checking 1 file..."}'
        foreach ($name in 'b.py', 'c.py') {
            Set-Content -LiteralPath (Join-Path $Repo $name) -Value 'x = 1'
            Invoke-TestGit $Repo @('add', $name)
        }
        Invoke-StubControl $Stub '/_stub/config' @{ when_unchecked = 'refuse' }
        [void](Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data)
        Invoke-StubControl $Stub '/_stub/config' @{ mode = '500' }
        $result = Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data
        $result.Output[0] | Should -BeExactly '{"type":"progress","message":"Norma: Norma is not available. 3 files are not checked."}'
        $result.Output[-1] | Should -BeExactly '{"permissionDecision":"deny","permissionDecisionReason":"Norma is not available. 3 files are not checked.\nYour organization requires a live check before each commit."}'
    }
}
