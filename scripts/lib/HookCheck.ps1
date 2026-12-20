# The check that agentStop and preToolUse share: token, batches, send, merge, and the answer when Norma cannot check.

function Get-NormaTranscriptPath {
    param($Context)
    if ($Context.TranscriptPath) { return $Context.TranscriptPath }
    if (-not $Context.SessionId) { return '' }
    $copilotHome = if ($env:COPILOT_HOME) { $env:COPILOT_HOME } else { Join-Path $HOME '.copilot' }
    return (Join-Path $copilotHome ('session-state\' + $Context.SessionId + '\events.jsonl'))
}

function Get-NormaHookField {
    param($Context)
    $model = Get-NormaModel (Get-NormaTranscriptPath $Context) $Context.ToolCallId
    $pairs = [ordered]@{
        hook_format = 'camelCase'; hook_call_id = [guid]::NewGuid().ToString('N'); client_session_id = $Context.SessionId
        turn_id = $Context.TurnId; stop_hook_active = $(if ($Context.StopHookActive) { 'true' } else { 'false' })
        tool_call_id = $Context.ToolCallId; client = (Get-NormaClientName); plugin_version = $Context.Config.Version
        os = (Get-NormaOsName); installation_id = (Get-NormaInstallationId); model = $model; remote_url = [string]$Context.Repository.RemoteUrl
    }
    return @($pairs.Keys | ForEach-Object { @{ Name = $_; Value = [string]$pairs[$_] } })
}

function Resolve-NormaTokenFailure {
    param($Context, $Access, [int]$FileCount)
    if ($Access.NotChecked) { return (Resolve-NormaUnchecked $Context $Access.Message) }
    return (Resolve-NormaUnchecked $Context (Get-NormaUnavailableText $FileCount))
}

function Invoke-NormaCheck {
    param($Context, $Files, [string]$Endpoint)
    Write-NormaLastCheckMarker $Context
    $access = Get-NormaAccessToken $Context.Config
    if (-not $access.Token) { return (Resolve-NormaTokenFailure -Context $Context -Access $access -FileCount $Files.Count) }
    $Context.Token = $access.Token
    $Context.Endpoint = $Endpoint
    $Context.Fields = Get-NormaHookField $Context
    $result = Invoke-NormaBatchList $Context @(Split-NormaBatch $Files)
    return (Resolve-NormaResult -Context $Context -Result $result -FileCount $Files.Count)
}

function Resolve-NormaResult {
    param($Context, $Result, [int]$FileCount)
    if ($Result.Status -eq 'Unauthorized') {
        Clear-NormaCredential $Context.Config.Issuer
        return (Resolve-NormaTokenFailure -Context $Context -Access (Get-NormaAccessToken $Context.Config) -FileCount $FileCount)
    }
    if ($Result.Status -ne 'Ok') { return (Resolve-NormaUnchecked $Context (Get-NormaUnavailableText $FileCount)) }
    if ($Result.WhenUnchecked) { Save-NormaWhenUnchecked $Result.WhenUnchecked }
    $lines = @((Format-NormaProgress ('checking ' + (Get-NormaFilesText $FileCount) + '...')))
    return $lines + @(Merge-NormaAnswer $Result.Answers)
}

# The lines about this machine and this folder. Nothing here asks the server.
function Get-NormaStatusLocalLine {
    param($Context, [string]$RemoteUrl)
    $login = if (Read-NormaCredential $Context.Config.Issuer) { 'logged in' } else { 'not logged in' }
    $folder = if ($RemoteUrl) { $RemoteUrl } else { 'none. ' + $script:NormaNoRemoteText }
    return @(
        ('Norma plugin version: ' + $Context.Config.Version),
        ('Norma login: ' + $login + ' (' + $Context.Config.Issuer + ')'),
        ('Repository of this folder: ' + $folder),
        ('When Norma cannot check: ' + (Read-NormaWhenUnchecked))
    )
}

function Invoke-NormaStatus {
    param($Context)
    $remote = Get-NormaRepository $Context.Cwd
    $remoteUrl = $(if ($remote -and $remote.RemoteUrl) { $remote.RemoteUrl } else { '' })
    $answer = Get-NormaStatusAnswer -Config $Context.Config -RemoteUrl $remoteUrl
    return @(Get-NormaStatusLocalLine $Context $remoteUrl) + @(Get-NormaServerStatusLine $answer.State $answer.Body $answer.Retry) + @(Get-NormaLastCheckLine $Context.Config.ApiBase $remoteUrl)
}
