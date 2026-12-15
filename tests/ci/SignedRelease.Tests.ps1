BeforeDiscovery {
    # The trust store of the machine needs administrator rights: without them the trusted cases are skipped.
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $script:IsAdmin = ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:Checker = Join-Path $script:Root '.github\scripts\Test-AuthenticodeSignatures.ps1'
    $script:Script = Join-Path $script:Root '.github\scripts\commit-signed-files.sh'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString())
    New-Item -ItemType Directory -Path $script:Work | Out-Null

    # Uses the bash of Git for Windows, as the release workflow does (shell: bash).
    function script:Get-GitBash {
        $dir = Split-Path (Get-Command git -ErrorAction Stop).Source
        foreach ($level in 1..3) {
            $dir = Split-Path $dir
            $bash = Join-Path $dir 'bin\bash.exe'
            if (Test-Path $bash) { return $bash }
        }
        throw 'bash.exe of Git for Windows not found'
    }

    function script:Invoke-Git {
        param([string]$Directory, [string[]]$Arguments)
        # Windows PowerShell 5.1 turns a git warning on stderr into an error record: judge by the exit code.
        $previous = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try { $output = & git -C $Directory @Arguments 2>&1 } finally { $ErrorActionPreference = $previous }
        if ($LASTEXITCODE -ne 0) { throw "git $($Arguments -join ' ') failed: $output" }
        return $output
    }

    function script:New-TaggedRepository {
        $repo = Join-Path $script:Work 'repo'
        New-Item -ItemType Directory -Path $repo | Out-Null
        Invoke-Git -Directory $repo -Arguments @('init', '--quiet') | Out-Null
        Copy-Item (Join-Path $script:Root '.gitattributes') $repo
        [IO.File]::WriteAllText((Join-Path $repo 'tool.ps1'), "Write-Output 'one'`r`nWrite-Output 'two'`r`n")
        Invoke-Git -Directory $repo -Arguments @('add', '-A') | Out-Null
        Invoke-Git -Directory $repo -Arguments @('-c', 'user.name=tester', '-c', 'user.email=t@example.com',
            'commit', '--quiet', '-m', 'first') | Out-Null
        Invoke-Git -Directory $repo -Arguments @('-c', 'user.name=tester', '-c', 'user.email=t@example.com',
            'tag', '-a', 'v1.0.0', '-m', 'v1.0.0') | Out-Null
        return $repo
    }

    function script:New-TrustedCertificate {
        $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=Norma Release Test' `
            -CertStoreLocation Cert:\CurrentUser\My
        $cer = Join-Path $script:Work "$($cert.Thumbprint).cer"
        Export-Certificate -Cert $cert -FilePath $cer | Out-Null
        Import-Certificate -FilePath $cer -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
        Import-Certificate -FilePath $cer -CertStoreLocation Cert:\LocalMachine\TrustedPublisher | Out-Null
        return $cert
    }

    function script:Remove-TrustedCertificate {
        param($Certificate)
        if (-not $Certificate) { return }
        foreach ($store in 'LocalMachine\Root', 'LocalMachine\TrustedPublisher', 'CurrentUser\My') {
            Remove-Item -Path "Cert:\$store\$($Certificate.Thumbprint)" -ErrorAction SilentlyContinue
        }
    }

    function script:Invoke-Checker {
        param([string]$Directory)
        $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script:Checker -Path $Directory `
            -ExpectedThumbprint $script:Cert.Thumbprint 2>&1
        return [pscustomobject]@{ Output = ($output -join "`n"); ExitCode = $LASTEXITCODE }
    }

    # Signs a file, commits it like the release does, and clones the tag fresh.
    function script:Invoke-SignedRelease {
        param($Certificate)
        $repo = New-TaggedRepository
        $sha = (Invoke-Git -Directory $repo -Arguments @('rev-parse', 'HEAD')).Trim()
        Set-AuthenticodeSignature -FilePath (Join-Path $repo 'tool.ps1') -Certificate $Certificate `
            -TimestampServer 'http://timestamp.digicert.com' -HashAlgorithm SHA256 | Out-Null
        Push-Location $repo
        try {
            & (Get-GitBash) $script:Script 'v1.0.0' $sha | Out-Null
            $script:ReleaseExit = $LASTEXITCODE
        }
        finally { Pop-Location }
        $clone = Join-Path $script:Work 'clone'
        $url = 'file:///' + ($repo -replace '\\', '/')
        Invoke-Git -Directory $script:Work -Arguments @('-c', 'advice.detachedHead=false', 'clone', '--quiet',
            '--branch', 'v1.0.0', $url, $clone) | Out-Null
        return $clone
    }
}

AfterAll {
    Remove-Item -Recurse -Force $script:Work -ErrorAction SilentlyContinue
}

Describe 'Signed release roundtrip' -Tag 'RequiresAdmin' -Skip:(-not $script:IsAdmin) {
    BeforeAll {
        $script:Cert = New-TrustedCertificate
        $script:Clone = Invoke-SignedRelease -Certificate $script:Cert
    }

    AfterAll {
        Remove-TrustedCertificate -Certificate $script:Cert
    }

    It 'commits the signed file and moves the tag' {
        $script:ReleaseExit | Should -Be 0
    }

    It 'keeps the signature valid on a fresh clone of the tag' {
        $result = Invoke-Checker -Directory $script:Clone
        $result.Output | Should -BeNullOrEmpty
        $result.ExitCode | Should -Be 0
    }

    It 'detects line ending damage (control: the same file converted to LF)' {
        $file = Join-Path $script:Clone 'tool.ps1'
        $text = [IO.File]::ReadAllText($file) -replace "`r`n", "`n"
        [IO.File]::WriteAllText($file, $text)
        $result = Invoke-Checker -Directory $script:Clone
        $result.ExitCode | Should -Be 1
        # Windows reports a damaged block as HashMismatch or, when it cannot read it, as NotSigned.
        $result.Output | Should -Match 'signature status is (HashMismatch|NotSigned)'
    }
}
