# Unit tests of Output.ps1 with tests/cases/answers-merge.json and tests/cases/json-strings.json.
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    . (Join-Path $Root 'scripts\lib\Output.ps1')
    $script:Merge = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $Root 'tests\cases\answers-merge.json') | ConvertFrom-Json
    $script:Strings = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $Root 'tests\cases\json-strings.json') | ConvertFrom-Json
}

Describe 'ConvertTo-NormaJsonText' {
    It 'escapes the shared cases' {
        foreach ($case in $Strings) {
            if ($case.unescapeOnly) { continue }
            ConvertTo-NormaJsonText $case.text | Should -BeExactly $case.json
        }
    }

    It 'escapes a control character as a unicode escape' {
        ConvertTo-NormaJsonText ([string][char]1) | Should -BeExactly '\u0001'
    }
}

Describe 'Merge-NormaAnswer' {
    It 'prints the progress lines first and one final object' {
        foreach ($case in $Merge) {
            $answers = @($case.answers | ForEach-Object { @{ Lines = @($_) } })
            $lines = @(Merge-NormaAnswer $answers)
            $lines[$lines.Count - 1] | Should -BeExactly $case.final
            @($lines | Where-Object { $_.Contains('"type":"progress"') }).Count | Should -Be @($case.progress).Count
        }
    }
}
