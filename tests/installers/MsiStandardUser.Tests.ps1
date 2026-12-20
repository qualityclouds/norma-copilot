# A standard local user against the folders of the MSI (QSA-2927, approved gap 2). The user makes folders before the install
# and tries to change the locked ones after it: the writes must fail. It creates a local account and writes C:\ProgramData,
# so it needs an administrator: tag RequiresAdmin. The CI runner is one.
BeforeDiscovery {
    $script:HasWix = [bool](Get-Command wix -ErrorAction SilentlyContinue)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'helpers\Msi.ps1')
    . (Join-Path $PSScriptRoot 'helpers\Installed.ps1')
    $script:Work = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-msi-user-' + [guid]::NewGuid().ToString('N'))
    [void][System.IO.Directory]::CreateDirectory($Work)
    if (Test-WixAvailable) { $script:Msi = New-NormaMsi }

    function Clear-NormaMachineState {
        Remove-Item -LiteralPath 'C:\ProgramData\Norma', 'C:\ProgramData\GitHub' -Recurse -Force -ErrorAction SilentlyContinue
    }
}

AfterAll {
    Clear-NormaMachineState
    Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue
    if ($script:Msi) { Remove-Item -LiteralPath (Split-Path $script:Msi -Parent) -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'a standard local user and the folders of the MSI' -Tag 'RequiresAdmin' -Skip:(-not $script:HasWix) {
    BeforeAll { $script:User = Initialize-StandardTestUser }
    AfterAll { Clear-StandardTestUser $User }
    BeforeEach { Clear-NormaMachineState }
    AfterEach { Clear-NormaMachineState }

    It 'cannot rename policy.d or add scripts\lib\zz.ps1 after the install over a folder that it could write' {
        foreach ($folder in @('C:\ProgramData\Norma', 'C:\ProgramData\GitHub\Copilot')) {
            [void][System.IO.Directory]::CreateDirectory($folder)
            & icacls.exe $folder /grant '*S-1-5-32-545:(OI)(CI)F' | Out-Null
        }
        Install-NormaMsi $Msi (Join-Path $Work 'i.log') | Should -Be 0
        $result = Invoke-AsStandardUser $User @'
param([string]$Out)
$result = [ordered]@{}
try { Rename-Item -LiteralPath 'C:\ProgramData\GitHub\Copilot\policy.d' -NewName 'policy.x' -ErrorAction Stop; $result.rename = 'allowed' } catch { $result.rename = 'denied' }
try { Set-Content -LiteralPath 'C:\ProgramData\Norma\copilot\scripts\lib\zz.ps1' -Value 'x' -ErrorAction Stop; $result.add = 'allowed' } catch { $result.add = 'denied' }
$result | ConvertTo-Json | Set-Content -LiteralPath $Out
'@
        $result.rename | Should -Be 'denied'
        $result.add | Should -Be 'denied'
        Test-Path -LiteralPath 'C:\ProgramData\GitHub\Copilot\policy.d\norma.json' | Should -BeTrue
        Test-Path -LiteralPath 'C:\ProgramData\Norma\copilot\scripts\lib\zz.ps1' | Should -BeFalse
    }

    It 'makes the install fail when the user made C:\ProgramData\GitHub\Copilot itself' {
        $result = Invoke-AsStandardUser $User @'
param([string]$Out)
$result = [ordered]@{}
try { [void][System.IO.Directory]::CreateDirectory('C:\ProgramData\GitHub\Copilot'); $result.create = 'allowed' } catch { $result.create = 'denied' }
$result | ConvertTo-Json | Set-Content -LiteralPath $Out
'@
        $result.create | Should -Be 'allowed'
        Install-NormaMsi $Msi (Join-Path $Work 'o.log') | Should -Not -Be 0
        Test-Path -LiteralPath 'C:\ProgramData\GitHub\Copilot\policy.d\norma.json' | Should -BeFalse
    }
}
