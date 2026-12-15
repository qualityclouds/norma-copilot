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
        foreach ($command in 'git add . && git commit -m x', 'git commit -am x', 'git commit --pathspec-from-file=list.txt -m x', 'git commit --pathspec-from-file list.txt -m x', 'git commit --pathspec-fro=list.txt -m x', 'GIT_INDEX_FILE=/tmp/i git commit -m x', 'cmd /c git commit -am x', 'Start-Process git -ArgumentList "commit -am x"') {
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
        $result.Output[-1] | Should -BeLike '*"permissionDecision":*"deny"*hardcoded secret in app.py*'
        $entry = (Get-HookLog)[0]
        $script:Utf8.GetString([Convert]::FromBase64String(@($entry.files)[0].new)) | Should -BeLike '*NORMA_TEST_SECRET*'
        $script:Utf8.GetString([Convert]::FromBase64String(@($entry.files)[0].base)) | Should -BeLike 'print(1)*'
        (@($entry.fields | Where-Object { $_[0] -eq 'client' }))[0][1] | Should -BeExactly 'unknown'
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
        $result.Output[0] | Should -BeLike '*Norma: Norma is not available. 1 file is not checked.*'
        $result.Output[-1] | Should -BeLike '*"permissionDecision":"deny"*Your organization requires a live check before each commit.*'
    }

    It 'keeps the stored when_unchecked value when a 200 answer has no X-Norma-When-Unchecked header' {
        Set-Content -LiteralPath (Join-Path $Repo 'app.py') -Value 'print(2)'
        Invoke-TestGit $Repo @('add', 'app.py')
        Invoke-DeviceLogin
        Invoke-StubControl $Stub '/_stub/config' @{ when_unchecked = 'refuse' }
        [void](Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data)
        Invoke-StubControl $Stub '/_stub/config' @{ mode = 'noheader' }
        [void](Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data)
        $stored = Get-ChildItem -LiteralPath $Data -Recurse -Filter 'when_unchecked' -File | Select-Object -First 1
        ([System.IO.File]::ReadAllText($stored.FullName)).Trim() | Should -BeExactly 'refuse'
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

    It 'starts the script from the command of hooks.json when <Shell> runs it (the CLI uses PowerShell)' -TestCases @(
        @{ Shell = 'powershell.exe' }, @{ Shell = 'cmd.exe' }
    ) {
        param($Shell)
        $command = (Get-Content -Raw -LiteralPath (Join-Path $Root 'com.github.copilot\hooks\hooks.json') | ConvertFrom-Json).hooks.preToolUse[0].powershell
        [void][System.IO.Directory]::CreateDirectory($Data)
        $file = Join-Path $Data 'hook-command.ps1'
        [System.IO.File]::WriteAllText($file, $command)
        $info = New-Object System.Diagnostics.ProcessStartInfo
        $info.FileName = $Shell
        $info.Arguments = if ($Shell -eq 'cmd.exe') { '/c ' + $command } else { '-NoProfile -ExecutionPolicy Bypass -File "' + $file + '"' }
        $info.UseShellExecute = $false
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardInput = $true
        $info.EnvironmentVariables['COPILOT_PLUGIN_ROOT'] = $Root
        $info.EnvironmentVariables['COPILOT_PLUGIN_DATA'] = $Data
        $process = [System.Diagnostics.Process]::Start($info)
        $process.StandardInput.Write('{"sessionId":"s1","cwd":"C:/","toolCallId":"c1","toolName":"x-live_check","toolArgs":{}}')
        $process.StandardInput.Close()
        $text = $process.StandardOutput.ReadToEnd()
        $process.WaitForExit()
        $text | Should -BeLike '*"permissionDecision":"deny"*'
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

    It 'prints the progress line and {} at the end of the turn in a folder that is not git and in a repository with no remote' {
        $plain = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-plain-' + [guid]::NewGuid().ToString('N'))
        [void][System.IO.Directory]::CreateDirectory($plain)
        $noRemote = New-TestRepo -Remote $null
        Set-Content -LiteralPath (Join-Path $noRemote 'app.py') -Value 'print(9)'
        foreach ($folder in $plain, $noRemote) {
            $result = Invoke-NormaScript $Stub 'agentStop' @{ sessionId = 's1'; cwd = $folder } $Data
            $result.ExitCode | Should -Be 0
            $result.Output.Count | Should -Be 2
            $result.Output[0] | Should -BeLike '{"type":"progress"*Norma checks only git repositories with a remote. Files are not checked.*'
            $result.Output[1] | Should -BeExactly '{}'
        }
        (Get-StubLog $Stub).Count | Should -Be 0
    }

    It 'answers in under 60 seconds and denies with the stored value refuse when the token endpoint, the hook endpoint and the refresh lock are all slow' {
        Set-Content -LiteralPath (Join-Path $Repo 'app.py') -Value 'print(2)'
        Invoke-TestGit $Repo @('add', 'app.py')
        Invoke-StubControl $Stub '/_stub/config' @{ expires_in = 1; when_unchecked = 'refuse' }
        Invoke-DeviceLogin
        [void](Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data)
        Start-Sleep -Seconds 2
        Invoke-StubControl $Stub '/_stub/config' @{ mode = 'slow'; delay = 60; token_delay = 60 }
        $folder = Join-Path $Data 'Norma\copilot'
        [void][System.IO.Directory]::CreateDirectory($folder)
        $lock = New-Object System.IO.FileStream((Join-Path $folder 'refresh.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
        try {
            $result = Invoke-NormaScript $Stub 'preToolUse' (Get-CommitInput $Repo) $Data
        } finally { $lock.Dispose() }
        $result.Seconds | Should -BeLessThan 60
        $result.Output[-1] | Should -BeLike '*"permissionDecision":"deny"*Your organization requires a live check before each commit.*'
    }
}
