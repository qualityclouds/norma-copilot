# Unit tests of SessionLog.ps1 with the transcript fixtures.
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:NormaUtf8 = New-Object System.Text.UTF8Encoding($false)
    . (Join-Path $Root 'scripts\lib\SessionLog.ps1')

    function Get-Transcript {
        param([string]$Name)
        return (Join-Path $Root ('tests\fixtures\transcripts\' + $Name))
    }
}

Describe 'Get-NormaModel' {
    It 'takes the model of the line of the same toolCallId, not the last one' {
        Get-NormaModel (Get-Transcript 'two-calls.jsonl') 'call-1' | Should -BeExactly 'claude-sonnet-4.5'
        Get-NormaModel (Get-Transcript 'two-calls.jsonl') 'call-2' | Should -BeExactly 'gpt-5'
    }

    It 'takes the last model when the call is not in the log' {
        Get-NormaModel (Get-Transcript 'two-calls.jsonl') 'call-9' | Should -BeExactly 'gpt-5'
    }

    It 'answers unknown when every model is null' {
        Get-NormaModel (Get-Transcript 'model-null.jsonl') 'call-1' | Should -BeExactly 'unknown'
    }

    It 'skips a null model and takes the model of an earlier line' {
        Get-NormaModel (Get-Transcript 'model-null-then-model.jsonl') 'call-1' | Should -BeExactly 'gpt-5'
    }

    It 'ignores a model name that is escaped inside a text' {
        Get-NormaModel (Get-Transcript 'model-escaped.jsonl') '' | Should -BeExactly 'real-model'
    }

    It 'answers unknown when the transcript path is empty or the file is missing' {
        Get-NormaModel '' 'call-1' | Should -BeExactly 'unknown'
        Get-NormaModel (Get-Transcript 'missing.jsonl') 'call-1' | Should -BeExactly 'unknown'
    }

    It 'answers unknown as the client: no signal tells GitHub Copilot CLI and VS Code apart' {
        Get-NormaClientName | Should -BeExactly 'unknown'
    }
}
