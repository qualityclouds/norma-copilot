# The hook input that GitHub Copilot writes to stdin (camelCase; the snake_case names are read too).

function Read-NormaHookInput {
    try {
        $memory = New-Object System.IO.MemoryStream
        [Console]::OpenStandardInput().CopyTo($memory)
        $text = (New-Object System.Text.UTF8Encoding($false)).GetString($memory.ToArray())
        $text = $text.TrimStart([char]0xFEFF)
        if (-not $text.Trim()) { return New-Object PSObject }
        return ConvertFrom-Json $text
    } catch {
        $script:NormaLastError = 'input: ' + $_.Exception.GetType().Name + ' ' + $_.Exception.Message + ' (first bytes: ' + ((@($memory.ToArray() | Select-Object -First 8) | ForEach-Object { $_.ToString('x2') }) -join ' ') + ')'
        return New-Object PSObject
    }
}

function Get-NormaField {
    param($HookInput, [string[]]$Names)
    foreach ($name in $Names) {
        $property = $HookInput.PSObject.Properties[$name]
        if ($property -and $null -ne $property.Value) { return $property.Value }
    }
    return $null
}

function Get-NormaToolCommand {
    param($HookInput)
    $toolArgs = Get-NormaField $HookInput @('toolArgs', 'tool_input')
    if ($null -eq $toolArgs) { return '' }
    if ($toolArgs -is [string]) {
        try { $toolArgs = ConvertFrom-Json $toolArgs } catch { return $toolArgs }
    }
    $command = Get-NormaField $toolArgs @('command', 'cmd')
    if ($command -is [string]) { return $command }
    return ''
}

function Test-NormaRefusedTool {
    param([string]$ToolName)
    if (-not $ToolName) { return $false }
    return ($ToolName -match '-(live_check|register_applied_actions)$')
}
