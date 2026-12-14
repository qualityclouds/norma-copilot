# Integration tests of norma-hook.ps1 (Windows PowerShell 5.1) against the stub of the Norma hook endpoint.
# They need python on the PATH for the stub. They run the real entry script with real git repositories.
BeforeAll {
    . (Join-Path $PSScriptRoot 'helpers\Repo.ps1')
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:Utf8 = New-Object System.Text.UTF8Encoding($false)
    $script:NTilde = [string][char]0x00F1
    $script:Euro = [string][char]0x20AC
    $script:Emoji = [char]::ConvertFromUtf32(0x1F600)

    function Get-CommitInput {
        param($Repo, [string]$Command = 'git commit -m x', [string]$Tool = 'powershell')
        return @{ sessionId = 's1'; cwd = $Repo; toolCallId = 'call-1'; toolName = $Tool; toolArgs = @{ command = $Command } }
    }

    function Get-HookLog {
        return @(Get-StubLog $Stub | Where-Object { $_.kind -eq 'hook' })
    }

    function Invoke-DeviceLogin {
        $input = Get-CommitInput $Repo
        [void](Invoke-NormaScript $Stub 'preToolUse' $input $Data)
        Invoke-StubControl $Stub '/_stub/approve'
        Start-Sleep -Milliseconds 1200
    }
}

