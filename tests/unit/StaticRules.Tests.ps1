# Static rules of the scripts: no way around the execution policy, no host output, only git as external command.
BeforeAll {
    $script:Scripts = @(Get-ChildItem -Path (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path 'scripts') -Recurse -Filter '*.ps1')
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

    It 'starts no external program but git and the browser' {
        foreach ($script in $Scripts) {
            $text = Get-Content -Raw -LiteralPath $script.FullName
            $text | Should -Not -Match 'Start-Process\s+-FilePath\s+(?!\$Url)|cmd\.exe|curl\.exe'
        }
    }
}
