# Unit tests of CommitCommand.ps1 with the cases that commit_command.sh also runs (tests/cases/commit-commands.json).
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    . (Join-Path $Root 'scripts\lib\CommitCommand.ps1')
    $script:Cases = Get-Content -Raw -LiteralPath (Join-Path $Root 'tests\cases\commit-commands.json') | ConvertFrom-Json
}

Describe 'Get-NormaCommitForm' {
    It 'gives the commit form of every shared case' {
        $failures = @()
        foreach ($case in $Cases) {
            $form = Get-NormaCommitForm $case.command
            if ($form.IsCommit -ne $case.isCommit -or $form.IsPlain -ne $case.isPlain -or $form.RepoPath -ne $case.repoPath) {
                $failures += ($case.name + ': ' + $case.command)
            }
        }
        $failures | Should -BeNullOrEmpty
    }

    It 'Test-NormaGitCommit is false for git commit-tree' {
        Test-NormaGitCommit 'git commit-tree abc' | Should -BeFalse
        Test-NormaGitCommit 'git -C x commit -m y' | Should -BeTrue
    }
}
