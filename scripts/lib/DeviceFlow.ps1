# Login with the device authorization grant (D7). One token poll per hook call; the browser opens one time per code.

$script:NormaScope = 'openid offline_access livecheck-plugin'

function Get-NormaNow {
    return [long][math]::Floor(([datetime]::UtcNow - [datetime]'1970-01-01').TotalSeconds)
}

function ConvertFrom-NormaTokenBody {
    param([string]$Body)
    try { return (ConvertFrom-Json $Body) } catch { return $null }
}

function Get-NormaLoginMessage {
    param($State)
    return 'log in to check the code of GitHub Copilot. Your browser opens the Norma login. If it does not open, go to ' + $State.verification_uri + ' and type the code ' + $State.user_code + '.'
}

function Open-NormaBrowser {
    param([string]$Url, [string]$Issuer)
    $origin = [uri]$Issuer
    $target = $null
    if (-not [uri]::TryCreate($Url, [System.UriKind]::Absolute, [ref]$target)) { return $false }
    if ($target.Scheme -ne 'https' -and $target.Host -ne 'localhost' -and $target.Host -ne '127.0.0.1') { return $false }
    if ($target.Authority -ne $origin.Authority) { return $false }
    if ($env:NORMA_BROWSER_LOG) { Add-Content -LiteralPath $env:NORMA_BROWSER_LOG -Value $Url; return $true }
    try { Start-Process -FilePath $Url; return $true } catch { return $false }
}

# A value of the server that goes into the login message or the state: only plain token characters.
function Get-NormaPlainToken {
    param($Value)
    $text = [string]$Value
    if ($text -cmatch '^[A-Za-z0-9._~+/=-]+$') { return $text }
    return $null
}

# A URL of the server: kept only when it has the origin of the issuer and only URL characters, else the default.
function Get-NormaSafeUri {
    param($Value, [string]$Issuer, [string]$Default)
    $target = $null
    if (-not [uri]::TryCreate([string]$Value, [System.UriKind]::Absolute, [ref]$target)) { return $Default }
    if ($target.Authority -ne ([uri]$Issuer).Authority -or $target.Scheme -ne ([uri]$Issuer).Scheme) { return $Default }
    if ([string]$Value -cnotmatch '^[A-Za-z0-9:/._~?=&%+-]+$') { return $Default }
    return [string]$Value
}

# A number of the server: the default when it is missing, not a number or not positive.
function Get-NormaServerNumber {
    param($Value, [int]$Default)
    $number = 0
    if (-not [int]::TryParse([string]$Value, [ref]$number) -or $number -le 0) { return $Default }
    return $number
}

function Request-NormaDeviceCode {
    param($Config)
    $url = $Config.Issuer + '/protocol/openid-connect/auth/device'
    $answer = Invoke-NormaForm $url @{ client_id = $Config.ClientId; scope = $script:NormaScope }
    $body = ConvertFrom-NormaTokenBody $answer.Body
    if ($answer.Status -ne 200 -or -not $body) { return $null }
    $deviceCode = Get-NormaPlainToken $body.device_code
    $userCode = Get-NormaPlainToken $body.user_code
    if (-not $deviceCode -or -not $userCode) { return $null }
    $verify = Get-NormaSafeUri -Value $body.verification_uri -Issuer $Config.Issuer -Default ($Config.Issuer + '/device')
    $now = Get-NormaNow
    $state = @{
        device_code = $deviceCode; user_code = $userCode; verification_uri = $verify
        interval = (Get-NormaServerNumber $body.interval 5); expires_at = $now + (Get-NormaServerNumber $body.expires_in 600); last_poll = $now
    }
    Save-NormaDeviceState $Config.Issuer $state
    $complete = Get-NormaSafeUri -Value $body.verification_uri_complete -Issuer $Config.Issuer -Default $verify
    [void](Open-NormaBrowser $complete $Config.Issuer)
    return $state
}

