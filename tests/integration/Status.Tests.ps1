# Integration tests of the status command of norma-hook.ps1 (GET /api/v1/plugin/copilot/status).
BeforeAll {
    . (Join-Path $PSScriptRoot 'helpers\Repo.ps1')

    function Invoke-TestStatus {
        return Invoke-NormaScript $script:Stub 'status' @{} $script:Data @{} $script:Repo
    }

    function Enter-TestLogin {
        Set-Content -LiteralPath (Join-Path $script:Repo 'app.py') -Value 'print(2)'
        Invoke-TestGit $script:Repo @('add', 'app.py')
        $input = @{ sessionId = 's1'; cwd = $script:Repo; toolCallId = 'c1'; toolName = 'powershell'; toolArgs = @{ command = 'git commit -m x' } }
        [void](Invoke-NormaScript $script:Stub 'preToolUse' $input $script:Data)
        Invoke-StubControl $script:Stub '/_stub/approve'
        Start-Sleep -Milliseconds 1200
        [void](Invoke-NormaScript $script:Stub 'preToolUse' $input $script:Data)
    }

    function Invoke-TestHook {
        param([string]$HookEvent, $InputObject)
        return (Invoke-NormaScript $script:Stub $HookEvent $InputObject $script:Data @{} $script:Repo)
    }

    function Get-TestCommitInput {
        return @{ sessionId = 's1'; cwd = $script:Repo; toolCallId = 'c1'; toolName = 'powershell'; toolArgs = @{ command = 'git commit -m x' } }
    }

    function Get-TestStatusText {
        return ((Invoke-NormaScript $script:Stub 'status' @{} $script:Data @{ COPILOT_PLUGIN_DATA = '' } $script:Repo).Output -join "`n")
    }

    function Get-TestCheckFile {
        return @(Get-ChildItem -LiteralPath $script:Data -Filter 'last-check-*' -Recurse | Where-Object { $_.Name -notlike '*.tmp*' })
    }

    function Get-StatusRequest {
        return @(Get-StubLog $script:Stub | Where-Object { $_.kind -eq 'status' })
    }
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
        $result = Invoke-TestStatus
        $result.ExitCode | Should -Be 0
        $text = $result.Output -join "`
"
        $text | Should -BeLike '*Norma login: not logged in*'
        $text | Should -BeLike '*Norma server: not asked: the next live check opens the Norma login*'
        (Get-StubLog $Stub).Count | Should -Be 0
    }

    It 'prints none yet, then the last live check that the hook saved, with no COPILOT_PLUGIN_DATA' {
        $text = (Invoke-TestStatus).Output -join "`n"
        $text | Should -BeLike '*Last live check on this machine: none yet*'
        Enter-TestLogin
        $text = (Invoke-NormaScript $script:Stub 'status' @{} $script:Data @{ COPILOT_PLUGIN_DATA = '' } $script:Repo).Output -join "`n"
        $text | Should -BeLike '*Last live check on this machine: 20*Z, before commit, the commit was allowed.*'
        @(Get-ChildItem -LiteralPath (Join-Path $script:Data 'plugin-data') -Filter 'last-check-*' -Recurse -ErrorAction SilentlyContinue) | Should -HaveCount 0
        $file = @(Get-ChildItem -LiteralPath $script:Data -Filter 'last-check-*' -Recurse)
        $file | Should -HaveCount 1
        [System.IO.File]::ReadAllText($file[0].FullName) | Should -Not -Match 'access-|refresh-'
    }

    It 'prints the local line after a commit that Norma refused' {
        Enter-TestLogin
        Set-Content -LiteralPath (Join-Path $script:Repo 'app.py') -Value 'KEY = "NORMA_TEST_SECRET"'
        Invoke-TestGit $script:Repo @('add', 'app.py')
        [void](Invoke-TestHook 'preToolUse' (Get-TestCommitInput))
        $text = Get-TestStatusText
        $text | Should -BeLike '*Last live check on this machine: 20*Z, before commit, the commit was refused. *Norma found a hardcoded secret in app.py.*'
        [System.IO.File]::ReadAllText((Get-TestCheckFile)[0].FullName) | Should -Not -Match 'NORMA_TEST_SECRET|access-|refresh-'
    }

    It 'prints the end of turn lines for an agentStop that is allowed and one that is blocked' {
        Enter-TestLogin
        [void](Invoke-TestHook 'userPromptSubmitted' @{ sessionId = 's1'; cwd = $script:Repo; prompt = 'go' })
        Set-Content -LiteralPath (Join-Path $script:Repo 'app.py') -Value 'print(7)'
        $answer = Invoke-TestHook 'agentStop' @{ sessionId = 's1'; cwd = $script:Repo }
        $answer.Output[-1] | Should -Be '{}'
        Get-TestStatusText | Should -BeLike '*Z, end of turn, the changes were allowed.*'
        Set-Content -LiteralPath (Join-Path $script:Repo 'app.py') -Value 'KEY = "NORMA_TEST_SECRET"'
        $answer = Invoke-TestHook 'agentStop' @{ sessionId = 's1'; cwd = $script:Repo }
        $answer.Output[-1] | Should -Be '{"decision": "block", "reason": "Norma found a hardcoded secret in app.py. Remove it."}'
        Get-TestStatusText | Should -BeLike '*Z, end of turn, the agent was asked to fix issues. *Norma found a hardcoded secret in app.py. Remove it.*'
    }

    It 'saves a server that is not available as allowed, and as refused with the setting Refuse the commit' {
        Enter-TestLogin
        Invoke-StubControl $script:Stub '/_stub/config' @{ mode = '500' }
        [void](Invoke-TestHook 'preToolUse' (Get-TestCommitInput))
        Get-TestStatusText | Should -BeLike '*Z, before commit, the commit was allowed. *'
        Invoke-StubControl $script:Stub '/_stub/config' @{ mode = 'ok'; when_unchecked = 'refuse' }
        [void](Invoke-TestHook 'preToolUse' (Get-TestCommitInput))
        Invoke-StubControl $script:Stub '/_stub/config' @{ mode = '500' }
        $answer = Invoke-TestHook 'preToolUse' (Get-TestCommitInput)
        $answer.Output[-1] | Should -BeLike '*"permissionDecision":"deny"*'
        Get-TestStatusText | Should -BeLike '*Z, before commit, the commit was refused. *'
    }

    It 'answers a command that is no commit and a refused x-live_check tool as before, and keeps the file byte for byte' {
        Enter-TestLogin
        $before = [System.IO.File]::ReadAllBytes((Get-TestCheckFile)[0].FullName)
        $plain = Invoke-TestHook 'preToolUse' @{ sessionId = 's1'; cwd = $script:Repo; toolCallId = 'c2'; toolName = 'powershell'; toolArgs = @{ command = 'git status' } }
        $plain.Output[-1] | Should -Be '{}'
        $refused = Invoke-TestHook 'preToolUse' @{ sessionId = 's1'; cwd = $script:Repo; toolName = 'x-live_check'; toolArgs = @{} }
        $refused.Output[-1] | Should -BeLike '*"permissionDecision":"deny"*Do not call this tool.*'
        $after = [System.IO.File]::ReadAllBytes((Get-TestCheckFile)[0].FullName)
        [System.Convert]::ToBase64String($after) | Should -BeExactly ([System.Convert]::ToBase64String($before))
    }

    It 'says that the login could not be renewed now while another process holds the refresh lock' {
        Invoke-StubControl $script:Stub '/_stub/config' @{ expires_in = 1 }
        Enter-TestLogin
        Start-Sleep -Seconds 2
        $folder = Join-Path $script:Data 'Norma\copilot'
        $lock = New-Object System.IO.FileStream((Join-Path $folder 'refresh.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
        try {
            $text = (Invoke-TestStatus).Output -join "`n"
        } finally { $lock.Dispose() }
        $text | Should -BeLike '*Norma login: logged in*'
        $text | Should -BeLike '*Norma server: not asked: the login could not be renewed now*'
        @(Get-StatusRequest) | Should -HaveCount 0
    }

    It 'saves nothing for a folder with no remote' {
        Invoke-TestGit $script:Repo @('remote', 'remove', 'origin')
        Enter-TestLogin
        @(Get-ChildItem -LiteralPath $script:Data -Filter 'last-check-*' -Recurse -ErrorAction SilentlyContinue) | Should -HaveCount 0
    }

    It 'asks the status endpoint with the token and prints one line for each item' {
        Enter-TestLogin
        $text = (Invoke-TestStatus).Output -join "`
"
        $text | Should -BeLike '*Norma login: logged in*'
        $text | Should -BeLike '*Norma account: dev@example.com*Organization: Acme*Norma knows this repository: yes (demo)*Last live check that Norma recorded: 2026-12-14T14:02:11Z*'
        Get-StatusRequest | Should -HaveCount 1
        (Get-StatusRequest)[0].remote_url | Should -Be 'https://github.com/acme/demo.git'
        $text | Should -Not -BeLike ('*' + (Get-StatusRequest)[0].token + '*')
    }

    It 'says that Norma does not know a repository that is not imported, with the message of the server' {
        Enter-TestLogin
        Invoke-TestGit $Repo @('remote', 'set-url', 'origin', 'https://github.com/acme/other.git')
        $text = (Invoke-TestStatus).Output -join "`
"
        $text | Should -BeLike '*Norma knows this repository: no. This repository is not in Norma. Ask your Norma admin to import it. Files are not checked.*'
    }

    It 'sends the remote URL-encoded and the server decodes the same text' {
        Enter-TestLogin
        $remote = 'https://github.com/acme/my demo.git', ('https://github.com/acme/' + [char]0xF1 + 'and' + [char]0xFA + '.git'), 'https://git.example.com/a@b/c?x=1&y=2#frag',
        'https://dev.azure.com/org/My Project/_git/re po', 'git@ssh.dev.azure.com:v3/org/proj/repo'
        foreach ($url in $remote) {
            Invoke-TestGit $Repo @('remote', 'set-url', 'origin', $url)
            [void](Invoke-TestStatus)
            (Get-StatusRequest | Select-Object -Last 1).remote_url | Should -Be $url
        }
    }

    It 'sends a remote with a user and a password without them, and never prints them' {
        Enter-TestLogin
        Invoke-TestGit $Repo @('remote', 'set-url', 'origin', 'https://user:SECRET-PAT@dev.azure.com/org/proj/_git/repo')
        $text = (Invoke-TestStatus).Output -join "`
"
        $text | Should -Not -BeLike '*SECRET-PAT*'
        (Get-StatusRequest | Select-Object -Last 1).remote_url | Should -Be 'https://dev.azure.com/org/proj/_git/repo'
    }

    It 'shows the failure of the server in one line and never prints the token' {
        Enter-TestLogin
        $rows = @{ '500' = 'Norma server: not available'; '503' = 'Norma server: not available'; '403html' = 'Norma server: not available'; '429' = 'Norma server: busy, try again in 30 seconds' }
        foreach ($mode in $rows.Keys) {
            Invoke-StubControl $Stub '/_stub/config' @{ status_mode = $mode }
            $text = (Invoke-TestStatus).Output -join "`
"
            $text | Should -BeLike ('*' + $rows[$mode] + '*')
            $text | Should -Not -BeLike '*<html>*'
        }
    }

    It 'says not available after about 10 seconds when the server does not answer' {
        Enter-TestLogin
        Invoke-StubControl $Stub '/_stub/config' @{ status_mode = 'slow'; status_delay = 15 }
        $result = Invoke-TestStatus
        ($result.Output -join "`
") | Should -BeLike '*Norma server: not available*'
        $result.Seconds | Should -BeLessThan 14
    }
}
