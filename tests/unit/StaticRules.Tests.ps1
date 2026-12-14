# Static rules of the scripts and tests: no way around the execution policy, no host output, only git as external command.
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:Scripts = @(Get-ChildItem -Path (Join-Path $Root 'scripts') -Recurse -Filter '*.ps1')
    $script:Tests = @(Get-ChildItem -Path (Join-Path $Root 'tests') -Recurse -Filter '*.ps1')
}

Describe 'scripts' {
    It 'has no Invoke-Expression, EncodedCommand, Set-ExecutionPolicy, Write-Host or -AsHashtable' {
        foreach ($script in $Scripts) {
            $text = Get-Content -Raw -LiteralPath $script.FullName
            $text | Should -Not -Match 'Invoke-Expression|\biex\b|EncodedCommand|Set-ExecutionPolicy|Write-Host|AsHashtable'
        }
    }

    It 'is ASCII only, so that Windows PowerShell 5.1 reads it the same without a BOM' {
        foreach ($script in $Scripts) {
            $bytes = [System.IO.File]::ReadAllBytes($script.FullName)
            @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0
        }
    }

    It 'is ASCII only in every .ps1 file of scripts and tests, unless the file has a BOM' {
        foreach ($file in @($Scripts) + @($Tests)) {
            $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
            $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
            if ($hasBom) { continue }
            $bad = @($bytes | Where-Object { $_ -gt 127 }).Count
            $bad | Should -Be 0 -Because ($file.FullName + ' has a non-ASCII byte and no BOM')
        }
    }

    It 'finds the .ps1 files of tests' {
        $Tests.Count | Should -BeGreaterThan 5
    }

    It 'starts no external program but git and the browser' {
        foreach ($script in $Scripts) {
            $text = Get-Content -Raw -LiteralPath $script.FullName
            $text | Should -Not -Match 'Start-Process\s+-FilePath\s+(?!\$Url)|cmd\.exe|curl\.exe'
        }
    }
}
