# HTTP to Norma and to Keycloak with HttpClient (Windows PowerShell 5.1 has no -Form on Invoke-RestMethod).

# Loaded when the first HTTP type is needed: a hook that never calls the API does not pay for it. Safe to call again.
function Initialize-NormaHttp {
    if ($script:NormaHttpReady) { return }
    Add-Type -AssemblyName System.Net.Http
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
    $script:NormaHttpReady = $true
}

# The policy copy reads only the config file of its own folder: an environment variable must not move the managed checks.
function Get-NormaConfig {
    return (Read-NormaConfig $script:NormaRoot ($script:NormaCopy -ne 'policy'))
}

function Read-NormaConfig {
    param([string]$Root, [bool]$UseEnvironment)
    $config = ConvertFrom-Json ([System.IO.File]::ReadAllText((Join-Path $Root 'config\norma.json')))
    $plugin = ConvertFrom-Json ([System.IO.File]::ReadAllText((Join-Path $Root 'plugin.json')))
    $apiBase = if ($UseEnvironment -and $env:NORMA_API_BASE) { $env:NORMA_API_BASE } else { $config.api_base }
    $issuer = if ($UseEnvironment -and $env:NORMA_ISSUER) { $env:NORMA_ISSUER } else { $config.issuer }
    return @{ ApiBase = $apiBase.TrimEnd('/'); Issuer = $issuer.TrimEnd('/'); ClientId = $config.client_id; Version = $plugin.version }
}

function Get-NormaHttpClient {
    param([double]$TimeoutSec)
    Initialize-NormaHttp
    $client = New-Object System.Net.Http.HttpClient
    $client.Timeout = [TimeSpan]::FromSeconds([math]::Max(1, $TimeoutSec))
    return $client
}

function Invoke-NormaForm {
    param([string]$Url, $Fields, [double]$TimeoutSec = 10)
    $limit = [math]::Min($TimeoutSec, (Get-NormaSecondsLeft))
    $result = @{ Status = 0; Body = '' }
    if ($limit -le 0) { return $result }
    try {
        $pairs = New-Object 'System.Collections.Generic.List[System.Collections.Generic.KeyValuePair[string,string]]'
        foreach ($key in $Fields.Keys) { $pairs.Add([System.Collections.Generic.KeyValuePair[string,string]]::new([string]$key, [string]$Fields[$key])) }
        $client = Get-NormaHttpClient $limit
        $response = $client.PostAsync($Url, [System.Net.Http.FormUrlEncodedContent]::new($pairs)).Result
        $result = @{ Status = [int]$response.StatusCode; Body = $response.Content.ReadAsStringAsync().Result }
        $client.Dispose()
    } catch {
        $script:NormaLastError = 'form post failed: ' + $_.Exception.GetType().Name + ' ' + $_.Exception.Message
    }
    return $result
}

function Get-NormaStringContent {
    param([string]$Value)
    $content = New-Object System.Net.Http.StringContent($Value, $script:NormaUtf8)
    $content.Headers.ContentType = $null
    return $content
}

function Get-NormaMultipartBody {
    param($Context, $Batch)
    $body = New-Object System.Net.Http.MultipartFormDataContent
    foreach ($field in $Context.Fields) { $body.Add((Get-NormaStringContent $field.Value), $field.Name) }
    for ($i = 0; $i -lt $Batch.Count; $i++) {
        $body.Add((Get-NormaStringContent ([string]$i)), 'index')
        $body.Add((Get-NormaStringContent $Batch[$i].Path), 'path')
        $body.Add((Get-NormaBytesPart $Batch[$i].New), 'new', ('f' + $i))
        if ($null -ne $Batch[$i].Base) { $body.Add((Get-NormaBytesPart $Batch[$i].Base), 'base', ('f' + $i)) }
    }
    return , $body
}

function Get-NormaBytesPart {
    param([byte[]]$Bytes)
    $part = [System.Net.Http.ByteArrayContent]::new($Bytes)
    $part.Headers.ContentType = New-Object System.Net.Http.Headers.MediaTypeHeaderValue('application/octet-stream')
    return $part
}

function Send-NormaHookBatch {
    param($Context, $Batch)
    Initialize-NormaHttp
    $url = $Context.Config.ApiBase + '/api/v1/plugin/copilot/hooks/' + $Context.Endpoint
    $request = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Post, $url)
    $request.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $Context.Token)
    $request.Content = Get-NormaMultipartBody $Context $Batch
    $client = Get-NormaHttpClient ([math]::Min(45, (Get-NormaSecondsLeft)))
    return $client.SendAsync($request)
}

