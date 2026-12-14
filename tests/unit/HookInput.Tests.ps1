# Unit tests of HookInput.ps1 with the hook input fixtures of Copilot CLI (camelCase) and VS Code (snake_case).
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    . (Join-Path $Root 'scripts\lib\HookInput.ps1')

    function Read-Fixture {
        param([string]$Name)
        return ConvertFrom-Json (Get-Content -Raw -LiteralPath (Join-Path $Root ('tests\fixtures\hook-input\' + $Name)))
    }
}

Describe 'Get-NormaField' {
    It 'reads the camelCase name and the snake_case name' {
        $cli = Read-Fixture 'copilot-cli\preToolUse-powershell-commit.json'
        $code = Read-Fixture 'vscode\pre-tool-use.json'
        Get-NormaField $cli @('sessionId', 'session_id') | Should -BeExactly '00000000-0000-4000-8000-000000000001'
        Get-NormaField $code @('sessionId', 'session_id') | Should -BeExactly 's2'
        Get-NormaField $code @('toolCallId', 'tool_use_id') | Should -BeExactly 'call-3'
    }

    It 'returns null for a missing field' {
        $start = Read-Fixture 'copilot-cli\sessionStart.json'
        Get-NormaField $start @('transcriptPath', 'transcript_path') | Should -BeNullOrEmpty
        [bool](Get-NormaField $start @('stopHookActive', 'stop_hook_active')) | Should -BeFalse
    }

    It 'reads stop_hook_active of the agentStop of Copilot CLI, false at first and true after a block' {
        [bool](Get-NormaField (Read-Fixture 'copilot-cli\agentStop.json') @('stop_hook_active', 'stopHookActive')) | Should -BeFalse
        [bool](Get-NormaField (Read-Fixture 'copilot-cli\agentStop-after-block.json') @('stop_hook_active', 'stopHookActive')) | Should -BeTrue
    }

    It 'reads stop_hook_active from the VS Code input' {
        [bool](Get-NormaField (Read-Fixture 'vscode\agent-stop.json') @('stop_hook_active', 'stopHookActive')) | Should -BeTrue
    }
}

Describe 'Get-NormaToolCommand' {
    It 'reads toolArgs as an object' {
        Get-NormaToolCommand (Read-Fixture 'copilot-cli\preToolUse-powershell-commit.json') | Should -BeExactly 'git commit -m add'
    }

    It 'reads toolArgs as a JSON string' {
        $hookInput = Read-Fixture 'copilot-cli\preToolUse-powershell-commit.json'
        $hookInput.toolArgs = ($hookInput.toolArgs | ConvertTo-Json -Compress)
        Get-NormaToolCommand $hookInput | Should -BeExactly 'git commit -m add'
    }

    It 'reads tool_input of VS Code' {
        Get-NormaToolCommand (Read-Fixture 'vscode\pre-tool-use.json') | Should -BeExactly 'git commit -m x'
    }

    It 'returns an empty string for the MCP live_check input and when there are no tool arguments' {
        Get-NormaToolCommand (Read-Fixture 'copilot-cli\preToolUse-mcp-live_check.json') | Should -BeExactly ''
        Get-NormaToolCommand (Read-Fixture 'copilot-cli\sessionStart.json') | Should -BeExactly ''
    }

    It 'returns a toolArgs string that is not JSON as it is' {
        Get-NormaToolCommand ([pscustomobject]@{ toolArgs = 'git commit' }) | Should -BeExactly 'git commit'
    }
}

Describe 'Test-NormaRefusedTool' {
    It 'refuses the Norma MCP tools by their suffix only' {
        Test-NormaRefusedTool 'norma-live_check' | Should -BeTrue
        Test-NormaRefusedTool 'x-register_applied_actions' | Should -BeTrue
        Test-NormaRefusedTool 'bash' | Should -BeFalse
        Test-NormaRefusedTool '' | Should -BeFalse
    }
}
