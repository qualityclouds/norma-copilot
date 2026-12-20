# Unit tests of answers and inputs of the old or odd shape (the same cases as server_shapes.bats): a device answer with
# interval null, a token answer with no refresh_token, a hook input with transcriptPath null and toolArgs as a JSON string.
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:NormaRoot = $Root
    . (Join-Path $Root 'scripts\lib\Git.ps1')
    . (Join-Path $Root 'scripts\lib\TurnState.ps1')
    . (Join-Path $Root 'scripts\lib\CredentialStore.ps1')
    . (Join-Path $Root 'scripts\lib\NormaApi.ps1')
    . (Join-Path $Root 'scripts\lib\DeviceFlow.ps1')
    . (Join-Path $Root 'scripts\lib\HookInput.ps1')
    . (Join-Path $Root 'scripts\lib\SessionLog.ps1')
    . (Join-Path $Root 'scripts\lib\StatusView.ps1')
    $script:Folder = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-shapes-' + [guid]::NewGuid().ToString('N'))
    $script:OldLocalAppData = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $Folder
    $script:Config = @{ Issuer = 'https://account.example.com/realms/test'; ClientId = 'plugin' }
    $env:NORMA_BROWSER_LOG = Join-Path $Folder 'browser.log'
    [void][System.IO.Directory]::CreateDirectory($Folder)
}

AfterAll {
    $env:LOCALAPPDATA = $OldLocalAppData
    $env:NORMA_BROWSER_LOG = $null
    Remove-Item -LiteralPath $Folder -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'answers and inputs of the old or odd shape' {
    It 'shows the none and not known lines for a status body with last_live_check null and not_in_norma' {
        $body = '{"account":{"user_id":"u-9","username":null},"organisation":null,"repository":{"status":"not_in_norma","id":null,"name":null,"url":null,"message":null},"last_live_check":null}'
        $text = (Get-NormaServerStatusLine 'ok' $body '') -join "`n"
        $text | Should -BeLike '*Norma account: u-9*Organization: not known*Norma knows this repository: no.*Last live check that Norma recorded: none*'
    }

    It 'gives the default interval and the plain URI for a device answer with interval null and no verification_uri_complete' {
        Remove-Item -LiteralPath $env:NORMA_BROWSER_LOG -ErrorAction SilentlyContinue
        Mock Invoke-NormaForm { @{ Status = 200; Body = '{"device_code":"d1","user_code":"AB-CD","verification_uri":"https://account.example.com/realms/test/device","expires_in":600,"interval":null}' } }
        $state = Request-NormaDeviceCode $Config
        $state.interval | Should -Be 5
        (Get-Content -LiteralPath $env:NORMA_BROWSER_LOG) | Should -BeExactly 'https://account.example.com/realms/test/device'
    }

    It 'saves the access token and keeps the old refresh token for a token answer without refresh_token' {
        $body = ConvertFrom-Json '{"access_token":"new-access","expires_in":300}'
        Save-NormaTokenBody -Config $Config -Body $body -Old ([pscustomobject]@{ refresh_token = 'old-refresh' })
        $stored = Read-NormaCredential $Config.Issuer
        $stored.access_token | Should -BeExactly 'new-access'
        $stored.refresh_token | Should -BeExactly 'old-refresh'
    }

    It 'reads a hook input with transcriptPath null and toolArgs as a JSON string' {
        $hookInput = ConvertFrom-Json '{"sessionId":"s1","cwd":"C:\\w","toolName":"powershell","toolArgs":"{\"command\":\"git commit -m x\"}","transcriptPath":null}'
        [string](Get-NormaField $hookInput @('transcriptPath', 'transcript_path')) | Should -BeExactly ''
        Get-NormaToolCommand $hookInput | Should -BeExactly 'git commit -m x'
        Get-NormaModel ([string](Get-NormaField $hookInput @('transcriptPath', 'transcript_path'))) 'call-1' | Should -BeExactly 'unknown'
    }
}