function Get-NormaAnswerLine {
    param([string]$Body)
    $lines = @($Body -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($lines.Count -eq 0) { return $null }
    if ($lines[$lines.Count - 1] -notmatch '^\{.*\}$') { return $null }
    return $lines
}

# Waits for the answer of one batch.
function Receive-NormaBatchAnswer {
    param($Task, [datetime]$Deadline)
    $unavailable = @{ Status = 'Unavailable' }
    $left = [int][math]::Max(0, ($Deadline - [datetime]::UtcNow).TotalMilliseconds)
    try { [void]$Task.Wait($left) } catch { $script:NormaLastError = 'batch failed: ' + $_.Exception.GetType().Name }
    if (-not $Task.IsCompleted -or $Task.IsFaulted -or $Task.IsCanceled) { return $unavailable }
    $response = $Task.Result
    if ([int]$response.StatusCode -eq 401) { return @{ Status = 'Unauthorized' } }
    if ([int]$response.StatusCode -ne 200) { return $unavailable }
    $lines = Get-NormaAnswerLine ($response.Content.ReadAsStringAsync().Result)
    if ($null -eq $lines) { return $unavailable }
    $header = $null
    $whenUnchecked = if ($response.Headers.TryGetValues('X-Norma-When-Unchecked', [ref]$header)) { @($header)[0] } else { $null }
    return @{ Status = 'Ok'; Lines = @($lines); WhenUnchecked = $whenUnchecked }
}

# Sends the batches one after the other and stops at the first one that blocks, so one hook call counts as one correction (D6).
function Invoke-NormaBatchList {
    param($Context, $Batches)
    $result = @{ Status = 'Ok'; Answers = @(); WhenUnchecked = $null }
    foreach ($batch in $Batches) {
        $left = Get-NormaSecondsLeft
        if ($left -le 0) { return @{ Status = 'Unavailable'; Answers = @(); WhenUnchecked = $null } }
        $deadline = [datetime]::UtcNow.AddSeconds([math]::Min(45, $left))
        $answer = Receive-NormaBatchAnswer (Send-NormaHookBatch $Context $batch) $deadline
        if ($answer.Status -ne 'Ok') { return @{ Status = $answer.Status; Answers = @(); WhenUnchecked = $null } }
        $result.Answers += @{ Lines = $answer.Lines }
        if ($answer.WhenUnchecked) { $result.WhenUnchecked = $answer.WhenUnchecked }
        if ((Get-NormaAnswerKind $answer.Lines[-1]) -ne 'allow') { break }
    }
    return $result
}

function Get-NormaStatusToken {
    param($Config)
    $credential = Read-NormaCredential $Config.Issuer
    if (-not $credential) { return $null }
    if (Test-NormaTokenFresh $credential) { return [string]$credential.access_token }
    $locked = Invoke-NormaLockedRefresh $Config
    return $locked.Token
}

# Asks the status endpoint once; the answer is the status code and the text, or $null when the call fails.
function Invoke-NormaStatusRequest {
    param($Config, $Token, $Limit, [string]$RemoteUrl = '')
    try {
        $client = Get-NormaHttpClient $Limit
        $uri = $Config.ApiBase + '/api/v1/plugin/copilot/status'
        if ($RemoteUrl) { $uri += '?remote_url=' + [uri]::EscapeDataString($RemoteUrl) }
        $request = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, $uri)
        $request.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $Token)
        $response = $client.SendAsync($request).Result
        $body = $response.Content.ReadAsStringAsync().Result
        $client.Dispose()
        return @{ Code = [int]$response.StatusCode; Body = $body }
    } catch {
        return $null
    }
}

function Get-NormaServerLine {
    param($Config, [string]$RemoteUrl = '')
    $token = Get-NormaStatusToken $Config
    if (-not $token) { return 'Norma server: not asked (not logged in)' }
    $limit = [math]::Min(10, (Get-NormaSecondsLeft))
    if ($limit -le 0) { return 'Norma server: not available' }
    $answer = Invoke-NormaStatusRequest -Config $Config -Token $token -Limit $limit -RemoteUrl $RemoteUrl
    if (-not $answer) { return 'Norma server: not available' }
    $text = ($answer.Body -replace '[\r\n]', '').Trim()
    if ($answer.Code -eq 200) { return 'Norma server: ' + $text.Substring(0, [math]::Min(300, $text.Length)) }
    if ($answer.Code -eq 401) { return 'Norma server: the login is not valid (the next check starts the login again)' }
    return 'Norma server: not available'
}
