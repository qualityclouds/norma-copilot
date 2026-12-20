# Integration tests of the managed policy on Windows, with the real Copilot policy folder. They need administrator rights
# (tag RequiresAdmin: the CI windows admin job runs them). They write C:\ProgramData\GitHub\Copilot\policy.d\norma.json
# with the protected ACL of the MSI and remove it at the end.
BeforeAll {
    . (Join-Path $PSScriptRoot 'helpers\Repo.ps1')
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:PolicyFolder = 'C:\ProgramData\GitHub\Copilot\policy.d'
    $script:PolicyFile = Join-Path $PolicyFolder 'norma.json'
    $script:KeepGitHub = Test-Path 'C:\ProgramData\GitHub'
    $script:KeepNorma = Test-Path 'C:\ProgramData\Norma'
    # The trust check looks at the policy file, the three folders above it and the runtime folder with its scripts folder.
    $script:LockedFolders = @('C:\ProgramData\GitHub', 'C:\ProgramData\GitHub\Copilot', $PolicyFolder, 'C:\ProgramData\Norma', 'C:\ProgramData\Norma\copilot', 'C:\ProgramData\Norma\copilot\scripts')

    function Install-TestPolicyFile {
        foreach ($folder in $LockedFolders) {
            [void][System.IO.Directory]::CreateDirectory($folder)
            & icacls.exe $folder /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
        }
        [System.IO.File]::WriteAllText($PolicyFile, '{"version":1}', (New-Object System.Text.UTF8Encoding($false)))
    }

    function Remove-TestPolicyFile {
        Remove-Item -LiteralPath $PolicyFile -Force -ErrorAction SilentlyContinue
        if (-not $KeepGitHub) { Remove-Item -LiteralPath 'C:\ProgramData\GitHub' -Recurse -Force -ErrorAction SilentlyContinue }
        if (-not $KeepNorma) { Remove-Item -LiteralPath 'C:\ProgramData\Norma' -Recurse -Force -ErrorAction SilentlyContinue }
    }

    # The policy copy reads the config of its own folder: a copy of the scripts with the config pointed at the stub.
    function New-TestInstall {
        param($Stub)
        $folder = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-inst-' + [guid]::NewGuid().ToString('N'))
        Copy-Item -LiteralPath (Join-Path $Root 'scripts') -Destination (Join-Path $folder 'scripts') -Recurse
        [void][System.IO.Directory]::CreateDirectory((Join-Path $folder 'config'))
        Copy-Item -LiteralPath (Join-Path $Root 'plugin.json') -Destination $folder
        $config = @{ api_base = $Stub.Base; issuer = ($Stub.Base + '/realms/test'); client_id = 'norma-copilot-plugin' } | ConvertTo-Json
        [System.IO.File]::WriteAllText((Join-Path $folder 'config\norma.json'), $config, (New-Object System.Text.UTF8Encoding($false)))
        return $folder
    }

    # The command that Copilot runs: the powershell entry of the hooks.json of the plugin, started through cmd /c with
    # COPILOT_PLUGIN_ROOT set, as the CLI does. It is not a call of powershell -File.
    function Invoke-HooksJsonCommand {
        param($Stub, [string]$HookEvent, $InputObject, [string]$Data)
        $hooks = Get-Content -LiteralPath (Join-Path $Root 'com.github.copilot\hooks\hooks.json') -Raw | ConvertFrom-Json
        $command = $hooks.hooks.$HookEvent[0].powershell
        $info = New-Object System.Diagnostics.ProcessStartInfo
        $info.FileName = 'cmd.exe'
        $info.Arguments = '/c ' + $command
        $info.UseShellExecute = $false; $info.RedirectStandardInput = $true; $info.RedirectStandardOutput = $true; $info.CreateNoWindow = $true
        $info.EnvironmentVariables['COPILOT_PLUGIN_ROOT'] = $Root
        $info.EnvironmentVariables['NORMA_API_BASE'] = $Stub.Base
        $info.EnvironmentVariables['NORMA_ISSUER'] = $Stub.Base + '/realms/test'
        $info.EnvironmentVariables['LOCALAPPDATA'] = $Data
        $info.EnvironmentVariables['COPILOT_PLUGIN_DATA'] = (Join-Path $Data 'plugin-data')
        $info.EnvironmentVariables['NORMA_BROWSER_LOG'] = (Join-Path $Data 'browser.log')
        $process = [System.Diagnostics.Process]::Start($info)
        $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes(($InputObject | ConvertTo-Json -Compress -Depth 5))
        $process.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
        $process.StandardInput.Close()
        $text = $process.StandardOutput.ReadToEnd()
        $process.WaitForExit()
        return @($text -split "`n" | Where-Object { $_ })
    }

    function Invoke-InstalledScript {
        param($Stub, [string]$Folder, [string]$Arguments, $InputObject, [string]$Data)
        $info = New-Object System.Diagnostics.ProcessStartInfo
        $info.FileName = 'powershell'
        $info.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $Folder 'scripts\norma-hook.ps1') + '" ' + $Arguments
        $info.UseShellExecute = $false; $info.RedirectStandardInput = $true; $info.RedirectStandardOutput = $true; $info.CreateNoWindow = $true
        $info.EnvironmentVariables['NORMA_API_BASE'] = 'http://127.0.0.1:9'
        $info.EnvironmentVariables['LOCALAPPDATA'] = $Data
        $info.EnvironmentVariables['COPILOT_PLUGIN_DATA'] = (Join-Path $Data 'plugin-data')
        $process = [System.Diagnostics.Process]::Start($info)
        $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes(($InputObject | ConvertTo-Json -Compress -Depth 5))
        $process.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
        $process.StandardInput.Close()
        $text = $process.StandardOutput.ReadToEnd()
        $process.WaitForExit()
        return @($text -split "`n" | Where-Object { $_ })
    }
}

