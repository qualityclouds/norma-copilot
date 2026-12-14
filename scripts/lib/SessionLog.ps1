# The AI model, read from the session log of GitHub Copilot (F-76a), and the names of the client and the OS.

$script:NormaModelPattern = '(?<!\\)"model"\s*:\s*"([^"\\]+)"'

function Read-NormaLogTail {
    param([string]$Path, [long]$Bytes)
    try {
        $stream = New-Object System.IO.FileStream($Path, 'Open', 'Read', 'ReadWrite')
        try {
            $start = [math]::Max(0, $stream.Length - $Bytes)
            [void]$stream.Seek($start, 'Begin')
            $buffer = New-Object byte[] ($stream.Length - $start)
            [void]$stream.Read($buffer, 0, $buffer.Length)
            return $script:NormaUtf8.GetString($buffer)
        } finally { $stream.Dispose() }
    } catch {
        return ''
    }
}

function Find-NormaModelInText {
    param([string]$Text, [string]$ToolCallId)
    if ($ToolCallId) {
        $call = [regex]::Matches($Text, '(?m)^.*"type"\s*:\s*"tool\.execution_start".*$') | Where-Object { $_.Value.Contains($ToolCallId) } | Select-Object -Last 1
        if ($call) {
            $found = [regex]::Match($call.Value, $script:NormaModelPattern)
            if ($found.Success) { return $found.Groups[1].Value }
        }
    }
    $last = [regex]::Matches($Text, $script:NormaModelPattern) | Select-Object -Last 1
    if ($last) { return $last.Groups[1].Value }
    return $null
}

function Get-NormaModel {
    param([string]$TranscriptPath, [string]$ToolCallId)
    if (-not $TranscriptPath -or -not (Test-Path -LiteralPath $TranscriptPath -PathType Leaf)) { return 'unknown' }
    $model = Find-NormaModelInText (Read-NormaLogTail $TranscriptPath 1048576) $ToolCallId
    if (-not $model) { $model = Find-NormaModelInText (Read-NormaLogTail $TranscriptPath ([long]::MaxValue / 2)) $ToolCallId }
    if ($model) { return $model }
    return 'unknown'
}

function Get-NormaClientName {
    return 'copilot-cli'
}

function Get-NormaOsName {
    return 'windows'
}
