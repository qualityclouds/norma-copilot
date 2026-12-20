# The MSI variant on a machine with the AllSigned policy (QSA-2927, AC3): the scripts are signed with a test certificate, the
# certificate goes to the Root store and, through INSTALL_TRUSTED_PUBLISHER=1, to the TrustedPublisher store. The installed
# policy command then runs with no prompt and gives the deny of the stub. It changes C:\ProgramData, the registry and the
# machine certificate stores, so it needs an administrator: tag RequiresAdmin. The CI runner is one.
BeforeDiscovery {
    $script:HasWix = [bool](Get-Command wix -ErrorAction SilentlyContinue)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'helpers\Msi.ps1')
    . (Join-Path $PSScriptRoot 'helpers\Installed.ps1')
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:PolicyKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell'
    $script:Work = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-msi-signed-' + [guid]::NewGuid().ToString('N'))
    [void][System.IO.Directory]::CreateDirectory($Work)

    function Clear-NormaMachineState {
        Remove-Item -LiteralPath 'C:\ProgramData\Norma', 'C:\ProgramData\GitHub' -Recurse -Force -ErrorAction SilentlyContinue
    }
}

AfterAll {
    Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'the signed scripts on a machine with the AllSigned policy' -Tag 'RequiresAdmin' -Skip:(-not $script:HasWix) {
    BeforeAll {
        $script:KeyExisted = Test-Path $PolicyKey
        $certificate = New-SelfSignedCertificate -Subject 'CN=Norma MSI signed test' -Type CodeSigningCert -CertStoreLocation 'Cert:\CurrentUser\My'
        $script:Thumbprint = $certificate.Thumbprint
        $cerFile = Join-Path $Work 'quality-clouds.cer'
        [void](Export-Certificate -Cert $certificate -FilePath $cerFile)
        [void](Import-Certificate -FilePath $cerFile -CertStoreLocation 'Cert:\LocalMachine\Root')
        $script:SourceTree = Copy-SignedSourceTree $Root $certificate
        $script:SignedMsi = Join-Path $Work 'signed.msi'
        & (Join-Path $SourceTree 'installers\windows\Build-Msi.ps1') -OutFile $SignedMsi -PublisherCertificate $cerFile | Out-Null
        [void](New-Item -Path $PolicyKey -Force)
        Set-ItemProperty -Path $PolicyKey -Name EnableScripts -Value 1 -Type DWord
        Set-ItemProperty -Path $PolicyKey -Name ExecutionPolicy -Value 'AllSigned' -Type String
        Clear-NormaMachineState
        Install-NormaMsi $SignedMsi (Join-Path $Work 's.log') 'INSTALL_TRUSTED_PUBLISHER=1' | Should -Be 0
        $script:Stub = Start-TestStub
        [void](Write-NormaInstalledConfig $Stub)
        $script:Saved = Enter-NormaTestEnvironment (Join-Path $Work 'data')
        $script:Repo = Initialize-StagedRepo $true
        $script:Command = Get-HookCommand $InstalledPolicyFile 'preToolUse'
        Connect-InstalledPolicy $Stub $Command $Repo $Work
    }

    AfterAll {
        Exit-NormaTestEnvironment $Saved
        Stop-TestStub $Stub
        if ($KeyExisted) { Remove-ItemProperty -Path $PolicyKey -Name EnableScripts, ExecutionPolicy -ErrorAction SilentlyContinue } else { Remove-Item -Path $PolicyKey -Recurse -Force -ErrorAction SilentlyContinue }
        foreach ($store in @('My', 'Root', 'TrustedPublisher')) {
            $location = if ($store -eq 'My') { 'CurrentUser' } else { 'LocalMachine' }
            Remove-Item -LiteralPath "Cert:\$location\$store\$Thumbprint" -Force -ErrorAction SilentlyContinue
        }
        Clear-NormaMachineState
        Remove-Item -LiteralPath $SourceTree -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'has a valid signature on the installed script' {
        $signature = Get-AuthenticodeSignature -FilePath (Join-Path $InstalledRuntime 'scripts\norma-hook.ps1')
        $signature.Status | Should -Be 'Valid'
    }

    It 'runs the installed policy command with no prompt and gives the deny for a staged secret' {
        $result = Invoke-HookCommand $Command (Get-CommitEventInput $Repo) $Work
        $result.ExitCode | Should -Be 0
        ($result.Output -join "`n") | Should -BeLike '*"permissionDecision": "deny"*'
        ($result.Output -join "`n") | Should -Not -BeLike '*blocks the Norma hooks*'
    }
}
