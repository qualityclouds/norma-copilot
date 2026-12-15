# Integration tests of the status command of norma-hook.ps1 (GET /api/v1/plugin/copilot/status).
BeforeAll {
    . (Join-Path $PSScriptRoot 'helpers\Repo.ps1')
}

Describe 'norma-hook.ps1 status' -Tag 'Integration' {
    BeforeEach {
        $script:Stub = Start-TestStub
        $script:Data = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-data-' + [guid]::NewGuid().ToString('N'))
        $script:Repo = New-TestRepo
    }

    AfterEach {
        Stop-TestStub $script:Stub
    }

    It 'prints the local data and makes no call without a credential' {
        $result = Invoke-NormaScript $Stub 'status' @{} $Data
        $result.ExitCode | Should -Be 0
        ($result.Output -join "`n") | Should -BeLike '*Norma login: not logged in*Norma server: not asked (not logged in)*'
        (Get-StubLog $Stub).Count | Should -Be 0
    }

    It 'asks the status endpoint with the token when there is a credential' {
        Set-Content -LiteralPath (Join-Path $Repo 'app.py') -Value 'print(2)'
        Invoke-TestGit $Repo @('add', 'app.py')
        $input = @{ sessionId = 's1'; cwd = $Repo; toolCallId = 'c1'; toolName = 'powershell'; toolArgs = @{ command = 'git commit -m x' } }
        [void](Invoke-NormaScript $Stub 'preToolUse' $input $Data)
        Invoke-StubControl $Stub '/_stub/approve'
        Start-Sleep -Milliseconds 1200
        [void](Invoke-NormaScript $Stub 'preToolUse' $input $Data)
        $result = Invoke-NormaScript $Stub 'status' @{} $Data
        ($result.Output -join "`n") | Should -BeLike '*Norma login: logged in*Norma server: {"account":"dev@example.com","organization":"Acme"}*'
        @(Get-StubLog $Stub | Where-Object { $_.kind -eq 'status' }).Count | Should -Be 1
        @(Get-StubLog $Stub | Where-Object { $_.kind -eq 'status' })[0].remote_url | Should -BeLike 'https://*'  # the status command runs in the current folder, not in $Repo
    }
}
