# Unit tests of TurnState.ps1: the turn snapshot, the block reason and the changed files (tests/cases/changed-files.json).
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:NormaRoot = $Root
    $script:NormaUtf8 = New-Object System.Text.UTF8Encoding($false)
    . (Join-Path $Root 'scripts\lib\TurnState.ps1')
    $script:Cases = Get-Content -Raw -LiteralPath (Join-Path $Root 'tests\cases\changed-files.json') | ConvertFrom-Json
    $script:Data = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-ts-' + [guid]::NewGuid().ToString('N'))
    $env:COPILOT_PLUGIN_DATA = $Data
}

AfterAll {
    $env:COPILOT_PLUGIN_DATA = $null
    Remove-Item -LiteralPath $Data -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Find-NormaTurnChange' {
    It 'follows the shared cases' {
        foreach ($case in $Cases) {
            $turn = $null
            if ($null -ne $case.snapshot) {
                $snapshot = @{}
                foreach ($property in $case.snapshot.PSObject.Properties) { $snapshot[$property.Name] = $property.Value }
                $turn = @{ TurnId = 't'; Snapshot = $snapshot }
            }
            $hashes = @{}
            foreach ($property in $case.hashes.PSObject.Properties) { $hashes[$property.Name] = $property.Value }
            $dirty = @($case.dirty | ForEach-Object { @{ Path = $_.path; OldPath = $_.oldPath } })
            $changed = @(Find-NormaTurnChange $turn $dirty $hashes | ForEach-Object { $_.Path })
            ($changed -join ',') | Should -BeExactly (@($case.changed) -join ',') -Because $case.name
        }
    }
}

Describe 'turn state files' {
    It 'writes and reads a turn with its snapshot' {
        $folder = Get-NormaSessionFolder 's-turn'
        Save-NormaTurn $folder 'turn-1' @{ 'a.py' = 'h1'; 'b c.py' = 'h2' }
        $turn = Read-NormaTurn $folder
        $turn.TurnId | Should -BeExactly 'turn-1'
        $turn.Snapshot['b c.py'] | Should -BeExactly 'h2'
    }

    It 'returns nothing when there is no turn' {
        Read-NormaTurn (Get-NormaSessionFolder 's-empty') | Should -BeNullOrEmpty
    }

    It 'keeps the turn for a prompt that equals the last block reason, ignoring spaces' {
        $folder = Get-NormaSessionFolder 's-block'
        Save-NormaBlockReason $folder 'Norma found  a secret.'
        Test-NormaBlockContinuation $folder "Norma found a secret.`n" | Should -BeTrue
        Test-NormaBlockContinuation $folder 'another prompt' | Should -BeFalse
    }

    It 'makes a safe folder name from the session id' {
        (Get-NormaSessionFolder '../x y') | Should -BeLike '*sessions\___x_y'
    }
}
