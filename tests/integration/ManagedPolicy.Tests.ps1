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
        $script:Input = @{ sessionId = 's1'; cwd = $Repo; toolCallId = 'call-1'; toolName = 'powershell'; toolArgs = @{ command = 'git commit -m x' } }
        Remove-TestPolicyFile
    }

    AfterEach {
        Stop-TestStub $script:Stub
        Remove-TestPolicyFile
    }

    It 'makes the plugin copy print {} with no request, and denies again when the file is removed' {
        $first = Invoke-NormaScript $Stub 'preToolUse' $Input $Data
        Invoke-StubControl $Stub '/_stub/approve'
        Start-Sleep -Milliseconds 1200
        Install-TestPolicyFile
        $standDown = Invoke-NormaScript $Stub 'preToolUse' $Input $Data
        $standDown.Output | Should -Be @('{}')
        @(Get-StubLog $Stub | Where-Object { $_.kind -eq 'hook' }).Count | Should -Be 0
        Remove-TestPolicyFile
        $answer = Invoke-NormaScript $Stub 'preToolUse' $Input $Data
        ($answer.Output -join "`n") | Should -BeLike '*"permissionDecision": "deny"*'
        @(Get-StubLog $Stub | Where-Object { $_.kind -eq 'hook' }).Count | Should -Be 1
    }

    It 'gives one check for the plugin command and the policy command of one commit event' {
        [void](Invoke-NormaScript $Stub 'preToolUse' $Input $Data)
        Invoke-StubControl $Stub '/_stub/approve'
        Start-Sleep -Milliseconds 1200
        Install-TestPolicyFile
        $install = New-TestInstall $Stub
        $plugin = Invoke-NormaScript $Stub 'preToolUse' $Input $Data
        $policy = Invoke-InstalledScript $Stub $install 'preToolUse policy' $Input $Data
        $plugin.Output | Should -Be @('{}')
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
