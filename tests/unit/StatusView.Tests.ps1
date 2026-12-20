# Unit tests of StatusView.ps1 (the server lines of the status command) with tests/cases/status-answers.json.
# status_view.bats runs the same cases on bash, so both scripts print the same lines.
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    . (Join-Path $Root 'scripts\lib\NormaApi.ps1')
    . (Join-Path $Root 'scripts\lib\StatusView.ps1')
    $script:Cases = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $Root 'tests\cases\status-answers.json') | ConvertFrom-Json
}

Describe 'Get-NormaServerStatusLine' {
    It 'prints the lines of every shared case' {
        foreach ($case in $Cases) {
            $state = if ($case.state) { $case.state } else { Get-NormaStatusState $case.code }
            $lines = @(Get-NormaServerStatusLine $state $case.body $case.retry)
            $lines -join "`n" | Should -BeExactly (@($case.lines) -join "`n") -Because $case.name
        }
    }

    It 'prints the recorded time as the text of the answer, not as a date of the culture' {
        $body = '{"account":null,"organisation":null,"repository":null,"last_live_check":{"checked_at":"2026-12-14T14:02:11Z"}}'
        @(Get-NormaServerStatusLine 'ok' $body '')[3] | Should -BeExactly 'Last live check that Norma recorded: 2026-12-14T14:02:11Z'
    }
}

Describe 'Get-NormaCleanText' {
    It 'removes control and bidi characters and keeps other text' {
        Get-NormaCleanText ("a`nb`tc" + [char]0x1b + "[0m" + [char]0x7f) | Should -BeExactly 'abc[0m'
        Get-NormaCleanText ('x' + [char]0x202e + 'y' + [char]0x2066 + 'z' + [char]0x061c) | Should -BeExactly 'xyz'
        Get-NormaCleanText ('Compa' + [char]0xf1 + [char]0xed + 'a') | Should -BeExactly ('Compa' + [char]0xf1 + [char]0xed + 'a')
    }
}

Describe 'Get-NormaStatusState' {
    It 'maps the HTTP code' {
        Get-NormaStatusState 200 | Should -BeExactly 'ok'
        Get-NormaStatusState 401 | Should -BeExactly 'invalid'
        Get-NormaStatusState 429 | Should -BeExactly 'busy'
        foreach ($code in 0, 403, 500, 503) { Get-NormaStatusState $code | Should -BeExactly 'unavailable' }
    }
}
