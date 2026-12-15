# Unit tests of CredentialStore.ps1: the DPAPI round trip and a blob that cannot be read (Windows only).
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:NormaRoot = $Root
    . (Join-Path $Root 'scripts\lib\Git.ps1')
    . (Join-Path $Root 'scripts\lib\TurnState.ps1')
    . (Join-Path $Root 'scripts\lib\CredentialStore.ps1')
    $script:Folder = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-cs-' + [guid]::NewGuid().ToString('N'))
    $script:OldLocalAppData = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $Folder
    $script:Issuer = 'https://account.example.com/realms/test'
}

AfterAll {
    $env:LOCALAPPDATA = $OldLocalAppData
    Remove-Item -LiteralPath $Folder -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'the credential store' {
    It 'keeps a credential through a DPAPI round trip, with no plain text on disk' {
        Save-NormaCredential $Issuer @{ access_token = 'ACCESS-PLAIN'; refresh_token = 'REFRESH-PLAIN'; expires_at = 123 }
        $credential = Read-NormaCredential $Issuer
        $credential.refresh_token | Should -BeExactly 'REFRESH-PLAIN'
        $credential.expires_at | Should -BeExactly '123'
        $file = Get-ChildItem -LiteralPath (Get-NormaSecretFolder) -Filter 'credential-*.bin'
        $raw = [System.Text.Encoding]::UTF8.GetString([System.IO.File]::ReadAllBytes($file.FullName))
        $raw | Should -Not -BeLike '*REFRESH-PLAIN*'
    }

    It 'answers no credential for a blob that DPAPI cannot read' {
        $file = Get-ChildItem -LiteralPath (Get-NormaSecretFolder) -Filter 'credential-*.bin'
        [System.IO.File]::WriteAllBytes($file.FullName, [byte[]](1, 2, 3, 4, 5))
        Read-NormaCredential $Issuer | Should -BeNullOrEmpty
    }

    It 'clears the credential and keeps the device state apart' {
        Save-NormaCredential $Issuer @{ access_token = 'a'; refresh_token = 'r'; expires_at = 1 }
        Save-NormaDeviceState $Issuer @{ device_code = 'dc' }
        Clear-NormaCredential $Issuer
        Read-NormaCredential $Issuer | Should -BeNullOrEmpty
        (Read-NormaDeviceState $Issuer).device_code | Should -BeExactly 'dc'
    }

    It 'stores the value when unchecked and ignores a value that is not allow or refuse' {
        Read-NormaWhenUnchecked | Should -BeExactly 'allow'
        Save-NormaWhenUnchecked 'refuse'
        Save-NormaWhenUnchecked 'bogus'
        Read-NormaWhenUnchecked | Should -BeExactly 'refuse'
    }
}
