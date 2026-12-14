# E2E tests of DeviceFlow.ps1 against a real Keycloak (compose.yml). The credential store is kept in memory so the
# test runs on any OS with PowerShell 7 and on Windows PowerShell 5.1. device-login.sh plays the browser (bash and curl).
# NORMA_E2E_KEYCLOAK sets the base URL (default: the free port of the compose project, from keycloak-url.sh). NORMA_E2E_BASH sets the bash to use.
# NORMA_E2E_REQUIRED=1 fails instead of skipping when Keycloak is not reachable.
BeforeDiscovery {
    $script:BaseUrl = 'http://127.0.0.1:9'
    $urlScript = Join-Path $PSScriptRoot 'keycloak-url.sh'
    $bashForUrl = if ($env:NORMA_E2E_BASH) { $env:NORMA_E2E_BASH } else { 'bash' }
    $found = if ($env:NORMA_E2E_KEYCLOAK) { $env:NORMA_E2E_KEYCLOAK } else { try { (& $bashForUrl $urlScript 2> $null) } catch { '' } }
    if ($found) { $script:BaseUrl = ([string]@($found)[0]).Trim() }
    $env:NORMA_E2E_KEYCLOAK = $script:BaseUrl
    $script:Reachable = $false
    try { $script:Reachable = ((Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 -Uri ($script:BaseUrl + '/realms/norma-plugin-test/.well-known/openid-configuration')).StatusCode -eq 200) } catch { Write-Verbose 'Keycloak is not reachable' }
    if (-not $script:Reachable -and $env:NORMA_E2E_REQUIRED) { throw ('Keycloak is not reachable at ' + $script:BaseUrl) }
}

BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '../../..')).Path
    $script:NormaRoot = $Root
    . (Join-Path $Root 'scripts/lib/Git.ps1')
    . (Join-Path $Root 'scripts/lib/TurnState.ps1')
    . (Join-Path $Root 'scripts/lib/CredentialStore.ps1')
    . (Join-Path $Root 'scripts/lib/NormaApi.ps1')
    . (Join-Path $Root 'scripts/lib/DeviceFlow.ps1')
    $script:NormaDeadline = [datetime]::UtcNow.AddHours(1)
    Initialize-NormaHttp
    $script:Store = @{}
    function Save-NormaProtectedPair { param([string]$Name, $Pairs) $script:Store[$Name] = $Pairs }
    function Read-NormaProtectedPair { param([string]$Name) return $script:Store[$Name] }
    function Clear-NormaProtectedPair { param([string]$Name) $script:Store.Remove($Name) }
    $script:Folder = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-e2e-' + [guid]::NewGuid().ToString('N'))
    [void][System.IO.Directory]::CreateDirectory($Folder)
    $env:NORMA_BROWSER_LOG = Join-Path $Folder 'browser.log'
    $env:LOCALAPPDATA = $Folder
    $script:Config = @{ Issuer = $env:NORMA_E2E_KEYCLOAK + '/realms/norma-plugin-test'; ClientId = 'norma-copilot-plugin' }
    $script:Bash = if ($env:NORMA_E2E_BASH) { $env:NORMA_E2E_BASH } else { 'bash' }

    # The password of the test user is in a private file: the script never takes it on a command line.
    $script:PasswordFile = Join-Path $Folder 'password.txt'
    [System.IO.File]::WriteAllText($script:PasswordFile, "plugin-test-password`n")

    function Invoke-BrowserLogin {
        param([string]$Url)
        $script_ = Join-Path $Root 'tests/e2e/keycloak/device-login.sh'
        & $Bash $script_ $Url 'plugin-test-user' ($script:PasswordFile -replace '\\', '/') | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'device-login.sh failed' }
    }

    function Invoke-FullLogin {
        $script:Store.Clear()
        Remove-Item -LiteralPath $env:NORMA_BROWSER_LOG -ErrorAction SilentlyContinue
        $state = Request-NormaDeviceCode $Config
        Invoke-BrowserLogin (Get-Content -LiteralPath $env:NORMA_BROWSER_LOG | Select-Object -First 1)
        Start-Sleep -Seconds ([int]$state.interval + 1)
        $step = Receive-NormaDeviceToken $Config (Read-NormaDeviceState $Config.Issuer)
        return $step
    }
}

AfterAll {
    Remove-Item -LiteralPath $Folder -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'DeviceFlow.ps1 with a real Keycloak' -Tag 'E2E' -Skip:(-not $script:Reachable) {
    It 'asks for a device code, opens the verification URL of the issuer, and stays pending before the approval' {
        $script:Store.Clear()
        Remove-Item -LiteralPath $env:NORMA_BROWSER_LOG -ErrorAction SilentlyContinue
        $state = Request-NormaDeviceCode $Config
        $state.user_code | Should -Not -BeNullOrEmpty
        (Get-Content -LiteralPath $env:NORMA_BROWSER_LOG | Select-Object -First 1) | Should -BeLike ($Config.Issuer + '/device*')
        Start-Sleep -Seconds ([int]$state.interval + 1)
        (Receive-NormaDeviceToken $Config (Read-NormaDeviceState $Config.Issuer)).Pending | Should -BeTrue
    }

    It 'gets the tokens after the approval and keeps them in the credential' {
        $step = Invoke-FullLogin
        $step.Granted.access_token | Should -Not -BeNullOrEmpty
        $step.Granted.refresh_token | Should -Not -BeNullOrEmpty
        $step.Granted.scope | Should -BeLike '*livecheck-plugin*'
        Save-NormaTokenBody -Config $Config -Body $step.Granted -Old @{}
        (Read-NormaCredential $Config.Issuer).refresh_token | Should -BeExactly $step.Granted.refresh_token
    }

    It 'refreshes with rotation: a new refresh token each time and no refresh_token left behind' {
        $step = Invoke-FullLogin
        Save-NormaTokenBody -Config $Config -Body $step.Granted -Old @{}
        $first = (Read-NormaCredential $Config.Issuer).refresh_token
        $stored = Read-NormaCredential $Config.Issuer
        $stored.expires_at = 1
        Save-NormaCredential $Config.Issuer $stored
        (Invoke-NormaRefresh $Config).Token | Should -Not -BeNullOrEmpty
        (Read-NormaCredential $Config.Issuer).refresh_token | Should -Not -BeExactly $first
    }

    It 'clears the credential when the refresh token was used before (invalid_grant)' {
        $step = Invoke-FullLogin
        Save-NormaTokenBody -Config $Config -Body $step.Granted -Old @{}
        $old = Read-NormaCredential $Config.Issuer
        $old.expires_at = 1
        Save-NormaCredential $Config.Issuer $old
        [void](Invoke-NormaRefresh $Config)
        $old.expires_at = 1
        Save-NormaCredential $Config.Issuer $old
        (Invoke-NormaRefresh $Config).NoCredential | Should -BeTrue
        Read-NormaCredential $Config.Issuer | Should -BeNullOrEmpty
    }
}
