BeforeDiscovery {
    # The trust store of the machine needs administrator rights: without them the trusted cases are skipped.
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $script:IsAdmin = ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

BeforeAll {
    $script:Checker = Join-Path $PSScriptRoot '..\..\.github\scripts\Test-AuthenticodeSignatures.ps1'
    $script:Thumbprint = 'A' * 40
    $script:Dir = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString())
    New-Item -ItemType Directory -Path $script:Dir | Out-Null

    function script:Invoke-Checker {
        param([string]$Directory, [string]$Thumbprint = $script:Thumbprint)
        $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script:Checker -Path $Directory `
            -ExpectedThumbprint $Thumbprint 2>&1
        return [pscustomobject]@{ Output = ($output -join "`n"); ExitCode = $LASTEXITCODE }
    }

    function script:New-TestScript {
        param([string]$Name)
        $file = Join-Path $script:Dir $Name
        Set-Content -Path $file -Value 'Write-Output "hello"' -Encoding UTF8
        return $file
    }

    function script:New-CodeSigningCertificate {
        New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=Norma Test Signing' `
            -CertStoreLocation Cert:\CurrentUser\My
    }

    # Trusts the certificate on this machine. Needs administrator rights.
    function script:Add-CertificateTrust {
        param($Certificate)
        $cer = Join-Path $script:Dir "$($Certificate.Thumbprint).cer"
        Export-Certificate -Cert $Certificate -FilePath $cer | Out-Null
        Import-Certificate -FilePath $cer -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
        Import-Certificate -FilePath $cer -CertStoreLocation Cert:\LocalMachine\TrustedPublisher | Out-Null
        Remove-Item $cer
    }

    function script:Remove-CertificateTrust {
        param($Certificate)
        if (-not $Certificate) { return }
        foreach ($store in 'LocalMachine\Root', 'LocalMachine\TrustedPublisher', 'CurrentUser\My') {
            Remove-Item -Path "Cert:\$store\$($Certificate.Thumbprint)" -ErrorAction SilentlyContinue
        }
    }
}

AfterAll {
    Remove-Item -Recurse -Force $script:Dir -ErrorAction SilentlyContinue
}

Describe 'Test-AuthenticodeSignatures' {
    BeforeEach {
        Get-ChildItem -Path $script:Dir -File | Remove-Item -Force
    }

    It 'reports an unsigned .ps1 file and exits 1' {
        New-TestScript -Name 'unsigned.ps1' | Out-Null
        $result = Invoke-Checker -Directory $script:Dir
        $result.ExitCode | Should -Be 1
        $result.Output | Should -Match 'unsigned.ps1: signature status is NotSigned'
    }

    It 'reports an unsigned .psm1 file' {
        New-TestScript -Name 'module.psm1' | Out-Null
        $result = Invoke-Checker -Directory $script:Dir
        $result.ExitCode | Should -Be 1
        $result.Output | Should -Match 'module.psm1'
    }

    It 'exits 0 when the directory has no PowerShell file' {
        Set-Content -Path (Join-Path $script:Dir 'note.txt') -Value 'text'
        $result = Invoke-Checker -Directory $script:Dir
        $result.ExitCode | Should -Be 0
    }

    It 'reports a file signed with an untrusted self-signed certificate' {
        $file = New-TestScript -Name 'untrusted.ps1'
        $cert = New-CodeSigningCertificate
        try {
            Set-AuthenticodeSignature -FilePath $file -Certificate $cert | Out-Null
            $result = Invoke-Checker -Directory $script:Dir
            $result.ExitCode | Should -Be 1
            $result.Output | Should -Match 'untrusted.ps1: signature status is (UnknownError|NotTrusted)'
        }
        finally {
            Remove-CertificateTrust -Certificate $cert
        }
    }

    # The trusted cases need the certificate in LocalMachine Root and TrustedPublisher.
    # That needs administrator rights, so they run only on the CI runner or in an elevated session.
    It 'accepts a trusted signature with a timestamp' -Tag 'RequiresAdmin' -Skip:(-not $script:IsAdmin) {
        $file = New-TestScript -Name 'trusted.ps1'
        $cert = New-CodeSigningCertificate
        Add-CertificateTrust -Certificate $cert
        try {
            Set-AuthenticodeSignature -FilePath $file -Certificate $cert `
                -TimestampServer 'http://timestamp.digicert.com' -HashAlgorithm SHA256 | Out-Null
            $result = Invoke-Checker -Directory $script:Dir -Thumbprint $cert.Thumbprint
            $result.ExitCode | Should -Be 0
        }
        finally {
            Remove-CertificateTrust -Certificate $cert
        }
    }

    It 'rejects a trusted signature that has no timestamp' -Tag 'RequiresAdmin' -Skip:(-not $script:IsAdmin) {
        $file = New-TestScript -Name 'notimestamp.ps1'
        $cert = New-CodeSigningCertificate
        Add-CertificateTrust -Certificate $cert
        try {
            Set-AuthenticodeSignature -FilePath $file -Certificate $cert -HashAlgorithm SHA256 | Out-Null
            $result = Invoke-Checker -Directory $script:Dir -Thumbprint $cert.Thumbprint
            $result.ExitCode | Should -Be 1
            $result.Output | Should -Match 'notimestamp.ps1: signature has no timestamp'
        }
        finally {
            Remove-CertificateTrust -Certificate $cert
        }
    }

    It 'rejects a trusted signature of another certificate than the expected one' -Tag 'RequiresAdmin' -Skip:(-not $script:IsAdmin) {
        $file = New-TestScript -Name 'othersigner.ps1'
        $cert = New-CodeSigningCertificate
        Add-CertificateTrust -Certificate $cert
        try {
            Set-AuthenticodeSignature -FilePath $file -Certificate $cert `
                -TimestampServer 'http://timestamp.digicert.com' -HashAlgorithm SHA256 | Out-Null
            $result = Invoke-Checker -Directory $script:Dir
            $result.ExitCode | Should -Be 1
            $result.Output | Should -Match "othersigner.ps1: signer thumbprint is $($cert.Thumbprint), not the expected certificate"
        }
        finally {
            Remove-CertificateTrust -Certificate $cert
        }
    }

    It 'requires the expected thumbprint' {
        # No 2>&1: under ErrorActionPreference Stop the stderr text of a native command is thrown as an exception.
        $errors = Join-Path $script:Dir 'checker-errors.txt'
        $process = Start-Process -FilePath 'powershell.exe' -Wait -PassThru -NoNewWindow -RedirectStandardError $errors -RedirectStandardOutput (Join-Path $script:Dir 'checker-output.txt') `
            -ArgumentList '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $script:Checker + '"'), '-Path', ('"' + $script:Dir + '"')
        $process.ExitCode | Should -Not -Be 0
    }
}
