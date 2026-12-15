# The machine policy case (D14b): MachinePolicy AllSigned in HKLM beats -ExecutionPolicy Bypass. It needs an administrator.
BeforeDiscovery {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $script:IsAdmin = (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:PolicyKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell'

    function Invoke-HookCommand {
        $command = (Get-Content -Raw -LiteralPath (Join-Path $Root 'com.github.copilot\hooks\hooks.json') | ConvertFrom-Json).hooks.preToolUse[0].powershell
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
        return @{ Text = $text; ExitCode = $process.ExitCode }
    }
}

Describe 'the hook command under a machine policy' -Tag 'RequiresAdmin' -Skip:(-not $script:IsAdmin) {
    It 'prints the progress line and {} with MachinePolicy AllSigned, and the same result after the setting is removed' {
        $existed = Test-Path $PolicyKey
        if (-not $existed) { [void](New-Item -Path $PolicyKey -Force) }
        try {
            Set-ItemProperty -Path $PolicyKey -Name EnableScripts -Value 1 -Type DWord
            Set-ItemProperty -Path $PolicyKey -Name ExecutionPolicy -Value 'AllSigned' -Type String
            $blocked = Invoke-HookCommand
        } finally {
            Remove-ItemProperty -Path $PolicyKey -Name ExecutionPolicy -ErrorAction SilentlyContinue
            Remove-ItemProperty -Path $PolicyKey -Name EnableScripts -ErrorAction SilentlyContinue
            if (-not $existed) { Remove-Item -Path $PolicyKey -Force -ErrorAction SilentlyContinue }
        }
        $blocked.ExitCode | Should -Be 0
        $blocked.Text | Should -BeLike '*the PowerShell policy of this machine blocks the Norma hooks*'
        $blocked.Text.TrimEnd().EndsWith('{}') | Should -BeTrue
        Get-ItemProperty -Path $PolicyKey -Name ExecutionPolicy -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        $free = Invoke-HookCommand
        $free.ExitCode | Should -Be 0
        $free.Text.TrimEnd().EndsWith('{}') | Should -BeTrue
        $free.Text | Should -Not -BeLike '*blocks the Norma hooks*'
    }
}
