# Output of the hook: JSON text, progress lines, and the one final object (D5).

function ConvertTo-NormaJsonText {
    param([string]$Text)
    $builder = New-Object System.Text.StringBuilder
    foreach ($char in $Text.ToCharArray()) {
        $code = [int]$char
        switch ($code) {
            34 { [void]$builder.Append('\"') }
            92 { [void]$builder.Append('\\') }
            10 { [void]$builder.Append('\n') }
            13 { [void]$builder.Append('\r') }
            9 { [void]$builder.Append('\t') }
            default {
                if ($code -lt 32) { [void]$builder.Append(('\u{0:x4}' -f $code)) } else { [void]$builder.Append($char) }
            }
        }
    }
    return $builder.ToString()
}

# The progress lines of the script have the same Norma: prefix as the ones of the server (D5).
function Format-NormaProgress {
    param([string]$Message)
    return '{"type":"progress","message":"Norma: ' + (ConvertTo-NormaJsonText $Message) + '"}'
}

# 1 file, 3 files; and the same words as the server for not available (F-52).
function Get-NormaFilesText {
    param([int]$Count)
    if ($Count -eq 1) { return '1 file' }
    return ($Count.ToString() + ' files')
}

function Get-NormaUnavailableText {
    param([int]$Count)
    $verb = if ($Count -eq 1) { 'is' } else { 'are' }
    return ('Norma is not available. ' + (Get-NormaFilesText $Count) + ' ' + $verb + ' not checked.')
}

function Format-NormaBlock {
    param([string]$Reason)
    return '{"decision":"block","reason":"' + (ConvertTo-NormaJsonText $Reason) + '"}'
}

function Format-NormaDeny {
    param([string]$Reason)
    return '{"permissionDecision":"deny","permissionDecisionReason":"' + (ConvertTo-NormaJsonText $Reason) + '"}'
}

function Get-NormaRawReason {
    param([string]$FinalLine)
    $match = [regex]::Match($FinalLine, '"(?:reason|permissionDecisionReason)"\s*:\s*"((?:\\.|[^"\\])*)"')
    if ($match.Success) { return $match.Groups[1].Value }
    return ''
}

function Get-NormaAnswerKind {
    param([string]$FinalLine)
    if ($FinalLine -match '"decision"\s*:\s*"block"') { return 'block' }
    if ($FinalLine -match '"permissionDecision"\s*:\s*"deny"') { return 'deny' }
    return 'allow'
}

function Merge-NormaAnswer {
    param([object[]]$Answers)
    $progress = @()
    $kinds = @{ block = @(); deny = @() }
    foreach ($answer in $Answers) {
        $lines = @($answer.Lines)
        if ($lines.Count -eq 0) { continue }
        $progress += @($lines | Select-Object -First ($lines.Count - 1))
        $final = $lines[$lines.Count - 1]
        $kind = Get-NormaAnswerKind $final
        if ($kind -ne 'allow') { $kinds[$kind] += (Get-NormaRawReason $final) }
    }
    return @($progress) + (Get-NormaFinalObject $kinds)
}

function Get-NormaFinalObject {
    param($Kinds)
    if ($Kinds.block.Count -gt 0) { return '{"decision":"block","reason":"' + ($Kinds.block -join '\n\n') + '"}' }
    if ($Kinds.deny.Count -gt 0) { return '{"permissionDecision":"deny","permissionDecisionReason":"' + ($Kinds.deny -join '\n\n') + '"}' }
    return '{}'
}