AfterAll {
    Remove-TestPolicyFile
}

Describe 'the managed policy of Copilot on Windows' -Tag 'Integration', 'RequiresAdmin' {
    BeforeEach {
        $script:Stub = Start-TestStub
        $script:Data = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-data-' + [guid]::NewGuid().ToString('N'))
        $script:Repo = New-TestRepo
        Set-Content -LiteralPath (Join-Path $Repo 'app.py') -Value 'KEY = "NORMA_TEST_SECRET"'
        Invoke-TestGit $Repo @('add', 'app.py')
        $script:HookInput = @{ sessionId = 's1'; cwd = $Repo; toolCallId = 'call-1'; toolName = 'powershell'; toolArgs = @{ command = 'git commit -m x' } }
        Remove-TestPolicyFile
    }

    AfterEach {
        Stop-TestStub $script:Stub
        Remove-TestPolicyFile
    }

    It 'makes the plugin copy print {} with no request, and denies again when the file is removed' {
        $first = Invoke-NormaScript $Stub 'preToolUse' $HookInput $Data
        Invoke-StubControl $Stub '/_stub/approve'
        Start-Sleep -Milliseconds 1200
        Install-TestPolicyFile
        $standDown = Invoke-NormaScript $Stub 'preToolUse' $HookInput $Data
        $standDown.Output | Should -Be @('{}')
        @(Get-StubLog $Stub | Where-Object { $_.kind -eq 'hook' }).Count | Should -Be 0
        Remove-TestPolicyFile
        $answer = Invoke-NormaScript $Stub 'preToolUse' $HookInput $Data
        ($answer.Output -join "`n") | Should -BeLike '*"permissionDecision": "deny"*'
        @(Get-StubLog $Stub | Where-Object { $_.kind -eq 'hook' }).Count | Should -Be 1
    }

    It 'gives one check for the plugin command and the policy command of one commit event' {
        [void](Invoke-NormaScript $Stub 'preToolUse' $HookInput $Data)
        Invoke-StubControl $Stub '/_stub/approve'
        Start-Sleep -Milliseconds 1200
        Install-TestPolicyFile
        $install = New-TestInstall $Stub
        $plugin = Invoke-HooksJsonCommand $Stub 'preToolUse' $HookInput $Data
        $policy = Invoke-InstalledScript $Stub $install 'preToolUse policy' $HookInput $Data
        $plugin | Should -Be @('{}')
        ($policy -join "`n") | Should -BeLike '*"permissionDecision": "deny"*'
        @(Get-StubLog $Stub | Where-Object { $_.kind -eq 'hook' }).Count | Should -Be 1
    }

    It 'makes the command of hooks.json, run through cmd /c, print {} and send nothing while the policy file is present' {
        Install-TestPolicyFile
        $answer = Invoke-HooksJsonCommand $Stub 'preToolUse' $HookInput $Data
        $answer | Should -Be @('{}')
        @(Get-StubLog $Stub | Where-Object { $_.kind -eq 'hook' }).Count | Should -Be 0
    }

    It 'makes the command of hooks.json, run through cmd /c, check the commit when there is no policy file' {
        [void](Invoke-NormaScript $Stub 'preToolUse' $HookInput $Data)
        Invoke-StubControl $Stub '/_stub/approve'
        Start-Sleep -Milliseconds 1200
        $answer = Invoke-HooksJsonCommand $Stub 'preToolUse' $HookInput $Data
        ($answer -join "`n") | Should -BeLike '*"permissionDecision": "deny"*'
        @(Get-StubLog $Stub | Where-Object { $_.kind -eq 'hook' }).Count | Should -Be 1
    }

    It 'checks the commit once with the data that an older plugin left in the profile of the user' {
        [void](Invoke-NormaScript $Stub 'preToolUse' $HookInput $Data)
        Invoke-StubControl $Stub '/_stub/approve'
        Start-Sleep -Milliseconds 1200
        $folder = Join-Path $Data 'Norma\copilot'
        $old = Join-Path (Join-Path $Data 'plugin-data') 'sessions\s1'
        [void][System.IO.Directory]::CreateDirectory($folder)
        [void][System.IO.Directory]::CreateDirectory($old)
        # The older shape: a refusal choice with a trailing line break, and a turn file that holds only the id.
        [System.IO.File]::WriteAllText((Join-Path $folder 'when_unchecked'), "refuse`r`n")
        [System.IO.File]::WriteAllText((Join-Path $old 'turn.txt'), 'turn-from-an-older-plugin')
        Install-TestPolicyFile
        $install = New-TestInstall $Stub
        $policy = Invoke-InstalledScript $Stub $install 'preToolUse policy' $HookInput $Data
        ($policy -join "`n") | Should -BeLike '*"permissionDecision": "deny"*'
        @(Get-StubLog $Stub | Where-Object { $_.kind -eq 'hook' }).Count | Should -Be 1
    }

    It 'makes the plugin copy print {} for a preToolUse input above 1 MB while the policy file is present' {
        Install-TestPolicyFile
        $large = @{ sessionId = 's1'; cwd = $Repo; toolCallId = 'call-2'; toolName = 'powershell'; toolArgs = @{ command = ('echo ' + ('a' * 1500000)) } }
        $result = Invoke-NormaScript $Stub 'preToolUse' $large $Data
        $result.ExitCode | Should -Be 0
        $result.Output | Should -Be @('{}')
        @(Get-StubLog $Stub | Where-Object { $_.kind -eq 'hook' }).Count | Should -Be 0
    }
}
