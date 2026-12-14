# HTTP to Norma and to Keycloak with HttpClient (Windows PowerShell 5.1 has no -Form on Invoke-RestMethod).

function Initialize-NormaHttp {
    Add-Type -AssemblyName System.Net.Http
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
}

function Get-NormaConfig {
    $config = ConvertFrom-Json ([System.IO.File]::ReadAllText((Join-Path $script:NormaRoot 'config\norma.json')))
    $plugin = ConvertFrom-Json ([System.IO.File]::ReadAllText((Join-Path $script:NormaRoot 'plugin.json')))
    $apiBase = if ($env:NORMA_API_BASE) { $env:NORMA_API_BASE } else { $config.api_base }
    $issuer = if ($env:NORMA_ISSUER) { $env:NORMA_ISSUER } else { $config.issuer }
    return @{ ApiBase = $apiBase.TrimEnd('/'); Issuer = $issuer.TrimEnd('/'); ClientId = $config.client_id; Version = $plugin.version }
}

function Get-NormaHttpClient {
    param([double]$TimeoutSec)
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

function Receive-NormaHookAnswer {
    param($Tasks, [datetime]$Deadline)
    $unavailable = @{ Status = 'Unavailable'; Answers = @(); WhenUnchecked = $null }
    $left = [int][math]::Max(0, ($Deadline - [datetime]::UtcNow).TotalMilliseconds)
    try { [void][System.Threading.Tasks.Task]::WaitAll(@($Tasks), $left) } catch { $script:NormaLastError = 'batch failed: ' + $_.Exception.GetType().Name }
    $answers = @()
    $whenUnchecked = $null
    foreach ($task in @($Tasks)) {
        if (-not $task.IsCompleted -or $task.IsFaulted -or $task.IsCanceled) { return $unavailable }
        $response = $task.Result
        if ([int]$response.StatusCode -eq 401) { return @{ Status = 'Unauthorized'; Answers = @(); WhenUnchecked = $null } }
        if ([int]$response.StatusCode -ne 200) { return $unavailable }
        $lines = Get-NormaAnswerLine ($response.Content.ReadAsStringAsync().Result)
        if ($null -eq $lines) { return $unavailable }
        $answers += @{ Lines = $lines }
        $header = $null
        if ($response.Headers.TryGetValues('X-Norma-When-Unchecked', [ref]$header)) { $whenUnchecked = @($header)[0] }
    }
    return @{ Status = 'Ok'; Answers = $answers; WhenUnchecked = $whenUnchecked }
}
