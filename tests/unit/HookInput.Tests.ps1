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
        $cli = Read-Fixture 'copilot-cli\pre-tool-use-object.json'
        $code = Read-Fixture 'vscode\pre-tool-use.json'
        Get-NormaField $cli @('sessionId', 'session_id') | Should -BeExactly 's1'
        Get-NormaField $code @('sessionId', 'session_id') | Should -BeExactly 's2'
        Get-NormaField $code @('toolCallId', 'tool_use_id') | Should -BeExactly 'call-3'
    }

    It 'returns null for a missing field and for a transcriptPath that is null' {
        $old = Read-Fixture 'copilot-cli\agent-stop-old-shape.json'
        Get-NormaField $old @('transcriptPath', 'transcript_path') | Should -BeNullOrEmpty
        Get-NormaField $old @('stopHookActive', 'stop_hook_active') | Should -BeNullOrEmpty
        [bool](Get-NormaField $old @('stopHookActive', 'stop_hook_active')) | Should -BeFalse
    }

    It 'reads stop_hook_active from the VS Code input' {
        [bool](Get-NormaField (Read-Fixture 'vscode\agent-stop.json') @('stop_hook_active', 'stopHookActive')) | Should -BeTrue
    }
}

Describe 'Get-NormaToolCommand' {
    It 'reads toolArgs as an object' {
        Get-NormaToolCommand (Read-Fixture 'copilot-cli\pre-tool-use-object.json') | Should -BeExactly 'git commit -m x'
    }

    It 'reads toolArgs as a JSON string' {
        Get-NormaToolCommand (Read-Fixture 'copilot-cli\pre-tool-use-string-args.json') | Should -BeExactly 'git commit -m "a b"'
    }

    It 'reads tool_input of VS Code' {
        Get-NormaToolCommand (Read-Fixture 'vscode\pre-tool-use.json') | Should -BeExactly 'git commit -m x'
    }

    It 'returns an empty string when there are no tool arguments' {
        Get-NormaToolCommand (Read-Fixture 'copilot-cli\agent-stop-old-shape.json') | Should -BeExactly ''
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
