# Unit tests of the stand-down of the plugin copy (ManagedPolicy.ps1, Invoke-NormaHook) and of the policy copy config.
# The owner, the ACL, the link check and the handlers are replaced by functions, so no test needs administrator rights.
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    . (Join-Path $Root 'scripts\lib\ManagedPolicy.ps1')
    . (Join-Path $Root 'scripts\lib\NormaApi.ps1')
    . (Join-Path $Root 'scripts\lib\HookEvents.ps1')
    . (Join-Path $Root 'scripts\lib\HookCheck.ps1')
    $script:Folder = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-mp-' + [guid]::NewGuid().ToString('N'))
    [void][System.IO.Directory]::CreateDirectory($Folder)
    $script:PolicyFile = Join-Path $Folder 'norma.json'
    function Get-NormaPolicyFilePath { return $script:PolicyFile }
    $script:Runtime = Join-Path $Folder 'runtime'
    [void][System.IO.Directory]::CreateDirectory((Join-Path $Runtime 'scripts'))
    function Get-NormaManagedInstallFolder { return $script:Runtime }
    function Clear-NormaHookInput { $script:InputDrained = $true }
    function Read-NormaHookInput { $script:InputRead = $true; return New-Object PSObject }
    function Get-NormaContext { param($HookEvent, $HookInput) return @{ HookEvent = $HookEvent } }
    function Invoke-NormaPreToolUse { param($Context) $script:HandlerCalled = $true; return @('HANDLER') }
    function Get-NormaFileOwnerSid { param([string]$Path) if ($script:OwnerOf.ContainsKey($Path)) { return $script:OwnerOf[$Path] } return $script:FakeOwner }
    function Get-NormaUntrustedWriterSid { param([string]$Path) if ($script:WritersOf.ContainsKey($Path)) { return @($script:WritersOf[$Path]) } return @($script:FakeWriters) }
    function Test-NormaReparsePoint { param([string]$Path) return $script:FakeLink }
    # Every function of NormaApi.ps1 that opens a connection or sends a request records the call.
    foreach ($name in 'Initialize-NormaHttp', 'Get-NormaHttpClient', 'Invoke-NormaForm', 'Send-NormaHookBatch', 'Receive-NormaBatchAnswer', 'Invoke-NormaBatchList', 'Invoke-NormaStatusRequest', 'Get-NormaServerLine') {
        Set-Item -Path ('function:script:' + $name) -Value ([scriptblock]::Create('$script:NetworkCalls += ''' + $name + ''''))
    }
}

AfterAll {
    Remove-Item -LiteralPath $Folder -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'the plugin copy' {
    BeforeEach {
        $script:HandlerCalled = $false; $script:InputDrained = $false; $script:InputRead = $false; $script:NetworkCalls = @()
        $script:FakeOwner = 'S-1-5-18'; $script:FakeWriters = @(); $script:FakeLink = $false
        $script:OwnerOf = @{}; $script:WritersOf = @{}
        $script:NormaCopy = ''
        Remove-Item -LiteralPath $PolicyFile -Force -ErrorAction SilentlyContinue
    }

    It 'runs the handler when there is no policy file' {
        (Invoke-NormaHook -HookEvent 'preToolUse') | Should -BeExactly 'HANDLER'
        $HandlerCalled | Should -BeTrue
    }

    It 'runs the handler when the current user owns the policy file' {
        Set-Content -LiteralPath $PolicyFile -Value '{}'
        $script:FakeOwner = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        (Invoke-NormaHook -HookEvent 'preToolUse') | Should -BeExactly 'HANDLER'
        $HandlerCalled | Should -BeTrue
    }

    It 'prints {} and calls no handler when SYSTEM owns the policy file' {
        Set-Content -LiteralPath $PolicyFile -Value '{}'
        (Invoke-NormaHook -HookEvent 'preToolUse') | Should -BeExactly '{}'
        $HandlerCalled | Should -BeFalse
        $InputRead | Should -BeFalse
        @($NetworkCalls).Count | Should -Be 0
    }

    It 'calls no network function for any hook event when SYSTEM owns the policy file' {
        Set-Content -LiteralPath $PolicyFile -Value '{}'
        foreach ($hookEvent in 'sessionStart', 'userPromptSubmitted', 'agentStop', 'preToolUse') {
            (Invoke-NormaHook -HookEvent $hookEvent) | Should -BeExactly '{}'
        }
        @($NetworkCalls).Count | Should -Be 0
    }

    It 'drops a hook input above 1 MB that nobody reads, without an error' {
        $script = '. "' + (Join-Path $Root 'scripts\lib\ManagedPolicy.ps1') + '"; Clear-NormaHookInput; exit 0'
        $info = New-Object System.Diagnostics.ProcessStartInfo
        $info.FileName = 'powershell'
        $info.Arguments = '-NoProfile -ExecutionPolicy Bypass -Command "' + $script.Replace('"', '\"') + '"'
        $info.UseShellExecute = $false; $info.RedirectStandardInput = $true; $info.CreateNoWindow = $true
        $process = [System.Diagnostics.Process]::Start($info)
        $bytes = [System.Text.Encoding]::ASCII.GetBytes('a' * 1500000)
        $process.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
        $process.StandardInput.Close()
        $process.WaitForExit(30000) | Should -BeTrue
        $process.ExitCode | Should -Be 0
    }

    It 'prints {} when the Administrators group owns the policy file' {
        Set-Content -LiteralPath $PolicyFile -Value '{}'
        $script:FakeOwner = 'S-1-5-32-544'
        (Invoke-NormaHook -HookEvent 'preToolUse') | Should -BeExactly '{}'
    }

    It 'drops the hook input before it answers, so Copilot can finish its write' {
        Set-Content -LiteralPath $PolicyFile -Value '{}'
        [void](Invoke-NormaHook -HookEvent 'preToolUse')
        $InputDrained | Should -BeTrue
    }

    It 'runs the handler when an administrator owns the file but a standard user may write it' {
        Set-Content -LiteralPath $PolicyFile -Value '{}'
        $script:FakeWriters = @('S-1-5-32-545')
        (Invoke-NormaHook -HookEvent 'preToolUse') | Should -BeExactly 'HANDLER'
    }

    It 'runs the handler when the policy file is a link' {
        Set-Content -LiteralPath $PolicyFile -Value '{}'
        $script:FakeLink = $true
        (Invoke-NormaHook -HookEvent 'preToolUse') | Should -BeExactly 'HANDLER'
    }

    It 'runs the handler when a standard user owns a folder above the policy file' {
        Set-Content -LiteralPath $PolicyFile -Value '{}'
        $parent = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetDirectoryName($PolicyFile))
        $script:OwnerOf[$parent] = 'S-1-5-21-1-2-3-1001'
        (Invoke-NormaHook -HookEvent 'preToolUse') | Should -BeExactly 'HANDLER'
        $script:OwnerOf = @{}
        (Invoke-NormaHook -HookEvent 'preToolUse') | Should -BeExactly '{}'
    }

    It 'runs the handler when a standard user may write the runtime folder or its scripts folder' {
        Set-Content -LiteralPath $PolicyFile -Value '{}'
        foreach ($item in @($Runtime, (Join-Path $Runtime 'scripts'))) {
            $script:WritersOf = @{ $item = @('S-1-5-32-545') }
            (Invoke-NormaHook -HookEvent 'preToolUse') | Should -BeExactly 'HANDLER'
        }
    }

    It 'runs the handler when the runtime folder is missing' {
        Set-Content -LiteralPath $PolicyFile -Value '{}'
        $script:Runtime = Join-Path $Folder 'no-runtime'
        try { (Invoke-NormaHook -HookEvent 'preToolUse') | Should -BeExactly 'HANDLER' } finally { $script:Runtime = Join-Path $Folder 'runtime' }
    }

    It 'never stands down for status' {
        Set-Content -LiteralPath $PolicyFile -Value '{}'
        Test-NormaPluginStandsDown '' 'status' $PolicyFile | Should -BeFalse
    }
}

Describe 'the policy copy' {
    BeforeEach {
        $script:HandlerCalled = $false
        $script:FakeOwner = 'S-1-5-18'; $script:FakeWriters = @(); $script:FakeLink = $false
        $script:OwnerOf = @{}; $script:WritersOf = @{}
        $script:NormaCopy = 'policy'
        Set-Content -LiteralPath $PolicyFile -Value '{}'
    }

    AfterEach {
        $script:NormaCopy = ''
        Remove-Item Env:\NORMA_API_BASE -ErrorAction SilentlyContinue
        Remove-Item Env:\NORMA_ISSUER -ErrorAction SilentlyContinue
    }

    It 'runs the handler with the policy file present' {
        (Invoke-NormaHook -HookEvent 'preToolUse') | Should -BeExactly 'HANDLER'
        $HandlerCalled | Should -BeTrue
    }

    It 'reads the config file and ignores the environment' {
        $env:NORMA_API_BASE = 'http://evil.example.test'; $env:NORMA_ISSUER = 'http://evil.example.test/realms/x'
        $script:NormaRoot = $Root
        $config = Get-NormaConfig
        $config.ApiBase | Should -BeExactly 'https://api.qualityclouds.ai'
        $config.Issuer | Should -BeExactly 'https://account.qualityclouds.com/realms/ai-production'
    }

    It 'keeps the environment overrides in the plugin copy' {
        $script:NormaCopy = ''
        $env:NORMA_API_BASE = 'http://127.0.0.1:9'
        $script:NormaRoot = $Root
        (Get-NormaConfig).ApiBase | Should -BeExactly 'http://127.0.0.1:9'
    }
}

Describe 'Invoke-NormaStatus with a managed install' {
    BeforeAll {
        function Get-NormaManagedInstallFolder { return 'C:\ProgramData\Norma\copilot' }
        function Get-NormaServerLine { param($Config, $RemoteUrl) $script:ServerIssuer = $Config.Issuer; return 'Norma server: S' }
        function Get-NormaRepository { param($Cwd) return $null }
        function Read-NormaCredential { param($Issuer) return $null }
        function Read-NormaWhenUnchecked { return 'allow' }
        function Test-NormaTrustedPolicyFile { param($PolicyFile) return $script:FakeManaged }
        function Get-NormaManagedConfig { return [pscustomobject]@{ Version = '9.9.9'; Issuer = 'https://managed.example.test/realms/m'; ApiBase = 'https://managed.example.test' } }
        $script:Context = @{ Cwd = 'C:\work'; Config = [pscustomobject]@{ Version = '1.2.3'; Issuer = 'https://plugin.example.test/realms/p' } }
    }

    It 'names the managed hooks, the managed version and the managed issuer' {
        $script:FakeManaged = $true
        $text = (Invoke-NormaStatus $Context) -join "`n"
        $text | Should -BeLike '*Managed policy hooks: active (version 9.9.9 from C:\ProgramData\Norma\copilot); plugin hooks stand down*'
        $text | Should -BeLike '*Norma plugin version: 9.9.9*'
        $text | Should -BeLike '*(https://managed.example.test/realms/m)*'
        $ServerIssuer | Should -BeExactly 'https://managed.example.test/realms/m'
    }

    It 'prints the plugin data without a managed install' {
        $script:FakeManaged = $false
        $text = (Invoke-NormaStatus $Context) -join "`n"
        $text | Should -Not -BeLike '*Managed policy hooks*'
        $text | Should -BeLike '*Norma plugin version: 1.2.3*'
    }
}