function Receive-NormaDeviceToken {
    param($Config, $State)
    $now = Get-NormaNow
    if ($now - [long]$State.last_poll -lt [int]$State.interval) { return @{ Pending = $true } }
    $State.last_poll = $now
    Save-NormaDeviceState $Config.Issuer $State
    $answer = Invoke-NormaForm ($Config.Issuer + '/protocol/openid-connect/token') @{
        grant_type = 'urn:ietf:params:oauth:grant-type:device_code'; device_code = $State.device_code; client_id = $Config.ClientId }
    $body = ConvertFrom-NormaTokenBody $answer.Body
    if ($answer.Status -eq 200 -and $body -and $body.access_token) { return @{ Granted = $body } }
    if ($body -and $body.error -eq 'slow_down') { $State.interval = [int]$State.interval + 5; Save-NormaDeviceState $Config.Issuer $State }
    if ($body -and ($body.error -eq 'expired_token' -or $body.error -eq 'access_denied')) { return @{ Restart = $true } }
    return @{ Pending = $true }
}

function Save-NormaTokenBody {
    param($Config, $Body, $Old)
    $refresh = if ($Body.refresh_token) { [string]$Body.refresh_token } else { [string]$Old.refresh_token }
    $expires = Get-NormaServerNumber $Body.expires_in 300
    Save-NormaCredential $Config.Issuer @{ access_token = [string]$Body.access_token; refresh_token = $refresh; expires_at = (Get-NormaNow) + $expires }
}

function Test-NormaTokenFresh {
    param($Stored)
    return ($Stored -and $Stored.access_token -and [long]$Stored.expires_at - 30 -gt (Get-NormaNow))
}

function Invoke-NormaRefresh {
    param($Config)
    $credential = Read-NormaCredential $Config.Issuer
    if (Test-NormaTokenFresh $credential) { return @{ Token = $credential.access_token } }
    if (-not $credential) { return @{ NoCredential = $true } }
    $answer = Invoke-NormaForm ($Config.Issuer + '/protocol/openid-connect/token') @{
        grant_type = 'refresh_token'; refresh_token = $credential.refresh_token; client_id = $Config.ClientId }
    $body = ConvertFrom-NormaTokenBody $answer.Body
    if ($answer.Status -eq 200 -and $body -and $body.access_token) {
        Save-NormaTokenBody -Config $Config -Body $body -Old $credential
        return @{ Token = [string]$body.access_token }
    }
    if ($body -and $body.error -eq 'invalid_grant') { Clear-NormaCredential $Config.Issuer; return @{ NoCredential = $true } }
    return @{ Unavailable = $true }
}

# Refresh tokens rotate: a second use of the old token ends the session, so it never refreshes without the lock.
# When the lock is not got in time, it uses the credential that the other hook saved, or answers unavailable.
function Invoke-NormaLockedRefresh {
    param($Config)
    $locked = Use-NormaRefreshLock { Invoke-NormaRefresh $Config }
    if ($null -ne $locked) { return $locked }
    $credential = Read-NormaCredential $Config.Issuer
    if (Test-NormaTokenFresh $credential) { return @{ Token = $credential.access_token } }
    return @{ Unavailable = $true }
}

function Resolve-NormaDeviceStep {
    param($Config)
    $state = Read-NormaDeviceState $Config.Issuer
    if ($state -and [long]$state.expires_at -gt (Get-NormaNow)) {
        $step = Receive-NormaDeviceToken $Config $state
        if ($step.Granted) {
            Save-NormaTokenBody -Config $Config -Body $step.Granted -Old @{}
            Clear-NormaDeviceState $Config.Issuer
            return @{ Token = [string]$step.Granted.access_token }
        }
        if ($step.Pending) { return @{ NotChecked = $true; Message = (Get-NormaLoginMessage $state) } }
    }
    $fresh = Request-NormaDeviceCode $Config
    if (-not $fresh) { return @{ Unavailable = $true } }
    return @{ NotChecked = $true; Message = (Get-NormaLoginMessage $fresh) }
}

function Get-NormaAccessToken {
    param($Config)
    $credential = Read-NormaCredential $Config.Issuer
    if (Test-NormaTokenFresh $credential) { return @{ Token = $credential.access_token } }
    if ($credential) {
        $locked = Invoke-NormaLockedRefresh $Config
        if ($locked.Token -or $locked.Unavailable) { return $locked }
    }
    return (Resolve-NormaDeviceStep $Config)
}
