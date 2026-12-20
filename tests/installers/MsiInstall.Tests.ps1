# The MSI installed and removed for real as the account SYSTEM through a scheduled task, like Intune does (QSA-2927, AC1, AC3, AC5).
# It changes C:\ProgramData and the machine certificate store, so it needs an administrator: tag RequiresAdmin. The CI runner is one.
BeforeDiscovery {
    $script:HasWix = [bool](Get-Command wix -ErrorAction SilentlyContinue)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'helpers\Msi.ps1')
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    . (Join-Path $Root 'scripts\lib\ManagedPolicy.ps1')
    $script:NormaFolder = 'C:\ProgramData\Norma'
    $script:GitHubFolder = 'C:\ProgramData\GitHub'
    $script:PolicyFile = Get-NormaPolicyFilePath
    $script:PolicyKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell'
    $script:Work = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-msi-run-' + [guid]::NewGuid().ToString('N'))
    [void][System.IO.Directory]::CreateDirectory($Work)
    if (Test-WixAvailable) { $script:Msi = New-NormaMsi }

    function Clear-NormaMachineState {
        Remove-Item -LiteralPath $NormaFolder, $GitHubFolder -Recurse -Force -ErrorAction SilentlyContinue
    }

    function Get-FolderProblem {
        param([string]$Path)
        $items = @(Get-Item -LiteralPath $Path -Force) + @(Get-ChildItem -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue)
        return @($items | Where-Object { -not (Test-NormaTrustedItem $_.FullName) } | ForEach-Object { $_.FullName })
    }
}

