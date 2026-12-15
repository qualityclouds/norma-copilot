# Unit tests of Git.ps1: git is resolved to an absolute path, never from the current folder.
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    . (Join-Path $Root 'scripts\lib\Git.ps1')
}

Describe 'Invoke-NormaGit' {
    It 'does not run a git.exe planted in the current folder' {
        $work = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-git-' + [guid]::NewGuid())
        New-Item -ItemType Directory -Path $work | Out-Null
        # PowerShell 7 has no Add-Type -OutputAssembly: plant a copy of cmd.exe. Real git prints "git version", the copy prints the Windows banner.
        Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\cmd.exe') -Destination (Join-Path $work 'git.exe')
        try {
            $script:NormaGitPath = $null
            Push-Location $work
            try { $result = Invoke-NormaGit $work @('--version') } finally { Pop-Location }
            (ConvertFrom-NormaGitByte $result.Bytes) | Should -BeLike 'git version*'
        } finally {
            Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'resolves git to an absolute path' {
        $script:NormaGitPath = $null
        [System.IO.Path]::IsPathRooted((Get-NormaGitPath)) | Should -BeTrue
    }
}

Describe 'Get-NormaRemoteWithoutCredential' {
    It 'removes the credentials of an http remote and keeps the rest' {
        $cases = Get-Content -LiteralPath (Join-Path $Root 'tests\cases\remote-urls.json') -Raw | ConvertFrom-Json
        foreach ($case in $cases) { Get-NormaRemoteWithoutCredential $case.remote | Should -BeExactly $case.want -Because $case.name }
    }
}
