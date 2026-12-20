# Unit tests of LastCheck.ps1 with tests/cases/last-check.json. last_check.bats runs the same cases on bash.
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:NormaUtf8 = New-Object System.Text.UTF8Encoding($false)
    . (Join-Path $Root 'scripts\lib\TurnState.ps1')
    . (Join-Path $Root 'scripts\lib\CredentialStore.ps1')
    . (Join-Path $Root 'scripts\lib\Output.ps1')
    . (Join-Path $Root 'scripts\lib\StatusView.ps1')
    . (Join-Path $Root 'scripts\lib\LastCheck.ps1')
    $script:Cases = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $Root 'tests\cases\last-check.json') | ConvertFrom-Json
    $script:Folder = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-last-' + [guid]::NewGuid().ToString('N'))
    $script:OldLocalAppData = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $Folder
    $script:Api = 'https://api.example.test'
    $script:Demo = 'https://github.com/acme/demo.git'
    # PowerShell 7 turns an ISO date of the JSON file into a date: the test writes it back as text.
    function Get-TestTime { param($Value) if ($Value -is [datetime]) { return $Value.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'") } return [string]$Value }
    function New-TestMarker { param($Remote) $script:NormaLastCheckMarker = @{ Event = 'preToolUse'; ApiBase = $Api; Remote = $Remote } }
}

AfterAll {
    $env:LOCALAPPDATA = $OldLocalAppData
    Remove-Item -LiteralPath $Folder -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'LastCheck.ps1' {
    BeforeEach {
        Remove-Item -LiteralPath $Folder -Recurse -Force -ErrorAction SilentlyContinue
        $script:NormaLastCheckMarker = $null
    }

    It 'gives the decision and the text of every shared case' {
        foreach ($case in $Cases.save) {
            $summary = Get-NormaLastCheckSummary ([string[]]$case.lines)
            $summary.Decision | Should -BeExactly $case.decision -Because $case.name
            $summary.Message | Should -BeExactly $case.message -Because $case.name
        }
    }

    It 'cuts the text at 400 characters' {
        $summary = Get-NormaLastCheckSummary @(('{"decision":"block","reason":"' + ('x' * 500) + '"}'))
        $summary.Decision | Should -BeExactly 'blocked'
        $summary.Message.Length | Should -Be 400
    }

    It 'prints the line of every shared case' {
        foreach ($case in $Cases.show) {
            Remove-Item -LiteralPath $Folder -Recurse -Force -ErrorAction SilentlyContinue
            if ($case.file) {
                $path = Get-NormaLastCheckPath $Api $case.remote
                [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $path))
                $text = "time=$(Get-TestTime $case.file.time)`nevent=$($case.file.event)`ndecision=$($case.file.decision)`nmessage=$($case.file.message)`n"
                [System.IO.File]::WriteAllText($path, $text, $NormaUtf8)
            } elseif ($case.PSObject.Properties['raw']) {
                $path = Get-NormaLastCheckPath $Api $case.remote
                [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $path))
                [System.IO.File]::WriteAllText($path, [string]$case.raw, $NormaUtf8)
            }
            Get-NormaLastCheckLine $Api $case.remote | Should -BeExactly $case.line -Because $case.name
        }
    }

    It 'saves the file of the marked repository, and no file without a marker' {
        Save-NormaLastCheck @('{}')
        Test-Path -LiteralPath $Folder | Should -BeFalse
        New-TestMarker $Demo
        Save-NormaLastCheck @('{"type":"progress","message":"Norma: checking 1 file..."}', '{"permissionDecision":"deny","permissionDecisionReason":"no"}')
        $text = [System.IO.File]::ReadAllText((Get-NormaLastCheckPath $Api $Demo))
        $text | Should -Match '(?m)^decision=refused\r?$'
        $text | Should -Match '(?m)^event=preToolUse\r?$'
        $text | Should -Match '(?m)^time=20\d\d-\d\d-\d\dT\d\d:\d\d:\d\dZ\r?$'
        @(Get-ChildItem -LiteralPath (Get-NormaSecretFolder) -Filter '*.tmp*') | Should -HaveCount 0
    }

    It 'does not read the file of another repository or another API' {
        New-TestMarker $Demo
        Save-NormaLastCheck @('{}')
        Get-NormaLastCheckLine $Api $Demo | Should -BeLike '*before commit, the commit was allowed*'
        Get-NormaLastCheckLine $Api 'https://github.com/acme/other.git' | Should -BeExactly 'Last live check on this machine: none yet'
        Get-NormaLastCheckLine 'https://other-api.example.test' $Demo | Should -BeExactly 'Last live check on this machine: none yet'
    }

    It 'ignores a write error: no output and no exception' {
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent (Get-NormaSecretFolder)))
        [System.IO.File]::WriteAllText((Get-NormaSecretFolder), 'a file where the folder should be')
        New-TestMarker $Demo
        { Save-NormaLastCheck @('{}') } | Should -Not -Throw
    }
}