AfterAll {
    Clear-NormaMachineState
    Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue
    if ($script:Msi) { Remove-Item -LiteralPath (Split-Path $script:Msi -Parent) -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'the MSI installed and removed as SYSTEM' -Tag 'RequiresAdmin' -Skip:(-not $script:HasWix) {
    BeforeEach { Clear-NormaMachineState }
    AfterEach { Clear-NormaMachineState }

    It 'installs the policy file and the runtime, and a trusted policy file stops the plugin copy (AC1)' {
        Install-NormaMsi $Msi (Join-Path $Work 'i.log') | Should -Be 0
        Test-Path -LiteralPath $PolicyFile | Should -BeTrue
        Test-Path -LiteralPath 'C:\ProgramData\Norma\copilot\scripts\norma-hook.ps1' | Should -BeTrue
        Test-NormaTrustedPolicyFile $PolicyFile | Should -BeTrue
        $output = '{"sessionId":"s1","cwd":"C:\\","toolName":"powershell","toolArgs":{"command":"git commit -m x"}}' | & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'scripts\norma-hook.ps1') preToolUse
        @($output)[-1] | Should -Be '{}'
    }

    It 'installs a policy file with no 0x0D byte that equals the generated Windows file' {
        Install-NormaMsi $Msi (Join-Path $Work 'i.log') | Should -Be 0
        $generated = Join-Path $Work 'generated.json'
        & bash (Join-Path $Root 'installers/policy/build-policy-file.sh') windows $generated
        $bytes = [System.IO.File]::ReadAllBytes($PolicyFile)
        ($bytes -contains 13) | Should -BeFalse
        [System.Convert]::ToBase64String($bytes) | Should -BeExactly ([System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($generated)))
    }

    It 'leaves no item of the install folder or of the three parent folders that a standard user may change' {
        Install-NormaMsi $Msi (Join-Path $Work 'i.log') | Should -Be 0
        foreach ($folder in @($NormaFolder, $GitHubFolder)) { @(Get-FolderProblem $folder) | Should -BeNullOrEmpty }
    }

    It 'locks folders that a standard user created before the install (the pre-created folder attack)' {
        foreach ($folder in @($NormaFolder, 'C:\ProgramData\GitHub\Copilot')) {
            [void][System.IO.Directory]::CreateDirectory($folder)
            & icacls.exe $folder /grant '*S-1-5-32-545:(OI)(CI)F' | Out-Null
        }
        @(Get-NormaUntrustedWriterSid 'C:\ProgramData\GitHub\Copilot').Count | Should -BeGreaterThan 0
        Install-NormaMsi $Msi (Join-Path $Work 'i.log') | Should -Be 0
        foreach ($folder in @($NormaFolder, $GitHubFolder, 'C:\ProgramData\GitHub\Copilot')) { @(Get-FolderProblem $folder) | Should -BeNullOrEmpty }
        Test-NormaTrustedPolicyFile $PolicyFile | Should -BeTrue
    }

    It 'refuses to install over a folder that a standard user owns (the owner keeps the right to change the ACL)' {
        foreach ($folder in @('C:\ProgramData\GitHub', 'C:\ProgramData\Norma\copilot\scripts')) {
            [void][System.IO.Directory]::CreateDirectory($folder)
            Invoke-AsSystem "icacls.exe `"$folder`" /setowner *S-1-5-32-545" | Should -Be 0
            Install-NormaMsi $Msi (Join-Path $Work 'o.log') | Should -Not -Be 0
            Test-Path -LiteralPath $PolicyFile | Should -BeFalse
            Clear-NormaMachineState
        }
    }

    It 'removes the policy file, the runtime and the folders it made (AC5)' {
        Install-NormaMsi $Msi (Join-Path $Work 'i.log') | Should -Be 0
        Uninstall-NormaMsi $Msi (Join-Path $Work 'u.log') | Should -Be 0
        Test-Path -LiteralPath $PolicyFile | Should -BeFalse
        Test-Path -LiteralPath 'C:\ProgramData\Norma\copilot' | Should -BeFalse
        Test-Path -LiteralPath $NormaFolder | Should -BeFalse
        Test-Path -LiteralPath $GitHubFolder | Should -BeFalse
    }

    It 'keeps a file of someone else in the shared GitHub\Copilot folder when it is removed' {
        [void][System.IO.Directory]::CreateDirectory('C:\ProgramData\GitHub\Copilot')
        Set-Content -LiteralPath 'C:\ProgramData\GitHub\Copilot\keep.txt' -Value 'x'
        Install-NormaMsi $Msi (Join-Path $Work 'i.log') | Should -Be 0
        Uninstall-NormaMsi $Msi (Join-Path $Work 'u.log') | Should -Be 0
        Test-Path -LiteralPath 'C:\ProgramData\GitHub\Copilot\keep.txt' | Should -BeTrue
        Test-Path -LiteralPath $PolicyFile | Should -BeFalse
    }

    It 'installs twice without error (upgrade of the same version)' {
        Install-NormaMsi $Msi (Join-Path $Work 'i1.log') | Should -Be 0
        Install-NormaMsi $Msi (Join-Path $Work 'i2.log') | Should -Be 0
        Test-NormaTrustedPolicyFile $PolicyFile | Should -BeTrue
    }
}

Describe 'the policy copy on a machine with the AllSigned policy' -Tag 'RequiresAdmin' -Skip:(-not $script:HasWix) {
    BeforeAll {
        $script:KeyExisted = Test-Path $PolicyKey
        [void](New-Item -Path $PolicyKey -Force)
        Set-ItemProperty -Path $PolicyKey -Name EnableScripts -Value 1 -Type DWord
        Set-ItemProperty -Path $PolicyKey -Name ExecutionPolicy -Value 'AllSigned' -Type String
        Clear-NormaMachineState
        Install-NormaMsi $Msi (Join-Path $Work 'as.log') | Out-Null
    }

    AfterAll {
        if ($KeyExisted) { Remove-ItemProperty -Path $PolicyKey -Name EnableScripts, ExecutionPolicy -ErrorAction SilentlyContinue } else { Remove-Item -Path $PolicyKey -Recurse -Force -ErrorAction SilentlyContinue }
        Clear-NormaMachineState
    }

    # The command of the policy file for preToolUse, run exactly as the Copilot runtime runs it (through cmd.exe, input on stdin).
    It 'prints the wrapper message and {} and exits 0 when the policy blocks the unsigned installed script (gap 15)' {
        $command = (Get-Content -LiteralPath $PolicyFile -Raw | ConvertFrom-Json).hooks.preToolUse[0].powershell
        $command | Should -BeLike '*norma-hook.ps1* preToolUse policy*'
        $inputFile = Join-Path $Work 'input.json'
        Set-Content -LiteralPath $inputFile -Value '{"sessionId":"s1","cwd":"C:\\","toolName":"powershell","toolArgs":{"command":"dir"}}'
        $output = & cmd.exe /c "$command < `"$inputFile`""
        $LASTEXITCODE | Should -Be 0
        @($output)[-1] | Should -BeExactly '{}'
        (@($output) -join "`n") | Should -BeLike '*blocks the Norma hooks*'
    }
}

Describe 'the MSI variant that trusts the Quality Clouds certificate' -Tag 'RequiresAdmin' -Skip:(-not $script:HasWix) {
    BeforeAll {
        $certificate = New-SelfSignedCertificate -Subject 'CN=Norma MSI install test' -Type CodeSigningCert -CertStoreLocation 'Cert:\CurrentUser\My'
        $script:Thumbprint = $certificate.Thumbprint
        $script:CerFile = Join-Path $Work 'quality-clouds.cer'
        [void](Export-Certificate -Cert $certificate -FilePath $CerFile)
        Remove-Item -LiteralPath $certificate.PSPath -Force
        $script:VariantMsi = New-NormaMsi -PublisherCertificate $CerFile
        Clear-NormaMachineState
    }

    AfterAll {
        Remove-Item -LiteralPath "Cert:\LocalMachine\TrustedPublisher\$Thumbprint" -Force -ErrorAction SilentlyContinue
        Clear-NormaMachineState
        if ($script:VariantMsi) { Remove-Item -LiteralPath (Split-Path $script:VariantMsi -Parent) -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'puts the certificate in the TrustedPublisher store of the machine with INSTALL_TRUSTED_PUBLISHER=1 (AC3)' {
        Install-NormaMsi $VariantMsi (Join-Path $Work 'v.log') 'INSTALL_TRUSTED_PUBLISHER=1' | Should -Be 0
        Test-Path -LiteralPath "Cert:\LocalMachine\TrustedPublisher\$Thumbprint" | Should -BeTrue
        Test-NormaTrustedPolicyFile $PolicyFile | Should -BeTrue
    }

    It 'leaves the certificate out of the store without the property' {
        Install-NormaMsi $VariantMsi (Join-Path $Work 'n.log') | Should -Be 0
        Test-Path -LiteralPath "Cert:\LocalMachine\TrustedPublisher\$Thumbprint" | Should -BeFalse
        Test-NormaTrustedPolicyFile $PolicyFile | Should -BeTrue
    }

    It 'removes the certificate from the store after the uninstall' {
        Install-NormaMsi $VariantMsi (Join-Path $Work 'v.log') 'INSTALL_TRUSTED_PUBLISHER=1' | Should -Be 0
        Uninstall-NormaMsi $VariantMsi (Join-Path $Work 'u.log') | Should -Be 0
        Test-Path -LiteralPath "Cert:\LocalMachine\TrustedPublisher\$Thumbprint" | Should -BeFalse
    }
}
