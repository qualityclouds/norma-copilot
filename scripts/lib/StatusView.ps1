# The server lines of the status command (functional rule 58), read from the answer of GET /api/v1/plugin/copilot/status.
# Pure functions: no network and no file. Every value of the server goes through Get-NormaCleanText before it is printed.

# The text with no control character and no bidi control, so that a name that comes from the server cannot fake a line or
# turn the text around (C0 and DEL, C1, U+200E, U+200F, U+202A-202E, U+2066-2069, U+061C).
function Get-NormaCleanText {
    param($Text)
    if ($null -eq $Text) { return '' }
    return [regex]::Replace([string]$Text, '[\u0000-\u001F\u007F-\u009F\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]', '')
}

# The cleaned string or number of a property; empty for null or a missing property.
function Get-NormaStatusText {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return '' }
    return (Get-NormaCleanText $Object.$Name)
}

function Get-NormaAccountLine {
    param($Account)
    $name = Get-NormaStatusText $Account 'username'
    if (-not $name) { $name = Get-NormaStatusText $Account 'user_id' }
    return ('Norma account: ' + $(if ($name) { $name } else { 'not known' }))
}

function Get-NormaOrganisationLine {
    param($Organisation)
    $name = Get-NormaStatusText $Organisation 'name'
    if (-not $name) { $name = Get-NormaStatusText $Organisation 'id' }
    return ('Organization: ' + $(if ($name) { $name } else { 'not known' }))
}

# yes (name), or no. and the message of the server unchanged.
function Get-NormaRepositoryLine {
    param($Repository)
    $name = Get-NormaStatusText $Repository 'name'
    $message = Get-NormaStatusText $Repository 'message'
    $state = if ($Repository) { [string]$Repository.status } else { '' }
    if ($state -eq 'linked') { return ('Norma knows this repository: yes' + $(if ($name) { ' (' + $name + ')' } else { '' })) }
    if ($state -eq 'not_in_norma' -or $state -eq 'no_remote') { return ('Norma knows this repository: no.' + $(if ($message) { ' ' + $message } else { '' })) }
    return 'Norma knows this repository: not known'
}

# The time is read from the text of the answer, not from the parsed object: PowerShell 7 turns an ISO-8601 string into a
# date that prints in the format of the culture.
function Get-NormaRecordedLine {
    param($LastLiveCheck, [string]$Body)
    $time = ''
    $match = [regex]::Match($Body, '"checked_at"\s*:\s*"([^"\\]*)"')
    if ($LastLiveCheck -and $match.Success) { $time = Get-NormaCleanText $match.Groups[1].Value }
    return ('Last live check that Norma recorded: ' + $(if ($time) { $time } else { 'none' }))
}

# The four lines of a 200 answer. A body of another shape gives "not available".
function Get-NormaStatusReplyLine {
    param([string]$Body)
    $unavailable = @('Norma server: not available')
    if ($Body -notmatch '^\{.*\}$') { return $unavailable }
    try { $answer = ConvertFrom-Json $Body } catch { return $unavailable }
    if ($answer -isnot [System.Management.Automation.PSCustomObject]) { return $unavailable }
    return @(
        (Get-NormaAccountLine $answer.account),
        (Get-NormaOrganisationLine $answer.organisation),
        (Get-NormaRepositoryLine $answer.repository),
        (Get-NormaRecordedLine $answer.last_live_check $Body)
    )
}

function Get-NormaBusyLine {
    param([string]$Retry)
    $seconds = $Retry -replace '[^0-9]', ''
    if ($seconds) { return ('Norma server: busy, try again in ' + $seconds + ' seconds') }
    return 'Norma server: busy, try again later'
}

# State is not_logged_in, not_renewed, invalid, busy, unavailable or ok.
function Get-NormaServerStatusLine {
    param([string]$State, [string]$Body, [string]$Retry = '')
    switch ($State) {
        'not_logged_in' { return @('Norma server: not asked: the next live check opens the Norma login') }
        'not_renewed' { return @('Norma server: not asked: the login could not be renewed now') }
        'invalid' { return @('Norma server: the login is not valid (the next live check opens the Norma login again)') }
        'busy' { return @(Get-NormaBusyLine $Retry) }
        'ok' { return @(Get-NormaStatusReplyLine $Body) }
        default { return @('Norma server: not available') }
    }
}
