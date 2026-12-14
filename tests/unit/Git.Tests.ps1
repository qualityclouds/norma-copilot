# Unit tests of Git.ps1: git is resolved to an absolute path, never from the current folder.
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    . (Join-Path $Root 'scripts\lib\Git.ps1')
}

Describe 'Invoke-NormaGit' {
    It 'does not run a git.exe planted in the current folder' {
        $work = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-git-' + [guid]::NewGuid())
        New-Item -ItemType Directory -Path $work | Out-Null
        $marker = Join-Path $work 'planted-ran.txt'
        try {
            $source = 'using System.IO; class P { static void Main() { File.WriteAllText(@"' + $marker + '", "x"); } }'
            Add-Type -TypeDefinition $source -OutputAssembly (Join-Path $work 'git.exe') -OutputType ConsoleApplication
            $script:NormaGitPath = $null
            Push-Location $work
            try { [void](Invoke-NormaGit $work @('--version')) } finally { Pop-Location }
            Test-Path -LiteralPath $marker | Should -BeFalse
        } finally {
            Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'resolves git to an absolute path' {
        $script:NormaGitPath = $null
        [System.IO.Path]::IsPathRooted((Get-NormaGitPath)) | Should -BeTrue
    }
}
