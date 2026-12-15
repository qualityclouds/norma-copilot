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

Describe 'git aliases that stand for commit' {
    It 'treats an alias of the git config as a commit that is not plain' {
        $repo = Join-Path $TestDrive 'repo'
        git init -q $repo
        git -C $repo config alias.ci commit
        git -C $repo config alias.cm 'ci -v'
        git -C $repo config alias.st status
        . (Join-Path $Root 'scripts\lib\Git.ps1')
        foreach ($sub in 'ci', 'cm') {
            $form = Get-NormaCommitForm "git -C `"$repo`" $sub -m x"
            $form.IsCommit | Should -BeTrue
            $form.IsPlain | Should -BeFalse
        }
        (Get-NormaCommitForm "git -C `"$repo`" st").IsCommit | Should -BeFalse
    }
}
