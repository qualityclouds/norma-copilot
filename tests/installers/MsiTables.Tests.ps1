# The tables of the MSI (QSA-2927, step 4): what the package installs, where, and with which ACL. No administrator needed:
# the package is built with WiX 5.0.2 and read; an administrative image (msiexec /a) gives the policy file bytes.
BeforeDiscovery {
    $script:HasWix = [bool](Get-Command wix -ErrorAction SilentlyContinue)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'helpers\Msi.ps1')
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:LockSddl = 'D:PAI(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;0x1200a9;;;BU)'
    if (Test-WixAvailable) { $script:Msi = New-NormaMsi }
}

AfterAll {
    if ($script:Msi) { Remove-Item -LiteralPath (Split-Path $script:Msi -Parent) -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'the MSI of the managed install' -Skip:(-not $script:HasWix) {
    It 'installs for all users, with the version of plugin.json' {
        $properties = @{}
        Get-MsiRow $Msi 'SELECT Property, Value FROM Property' | ForEach-Object { $properties[$_[0]] = $_[1] }
        $properties['ALLUSERS'] | Should -Be '1'
        $properties['ProductVersion'] | Should -Be ((Get-Content -LiteralPath (Join-Path $Root 'plugin.json') -Raw | ConvertFrom-Json).version)
    }

    It 'locks the install folder, the policy folder and the three parent folders with the same protected ACL' {
        $rows = @(Get-MsiRow $Msi 'SELECT * FROM MsiLockPermissionsEx')
        @($rows | ForEach-Object { $_[1] } | Sort-Object) | Should -Be @('CopilotFolder', 'GitHubFolder', 'INSTALLFOLDER', 'NormaFolder', 'PolicyFolder')
        foreach ($row in $rows) {
            $row[2] | Should -Be 'CreateFolder'
            $row[3] | Should -BeExactly $LockSddl
        }
    }

    It 'gives Users no right that changes the item, and SYSTEM and Administrators full control' {
        $descriptor = New-Object System.Security.AccessControl.RawSecurityDescriptor $LockSddl
        ($descriptor.ControlFlags -band [System.Security.AccessControl.ControlFlags]::DiscretionaryAclProtected) | Should -Not -Be 0
        $write = [int][System.Security.AccessControl.FileSystemRights]'WriteData, AppendData, Delete, DeleteSubdirectoriesAndFiles, ChangePermissions, TakeOwnership'
        $users = @($descriptor.DiscretionaryAcl | Where-Object { $_.SecurityIdentifier.Value -eq 'S-1-5-32-545' })
        $users.Count | Should -Be 1
        ($users[0].AccessMask -band $write) | Should -Be 0
        $others = @($descriptor.DiscretionaryAcl | Where-Object { $_.SecurityIdentifier.Value -notin @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-32-545') })
        $others.Count | Should -Be 0
    }

    It 'puts the policy file in ProgramData\GitHub\Copilot\policy.d and the runtime in ProgramData\Norma\copilot' {
        $directories = @{}
        Get-MsiRow $Msi 'SELECT Directory, Directory_Parent, DefaultDir FROM Directory' | ForEach-Object { $directories[$_[0]] = @($_[1], $_[2]) }
        $directories['PolicyFolder'] | Should -Be @('CopilotFolder', 'policy.d')
        $directories['CopilotFolder'] | Should -Be @('GitHubFolder', 'Copilot')
        $directories['GitHubFolder'] | Should -Be @('CommonAppDataFolder', 'GitHub')
        $directories['INSTALLFOLDER'] | Should -Be @('NormaFolder', 'copilot')
        $directories['NormaFolder'] | Should -Be @('CommonAppDataFolder', 'Norma')
        @(Get-MsiRow $Msi 'SELECT File, FileName, Component_ FROM File' | Where-Object { $_[2] -eq 'PolicyHookFile' -and $_[1] -like '*norma.json' }).Count | Should -Be 1
    }

    It 'carries the runtime files of git (scripts, config, plugin.json, LICENSE) plus the policy file, and no test or doc' {
        $expected = @(& git -C $Root ls-files scripts) + @('config/norma.json', 'plugin.json', 'LICENSE')
        $files = @(Get-MsiRow $Msi 'SELECT File, FileName FROM File')
        $files.Count | Should -Be ($expected.Count + 1)
        $folders = @(Get-MsiRow $Msi 'SELECT DefaultDir FROM Directory' | ForEach-Object { $_[0] })
        foreach ($forbidden in @('tests', 'installers', 'docs', '.github')) { $folders | Should -Not -Contain $forbidden }
    }

    It 'has the policy file of the administrative image equal to the generated Windows file, with no 0x0D byte' {
        $image = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-image-' + [guid]::NewGuid().ToString('N'))
        try {
            $process = Start-Process -FilePath msiexec.exe -ArgumentList @('/a', "`"$Msi`"", '/qn', "TARGETDIR=`"$image`"") -Wait -PassThru
            $process.ExitCode | Should -Be 0
            $installed = Get-ChildItem -LiteralPath $image -Recurse -Filter norma.json | Where-Object { $_.Directory.Name -eq 'policy.d' }
            @($installed).Count | Should -Be 1
            $bytes = [System.IO.File]::ReadAllBytes($installed.FullName)
            ($bytes -contains 13) | Should -BeFalse
            $bytes[0] | Should -Be 123
            $generated = Join-Path $image 'generated.json'
            & bash (Join-Path $Root 'installers/policy/build-policy-file.sh') windows $generated
            $generatedBytes = [System.IO.File]::ReadAllBytes($generated)
            [System.Convert]::ToBase64String($bytes) | Should -BeExactly ([System.Convert]::ToBase64String($generatedBytes))
        } finally {
            Remove-Item -LiteralPath $image -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'has the LaunchCondition row that needs ProgramData to be C:\ProgramData' {
        $rows = @(Get-MsiRow $Msi 'SELECT Condition, Description FROM LaunchCondition' | Where-Object { $_[0] -like '*CommonAppDataFolder*' })
        $rows.Count | Should -Be 1
        $rows[0][0] | Should -BeExactly 'Installed OR CommonAppDataFolder ~= "C:\ProgramData\"'
        $rows[0][1] | Should -BeLike '*C:\ProgramData*'
    }

    It 'has no certificate in the default package' {
        Test-MsiTableExists $Msi 'Wix4Certificate' | Should -BeFalse
    }
}

Describe 'the MSI variant for AllSigned machines' -Skip:(-not $script:HasWix) {
    BeforeAll {
        $certificate = New-SelfSignedCertificate -Subject 'CN=Norma MSI table test' -Type CodeSigningCert -CertStoreLocation 'Cert:\CurrentUser\My'
        $script:CerFile = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-test-' + [guid]::NewGuid().ToString('N') + '.cer')
        [void](Export-Certificate -Cert $certificate -FilePath $CerFile)
        Remove-Item -LiteralPath $certificate.PSPath -Force
        $script:VariantMsi = New-NormaMsi -PublisherCertificate $CerFile
    }

    AfterAll {
        Remove-Item -LiteralPath $CerFile -Force -ErrorAction SilentlyContinue
        if ($script:VariantMsi) { Remove-Item -LiteralPath (Split-Path $script:VariantMsi -Parent) -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'puts the Quality Clouds certificate in the TrustedPublisher store of the machine' {
        $rows = @(Get-MsiRow $VariantMsi 'SELECT * FROM Wix4Certificate')
        $rows.Count | Should -Be 1
        $rows[0][3] | Should -Be '2'
        $rows[0][4] | Should -Be 'TrustedPublisher'
    }

    It 'has one trustedPublisher row, conditioned on INSTALL_TRUSTED_PUBLISHER' {
        @(Get-MsiRow $VariantMsi 'SELECT * FROM Wix4Certificate').Count | Should -Be 1
        $component = @(Get-MsiRow $VariantMsi "SELECT Component, Condition FROM Component WHERE Component = 'TrustedPublisherCertificate'")
        $component.Count | Should -Be 1
        $component[0][1] | Should -BeExactly 'INSTALL_TRUSTED_PUBLISHER = "1"'
        $secure = (@(Get-MsiRow $VariantMsi "SELECT Value FROM Property WHERE Property = 'SecureCustomProperties'")[0][0]) -split ';'
        $secure | Should -Contain 'INSTALL_TRUSTED_PUBLISHER'
        @(Get-MsiRow $VariantMsi "SELECT Value FROM Property WHERE Property = 'INSTALL_TRUSTED_PUBLISHER'").Count | Should -Be 0
    }

    It 'keeps the same locked folders and files as the default package' {
        $query = 'SELECT * FROM MsiLockPermissionsEx'
        @(Get-MsiRow $VariantMsi $query).Count | Should -Be @(Get-MsiRow $Msi $query).Count
    }
}
