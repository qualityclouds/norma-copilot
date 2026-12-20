# The result of the last live check of this machine, one small file for each Norma API and repository (QSA-2922).
# The hook saves it after it printed the answer. The status command reads it. The file holds no token and no file content.
# It is in the secret folder, not in COPILOT_PLUGIN_DATA: the skill that runs status has no COPILOT_PLUGIN_DATA.

$script:NormaLastCheckMax = 400
$script:NormaLastCheckMarker = $null

function Get-NormaLastCheckPath {
    param([string]$ApiBase, [string]$Remote)
    return (Join-Path (Get-NormaSecretFolder) ('last-check-' + (Get-NormaIssuerKey ($ApiBase + "`n" + $Remote))))
}

# Invoke-NormaCheck calls it when it starts to check a repository. A path that makes no check (no remote, a refused
# tool, a split commit) leaves no marker.
function Write-NormaLastCheckMarker {
    param($Context)
    $script:NormaLastCheckMarker = @{ Event = $Context.HookEvent; ApiBase = $Context.Config.ApiBase; Remote = [string]$Context.Repository.RemoteUrl }
}

# The decision (allowed, blocked or refused) and one line of text with the progress messages and the first line of the
# reason, without control characters and with at most 400 characters.
function Get-NormaLastCheckSummary {
    param([string[]]$Lines)
    $pattern = '^\{\s*"type"\s*:\s*"progress"'
    $parts = @($Lines | Where-Object { $_ -match $pattern } | ForEach-Object { Get-NormaCleanText ((ConvertFrom-Json $_).message) })
    $final = @($Lines | Where-Object { $_.StartsWith('{') -and $_ -notmatch $pattern } | Select-Object -Last 1)
    $kind = if ($final) { Get-NormaAnswerKind $final[0] } else { 'allow' }
    $decision = switch ($kind) { 'block' { 'blocked' } 'deny' { 'refused' } default { 'allowed' } }
    $answer = if ($final) { ConvertFrom-Json $final[0] } else { $null }
    $reason = if ($answer.reason) { [string]$answer.reason } elseif ($answer.permissionDecisionReason) { [string]$answer.permissionDecisionReason } else { '' }
    $first = Get-NormaCleanText (($reason -split "`n")[0])
    $text = (@($parts) + @($first) | Where-Object { $_ }) -join ' '
    return @{ Decision = $decision; Message = $text.Substring(0, [math]::Min($text.Length, $script:NormaLastCheckMax)) }
}

# A temporary file, then a rename. An error is ignored: the hook never fails for this.
function Write-NormaLastCheck {
    param([string]$Path, $Marker, $Summary)
    $time = [datetime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [System.Globalization.CultureInfo]::InvariantCulture)
    $text = "time=$time`nevent=$($Marker.Event)`ndecision=$($Summary.Decision)`nmessage=$($Summary.Message)`n"
    $temp = $Path + '.tmp' + [System.Diagnostics.Process]::GetCurrentProcess().Id
    try {
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $Path))
        [System.IO.File]::WriteAllText($temp, $text, (New-Object System.Text.UTF8Encoding($false)))
        Move-Item -LiteralPath $temp -Destination $Path -Force
    } catch {
        Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
    }
}

# Saves the result of the check that the hook made, from the lines that it printed. Nothing is saved without a marker.
function Save-NormaLastCheck {
    param([string[]]$Lines)
    $marker = $script:NormaLastCheckMarker
    if (-not $marker -or -not $marker.Remote) { return }
    Write-NormaLastCheck -Path (Get-NormaLastCheckPath $marker.ApiBase $marker.Remote) -Marker $marker -Summary (Get-NormaLastCheckSummary $Lines)
}

function Get-NormaLastCheckValue {
    param([string]$Text, [string]$Key)
    $match = [regex]::Match($Text, '(?m)^' + $Key + '=(.*?)\r?$')
    return $match.Groups[1].Value
}

function Get-NormaLastCheckPhrase {
    param([string]$HookEvent, [string]$Decision)
    switch ($HookEvent + '/' + $Decision) {
        'preToolUse/allowed' { return 'before commit, the commit was allowed' }
        'preToolUse/refused' { return 'before commit, the commit was refused' }
        'agentStop/allowed' { return 'end of turn, the changes were allowed' }
        'agentStop/blocked' { return 'end of turn, the agent was asked to fix issues' }
        default { return 'the result is not known' }
    }
}

# The status line for the repository of this folder.
function Get-NormaLastCheckLine {
    param([string]$ApiBase, [string]$Remote)
    $none = 'Last live check on this machine: none yet'
    $path = Get-NormaLastCheckPath $ApiBase $Remote
    if (-not $Remote -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { return $none }
    $text = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
    $time = Get-NormaCleanText (Get-NormaLastCheckValue $text 'time')
    if (-not $time) { return $none }
    $message = Get-NormaCleanText (Get-NormaLastCheckValue $text 'message')
    $phrase = Get-NormaLastCheckPhrase (Get-NormaLastCheckValue $text 'event') (Get-NormaLastCheckValue $text 'decision')
    return ('Last live check on this machine: ' + $time + ', ' + $phrase + '.' + $(if ($message) { ' ' + $message } else { '' }))
}
