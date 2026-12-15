# Unit tests of DeviceFlow.ps1 with answers of the old shape (no verification_uri_complete, no refresh_token).
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:NormaRoot = $Root
    . (Join-Path $Root 'scripts\lib\Git.ps1')
    . (Join-Path $Root 'scripts\lib\TurnState.ps1')
    . (Join-Path $Root 'scripts\lib\CredentialStore.ps1')
    . (Join-Path $Root 'scripts\lib\NormaApi.ps1')
    . (Join-Path $Root 'scripts\lib\DeviceFlow.ps1')
    $script:Folder = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-df-' + [guid]::NewGuid().ToString('N'))
    $script:OldLocalAppData = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $Folder
    $script:Config = @{ Issuer = 'https://account.example.com/realms/test'; ClientId = 'plugin' }
    $env:NORMA_BROWSER_LOG = Join-Path $Folder 'browser.log'
    [void][System.IO.Directory]::CreateDirectory($Folder)
}

AfterAll {
    $env:LOCALAPPDATA = $OldLocalAppData
    $env:NORMA_BROWSER_LOG = $null
    Remove-Item -LiteralPath $Folder -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Request-NormaDeviceCode' {
    It 'opens the verification_uri when the answer has no verification_uri_complete' {
        Mock Invoke-NormaForm { @{ Status = 200; Body = '{"device_code":"d1","user_code":"AB-CD","verification_uri":"https://account.example.com/realms/test/device","expires_in":600,"interval":5}' } }
        $state = Request-NormaDeviceCode $Config
        $state.user_code | Should -BeExactly 'AB-CD'
        (Get-Content -LiteralPath $env:NORMA_BROWSER_LOG) | Should -BeExactly 'https://account.example.com/realms/test/device'
    }

    It 'uses the device page of the issuer when the answer has no URL at all' {
        Remove-Item -LiteralPath $env:NORMA_BROWSER_LOG -ErrorAction SilentlyContinue
        Mock Invoke-NormaForm { @{ Status = 200; Body = '{"device_code":"d2","user_code":"EF-GH","expires_in":600}' } }
        $state = Request-NormaDeviceCode $Config
        $state.verification_uri | Should -BeExactly 'https://account.example.com/realms/test/device'
        $state.interval | Should -Be 5
    }

    It 'replaces a verification_uri outside the issuer origin by the device page' {
        Mock Invoke-NormaForm { @{ Status = 200; Body = '{"device_code":"d3","user_code":"IJ-KL","verification_uri":"https://evil.example.org/x","expires_in":600}' } }
        $state = Request-NormaDeviceCode $Config
        $state.verification_uri | Should -BeExactly 'https://account.example.com/realms/test/device'
        (Get-NormaLoginMessage $state) | Should -Not -Match 'evil'
    }

    It 'stores no state when the device code or the user code is not a plain token or is missing' {
        Mock Invoke-NormaForm { @{ Status = 200; Body = '{"device_code":"d;exp=a[$(touch P)]","user_code":"AB-CD","expires_in":600}' } }
        Request-NormaDeviceCode $Config | Should -BeNullOrEmpty
        Mock Invoke-NormaForm { @{ Status = 200; Body = '{"device_code":"d4","expires_in":600}' } }
        Request-NormaDeviceCode $Config | Should -BeNullOrEmpty
    }

    It 'uses 5 and 600 when interval and expires_in are not numbers or are missing' {
        Mock Invoke-NormaForm { @{ Status = 200; Body = '{"device_code":"d5","user_code":"MN-OP","interval":"soon","expires_in":"never"}' } }
        $before = Get-NormaNow
        $state = Request-NormaDeviceCode $Config
        $state.interval | Should -Be 5
        $state.expires_at | Should -BeGreaterOrEqual ($before + 600)
        Mock Invoke-NormaForm { @{ Status = 200; Body = '{"device_code":"d6","user_code":"QR-ST"}' } }
        (Request-NormaDeviceCode $Config).expires_at | Should -BeGreaterOrEqual ($before + 600)
    }

    It 'answers nothing when Keycloak does not answer 200' {
        Mock Invoke-NormaForm { @{ Status = 500; Body = 'boom' } }
        Request-NormaDeviceCode $Config | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-NormaRefresh' {
    It 'keeps the stored refresh token when the answer has no refresh_token' {
        Save-NormaCredential $Config.Issuer @{ access_token = 'old'; refresh_token = 'OLD-REFRESH'; expires_at = 1 }
        Mock Invoke-NormaForm { @{ Status = 200; Body = '{"access_token":"new-access","expires_in":300}' } }
        (Invoke-NormaRefresh $Config).Token | Should -BeExactly 'new-access'
        $stored = Read-NormaCredential $Config.Issuer
        $stored.refresh_token | Should -BeExactly 'OLD-REFRESH'
        $stored.access_token | Should -BeExactly 'new-access'
    }

    It 'clears the credential on invalid_grant and keeps it when Keycloak is not available' {
        Save-NormaCredential $Config.Issuer @{ access_token = 'old'; refresh_token = 'R'; expires_at = 1 }
        Mock Invoke-NormaForm { @{ Status = 503; Body = '' } }
        (Invoke-NormaRefresh $Config).Unavailable | Should -BeTrue
        Read-NormaCredential $Config.Issuer | Should -Not -BeNullOrEmpty
        Mock Invoke-NormaForm { @{ Status = 400; Body = '{"error":"invalid_grant"}' } }
        (Invoke-NormaRefresh $Config).NoCredential | Should -BeTrue
        Read-NormaCredential $Config.Issuer | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-NormaLockedRefresh' {
    It 'makes no token request when another process holds the lock, and answers unavailable' {
        Save-NormaCredential $Config.Issuer @{ access_token = 'old'; refresh_token = 'R'; expires_at = 1 }
        Mock Invoke-NormaForm { @{ Status = 200; Body = '{"access_token":"new-access","expires_in":300}' } }
        $script:NormaDeadline = [datetime]::UtcNow.AddSeconds(8)
        $other = New-Object System.IO.FileStream((Join-Path (Get-NormaSecretFolder) 'refresh.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
        try { $answer = Invoke-NormaLockedRefresh $Config } finally { $other.Dispose(); $script:NormaDeadline = $null }
        $answer.Unavailable | Should -BeTrue
        Should -Invoke Invoke-NormaForm -Times 0 -Exactly
    }

    It 'uses the credential that the other process saved while it waited' {
        Save-NormaCredential $Config.Issuer @{ access_token = 'saved'; refresh_token = 'R2'; expires_at = ((Get-NormaNow) + 600) }
        Mock Invoke-NormaForm { @{ Status = 200; Body = '{"access_token":"new-access","expires_in":300}' } }
        $script:NormaDeadline = [datetime]::UtcNow.AddSeconds(8)
        $other = New-Object System.IO.FileStream((Join-Path (Get-NormaSecretFolder) 'refresh.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
        try { $answer = Invoke-NormaLockedRefresh $Config } finally { $other.Dispose(); $script:NormaDeadline = $null }
        $answer.Token | Should -BeExactly 'saved'
        Should -Invoke Invoke-NormaForm -Times 0 -Exactly
    }
}
