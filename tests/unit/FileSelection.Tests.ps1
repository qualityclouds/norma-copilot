# Unit tests of FileSelection.ps1 with tests/cases/batches.json.
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:NormaRoot = $Root
    . (Join-Path $Root 'scripts\lib\Git.ps1')
    . (Join-Path $Root 'scripts\lib\FileSelection.ps1')
    $script:Batches = Get-Content -Raw -LiteralPath (Join-Path $Root 'tests\cases\batches.json') | ConvertFrom-Json
}

Describe 'Split-NormaBatch' {
    It 'groups the files like the shared cases' {
        foreach ($case in $Batches) {
            $files = @($case.sizes | ForEach-Object { @{ Path = 'f'; New = (New-Object byte[] $_) } })
            $sizes = @(Split-NormaBatch $files | ForEach-Object { @($_).Count })
            ($sizes -join ' ') | Should -BeExactly ((@($case.batches) | ForEach-Object { [string]$_ }) -join ' ')
        }
    }
}

Describe 'Select-NormaSentFile' {
    It 'drops env files, documents and special modes and keeps the manifests' {
        $names = '.env', '.env.local', 'README.md', 'notes.txt', 'requirements.txt', 'app.py', 'data.csv'
        $files = @($names | ForEach-Object { @{ Path = $_; Mode = '100644' } })
        $kept = @(Select-NormaSentFile $files | ForEach-Object { $_.Path })
        ($kept -join ',') | Should -BeExactly 'requirements.txt,app.py'
    }

    It 'drops a symlink and a submodule' {
        $files = @(@{ Path = 'link.py'; Mode = '120000' }, @{ Path = 'sub'; Mode = '160000' }, @{ Path = 'run.sh'; Mode = '100755' })
        $kept = @(Select-NormaSentFile $files | ForEach-Object { $_.Path })
        ($kept -join ',') | Should -BeExactly 'run.sh'
    }

    It 'finds a NUL byte in the first 8000 bytes' {
        Test-NormaBinary ([byte[]](97, 0, 98)) | Should -BeTrue
        Test-NormaBinary ([byte[]](97, 98)) | Should -BeFalse
    }
}

Describe 'Select-NormaSentFile with the shared file-selection cases' {
    It 'keeps exactly the files that the cases mark as sent' {
        $cases = Get-Content -Raw -LiteralPath (Join-Path $Root 'tests\cases\file-selection.json') | ConvertFrom-Json
        foreach ($case in $cases) {
            $bytes = [System.Text.Encoding]::UTF8.GetBytes([string]$case.content)
            $file = @{ Path = $case.path; Mode = $case.mode }
            $kept = @(Select-NormaSentFile @($file)).Count -eq 1 -and -not (Test-NormaBinary $bytes)
            $kept | Should -Be ([bool]$case.sent) -Because $case.name
        }
    }
}

Describe 'Add-NormaFileContent from the disk' {
    It 'skips a file that is a link to a file outside the repository' {
        $repo = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-link-' + [guid]::NewGuid())
        New-Item -ItemType Directory -Path $repo | Out-Null
        try {
            Set-Content -LiteralPath (Join-Path $repo '..\norma-outside.txt') -Value 'secret'
            $linked = New-Item -ItemType SymbolicLink -Path (Join-Path $repo 'app.py') -Target (Join-Path $repo '..\norma-outside.txt') -ErrorAction SilentlyContinue
            if ($null -eq $linked) { Set-ItResult -Skipped -Because 'this system cannot create symbolic links'; return }
            $files = @(@{ Path = 'app.py'; OldPath = $null })
            @(Add-NormaFileContent $files $repo 'disk').Count | Should -Be 0
        } finally {
            Remove-Item -LiteralPath $repo -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath (Join-Path ([System.IO.Path]::GetTempPath()) 'norma-outside.txt') -Force -ErrorAction SilentlyContinue
        }
    }

    It 'reads a regular file' {
        $repo = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-reg-' + [guid]::NewGuid())
        New-Item -ItemType Directory -Path $repo | Out-Null
        try {
            Set-Content -LiteralPath (Join-Path $repo 'app.py') -Value 'print(1)'
            $files = @(@{ Path = 'app.py'; OldPath = $null })
            @(Add-NormaFileContent $files $repo 'disk').Count | Should -Be 1
        } finally {
            Remove-Item -LiteralPath $repo -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