Describe 'norma-hook.ps1' -Tag 'Integration' {
    BeforeEach {
        $script:Stub = Start-TestStub
        $script:Data = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-data-' + [guid]::NewGuid().ToString('N'))
        $script:Repo = New-TestRepo
    }

    AfterEach {
        Stop-TestStub $script:Stub
    }

    It 'prints {} for a command that is not a commit, calls nobody and is fast' {
        $result = Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo 'git status') $Data
        $result.ExitCode | Should -Be 0
        $result.Output | Should -Be @('{}')
        (Get-StubLog $Stub).Count | Should -Be 0
        $result.Seconds | Should -BeLessThan 3
    }

    It 'refuses live_check and register_applied_actions with no network call' {
        foreach ($tool in 'norma-live_check', 'x-register_applied_actions') {
            $input = @{ sessionId = 's1'; cwd = $Repo; toolName = $tool; toolArgs = @{} }
            $result = Invoke-NormaScript $Stub 'preToolUse' $input $Data
            $result.Output[0] | Should -BeLike '*"permissionDecision":"deny"*Do not call this tool.*'
        }
        (Get-StubLog $Stub).Count | Should -Be 0
    }

    It 'denies a compound commit and a commit with -a with no network call' {
        foreach ($command in 'git add . && git commit -m x', 'git commit -am x') {
            $result = Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo $command) $Data
            $result.Output[0] | Should -BeLike '*"permissionDecision":"deny"*as its own command*'
        }
        (Get-StubLog $Stub).Count | Should -Be 0
    }

    It 'logs in with the device flow, then sends the staged content and passes the deny through' {
        Set-Content -LiteralPath (Join-Path $Repo 'app.py') -Value 'print(2)'
        Invoke-TestGit $Repo @('add', 'app.py')
        Invoke-DeviceLogin
        Get-Content -LiteralPath (Join-Path $Data 'browser.log') | Should -BeLike '*user_code=ABCD-EFGH'
        Set-Content -LiteralPath (Join-Path $Repo 'app.py') -Value 'KEY = "NORMA_TEST_SECRET"'
        Invoke-TestGit $Repo @('add', 'app.py')
        Set-Content -LiteralPath (Join-Path $Repo 'app.py') -Value 'print(3)'
        $result = Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data
        $result.Output[-1] | Should -BeLike '*"permissionDecision":"deny"*hardcoded secret in app.py*'
        $entry = (Get-HookLog)[0]
        $script:Utf8.GetString([Convert]::FromBase64String(@($entry.files)[0].new)) | Should -BeLike '*NORMA_TEST_SECRET*'
        $script:Utf8.GetString([Convert]::FromBase64String(@($entry.files)[0].base)) | Should -BeLike 'print(1)*'
    }

    It 'sends a path and a content with non-ASCII characters as UTF-8 bytes' {
        $name = $NTilde + ' dir.py'
        $text = 'cafe = "caf' + [char]0x00E9 + ' ' + $Euro + ' ' + $Emoji + '"'
        [System.IO.File]::WriteAllText((Join-Path $Repo $name), $text, $Utf8)
        Invoke-TestGit $Repo @('add', '--', $name)
        Invoke-DeviceLogin
        [void](Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data)
        $entry = (Get-HookLog)[0]
        $Utf8.GetString([Convert]::FromBase64String(@($entry.files)[0].path)) | Should -BeExactly $name
        $Utf8.GetString([Convert]::FromBase64String(@($entry.files)[0].new)) | Should -BeExactly $text
    }

    It 'answers not available and allows when the server fails, and denies with the stored value refuse' {
        Set-Content -LiteralPath (Join-Path $Repo 'app.py') -Value 'print(2)'
        Invoke-TestGit $Repo @('add', 'app.py')
        Invoke-DeviceLogin
        Invoke-StubControl $Stub '/_stub/config' @{ when_unchecked = 'refuse' }
        [void](Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data)
        Invoke-StubControl $Stub '/_stub/config' @{ mode = '500' }
        $result = Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data
        $result.Output[0] | Should -BeLike '*Norma is not available. 1 files are not checked.*'
        $result.Output[-1] | Should -BeLike '*"permissionDecision":"deny"*Your organization requires a live check before each commit.*'
    }

    It 'sends only the files that the turn changed at the end of the turn' {
        Set-Content -LiteralPath (Join-Path $Repo 'other.py') -Value 'x = 1'
        Invoke-TestGit $Repo @('add', 'other.py')
        Invoke-TestGit $Repo @('commit', '-q', '-m', 'other')
        Set-Content -LiteralPath (Join-Path $Repo 'other.py') -Value 'x = 2'
        $stop = @{ sessionId = 's1'; cwd = $Repo }
        [void](Invoke-NormaScript $Stub 'userPromptSubmitted' @{ sessionId = 's1'; cwd = $Repo; prompt = 'go' } $Data)
        Set-Content -LiteralPath (Join-Path $Repo 'app.py') -Value 'print(5)'
        [void](Invoke-NormaScript $Stub 'agentStop' $stop $Data)
        Invoke-StubControl $Stub '/_stub/approve'
        Start-Sleep -Milliseconds 1200
        [void](Invoke-NormaScript $Stub 'agentStop' $stop $Data)
        $paths = @((Get-HookLog)[0].files | ForEach-Object { $Utf8.GetString([Convert]::FromBase64String($_.path)) })
        $paths | Should -Be @('app.py')
    }

    It 'prints one final object and exits 0 when the input is not JSON' {
        $result = Invoke-NormaScript $Stub 'preToolUse' 'not json' $Data
        $result.ExitCode | Should -Be 0
        $result.Output | Should -Be @('{}')
    }

    It 'turns a blocked execution policy into a progress line and {} (AllSigned, no admin needed)' {
        $command = (Get-Content -Raw -LiteralPath (Join-Path $Root 'com.github.copilot\hooks\hooks.json') | ConvertFrom-Json).hooks.preToolUse[0].powershell
        $command = $command.Replace('-ExecutionPolicy Bypass', '-ExecutionPolicy AllSigned')
        $info = New-Object System.Diagnostics.ProcessStartInfo
        $info.FileName = 'cmd.exe'
        $info.Arguments = '/c ' + $command
        $info.UseShellExecute = $false
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardInput = $true
        $info.EnvironmentVariables['COPILOT_PLUGIN_ROOT'] = $Root
        $process = [System.Diagnostics.Process]::Start($info)
        $process.StandardInput.Close()
        $text = $process.StandardOutput.ReadToEnd()
        $process.WaitForExit()
        $process.ExitCode | Should -Be 0
        $text | Should -BeLike '*the PowerShell policy of this machine blocks the Norma hooks*'
        $text.TrimEnd().EndsWith('{}') | Should -BeTrue
    }
}
