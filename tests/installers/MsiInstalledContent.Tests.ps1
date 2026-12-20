# What the installed MSI contains and does (QSA-2927, step 4): the files are the staged files, the config names the production
# issuer, the installed policy commands run like Copilot runs them against the stub, and the uninstall leaves no entry.
# It changes C:\ProgramData and the registry, so it needs an administrator: tag RequiresAdmin. The CI runner is one.
BeforeDiscovery {
    $script:HasWix = [bool](Get-Command wix -ErrorAction SilentlyContinue)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'helpers\Msi.ps1')
    . (Join-Path $PSScriptRoot 'helpers\Installed.ps1')
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:Work = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-msi-content-' + [guid]::NewGuid().ToString('N'))
    [void][System.IO.Directory]::CreateDirectory($Work)
    if (Test-WixAvailable) { $script:Msi = New-NormaMsi }

    function Clear-NormaMachineState {
        Remove-Item -LiteralPath 'C:\ProgramData\Norma', 'C:\ProgramData\GitHub' -Recurse -Force -ErrorAction SilentlyContinue
    }
}

AfterAll {
    Clear-NormaMachineState
    Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue
    if ($script:Msi) { Remove-Item -LiteralPath (Split-Path $script:Msi -Parent) -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'the files of the installed MSI' -Tag 'RequiresAdmin' -Skip:(-not $script:HasWix) {
    BeforeAll {
        Clear-NormaMachineState
        Install-NormaMsi $Msi (Join-Path $Work 'i.log') | Should -Be 0
    }

    It 'has the hashes of the staged files' {
        $files = @(& git -C $Root ls-files scripts) + @('config/norma.json', 'plugin.json', 'LICENSE')
        foreach ($file in $files) {
            $relative = $file -replace '/', '\'
            $installed = (Get-FileHash -LiteralPath (Join-Path $InstalledRuntime $relative) -Algorithm SHA256).Hash
            $staged = (Get-FileHash -LiteralPath (Join-Path $Root $relative) -Algorithm SHA256).Hash
            $installed | Should -BeExactly $staged -Because $file
        }
    }

    It 'has the production issuer in the installed config' {
        $config = Get-Content -LiteralPath (Join-Path $InstalledRuntime 'config\norma.json') -Raw | ConvertFrom-Json
        $config.issuer | Should -BeExactly 'https://account.qualityclouds.com/realms/ai-production'
    }

    It 'adds one uninstall entry' {
        @(Get-NormaArpEntry).Count | Should -Be 1
    }
}

Describe 'the installed policy commands against the stub' -Tag 'RequiresAdmin' -Skip:(-not $script:HasWix) {
    BeforeAll {
        Clear-NormaMachineState
        Install-NormaMsi $Msi (Join-Path $Work 'p.log') | Should -Be 0
        $script:Stub = Start-TestStub
        [void](Write-NormaInstalledConfig $Stub)
        $script:Saved = Enter-NormaTestEnvironment (Join-Path $Work 'data')
        $script:PolicyCommand = Get-HookCommand $InstalledPolicyFile 'preToolUse'
        $script:PluginCommand = Get-HookCommand (Join-Path $Root 'com.github.copilot\hooks\hooks.json') 'preToolUse'
        $script:SecretRepo = Initialize-StagedRepo $true
        $script:CleanRepo = Initialize-StagedRepo $false
        Connect-InstalledPolicy $Stub $PolicyCommand $SecretRepo $Work
    }

    AfterAll {
        Exit-NormaTestEnvironment $Saved
        Stop-TestStub $Stub
        Clear-NormaMachineState
    }

    It 'gives permissionDecision deny for a staged secret' {
        $result = Invoke-HookCommand $PolicyCommand (Get-CommitEventInput $SecretRepo) $Work
        $result.ExitCode | Should -Be 0
        ($result.Output -join "`n") | Should -BeLike '*"permissionDecision": "deny"*'
    }

    It 'gives {} for a clean change' {
        $result = Invoke-HookCommand $PolicyCommand (Get-CommitEventInput $CleanRepo) $Work
        $result.ExitCode | Should -Be 0
        @($result.Output)[-1] | Should -BeExactly '{}'
    }

    It 'gives exactly one stub request for the plugin command and the policy command of one commit event' {
        $before = Get-HookRequestCount $Stub
        $env:COPILOT_PLUGIN_ROOT = $Root
        $plugin = Invoke-HookCommand $PluginCommand (Get-CommitEventInput $SecretRepo) $Work
        $policy = Invoke-HookCommand $PolicyCommand (Get-CommitEventInput $SecretRepo) $Work
        @($plugin.Output)[-1] | Should -BeExactly '{}'
        ($policy.Output -join "`n") | Should -BeLike '*"permissionDecision": "deny"*'
        (Get-HookRequestCount $Stub) - $before | Should -Be 1
    }
}

Describe 'the uninstall of the MSI' -Tag 'RequiresAdmin' -Skip:(-not $script:HasWix) {
    It 'leaves no uninstall entry' {
        Clear-NormaMachineState
        Install-NormaMsi $Msi (Join-Path $Work 'ui.log') | Should -Be 0
        Uninstall-NormaMsi $Msi (Join-Path $Work 'uu.log') | Should -Be 0
        @(Get-NormaArpEntry).Count | Should -Be 0
    }
}
