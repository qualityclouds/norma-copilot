# Unit tests of Invoke-NormaStatus (HookCheck.ps1) with the credential, the repository and the server answer replaced.
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    . (Join-Path $Root 'scripts\lib\HookCheck.ps1')
    . (Join-Path $Root 'scripts\lib\StatusView.ps1')
    $script:NormaNoRemoteText = 'Norma checks only git repositories with a remote. Files are not checked.'
    function Get-NormaStatusAnswer { param($Config, $RemoteUrl) $script:ServerRemote = $RemoteUrl; return @{ State = 'unavailable'; Body = ''; Retry = '' } }
    function Get-NormaLastCheckLine { param($ApiBase, $Remote) return 'Last live check on this machine: LAST-LINE' }
    function Get-NormaRepository { param($Cwd) return $script:FakeRemote }
    function Read-NormaCredential { param($Issuer) return $script:FakeCredential }
    function Read-NormaWhenUnchecked { return 'allow' }
    $script:Context = @{ Cwd = 'C:\work\demo'; Config = [pscustomobject]@{ Version = '1.2.3'; Issuer = 'https://id.example.test/realms/t' } }
}

Describe 'Invoke-NormaStatus' {
    It 'says not logged in without a credential and prints the local data' {
        $script:FakeCredential = $null
        $script:FakeRemote = [pscustomobject]@{ RemoteUrl = 'https://github.com/acme/demo.git' }
        $text = (Invoke-NormaStatus $Context) -join "`n"
        $text | Should -BeLike '*Norma plugin version: 1.2.3*'
        $text | Should -BeLike '*Norma login: not logged in (https://id.example.test/realms/t)*'
        $text | Should -BeLike '*Repository of this folder: https://github.com/acme/demo.git*'
        $text | Should -BeLike '*When Norma cannot check: allow*'
        $text | Should -BeLike '*Norma server: not available*'
    }

    It 'says logged in with a credential and never prints it' {
        $script:FakeCredential = [pscustomobject]@{ access_token = 'SECRET-ACCESS'; refresh_token = 'SECRET-REFRESH' }
        $script:FakeRemote = $null
        $text = (Invoke-NormaStatus $Context) -join "`n"
        $text | Should -BeLike '*Norma login: logged in*'
        $text | Should -BeLike '*Repository of this folder: none. Norma checks only git repositories with a remote. Files are not checked.*'
        $text | Should -Not -BeLike '*SECRET*'
    }

    It 'gives the remote to the server line, and an empty one when there is no remote' {
        $script:FakeCredential = $null
        $script:FakeRemote = [pscustomobject]@{ RemoteUrl = 'https://github.com/acme/demo.git' }
        [void](Invoke-NormaStatus $Context)
        $script:ServerRemote | Should -BeExactly 'https://github.com/acme/demo.git'
        $script:FakeRemote = $null
        [void](Invoke-NormaStatus $Context)
        $script:ServerRemote | Should -BeExactly ''
    }
}
