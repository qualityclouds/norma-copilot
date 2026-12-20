# Helpers of the MSI tests: build the package, read its tables, and install it as SYSTEM, like Intune does.
# Dot-source this file from a BeforeAll block.

$script:InstallersRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path

function Test-WixAvailable {
    return [bool](Get-Command wix -ErrorAction SilentlyContinue)
}

# Builds the MSI of the working tree into a new temporary folder and returns the file path.
function New-NormaMsi {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'A test helper: it builds a throwaway MSI.')]
    param([string]$PublisherCertificate = '')
    $folder = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-msi-test-' + [guid]::NewGuid().ToString('N'))
    [void][System.IO.Directory]::CreateDirectory($folder)
    $msi = Join-Path $folder 'norma.msi'
    $arguments = @{ OutFile = $msi }
    if ($PublisherCertificate) { $arguments.PublisherCertificate = $PublisherCertificate }
    & (Join-Path $script:InstallersRoot 'installers\windows\Build-Msi.ps1') @arguments | Out-Null
    return $msi
}

# The rows of one query on the MSI database, each row as an array of strings.
function Get-MsiRow {
    param([string]$Path, [string]$Query)
    $installer = New-Object -ComObject WindowsInstaller.Installer
    $database = $installer.OpenDatabase($Path, 0)
    $view = $database.OpenView($Query)
    [void]$view.Execute()
    $rows = @()
    while ($null -ne ($record = $view.Fetch())) {
        $rows += , @(1..[System.__ComObject].InvokeMember('FieldCount', [Reflection.BindingFlags]::GetProperty, $null, $record, $null) | ForEach-Object { [string]$record.StringData($_) })
    }
    [void]$view.Close()
    return $rows
}
function Test-MsiTableExists {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'The tables of an MSI: the name says what it asks.')]
    param([string]$Path, [string]$Table)
    $rows = @(Get-MsiRow $Path "SELECT Name FROM _Tables WHERE Name = '$Table'")
    return ($rows.Count -gt 0)
}

# Runs a command line as the account SYSTEM through a one-time scheduled task and returns its exit code.
# The output goes to a log file that this function prints. It needs an administrator.
function Invoke-AsSystem {
    param([string]$Command, [int]$TimeoutSeconds = 300)
    $work = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-system-' + [guid]::NewGuid().ToString('N'))
    [void][System.IO.Directory]::CreateDirectory($work)
    $script = Join-Path $work 'run.cmd'
    $exitFile = Join-Path $work 'exit.txt'
    Set-Content -LiteralPath $script -Encoding ASCII -Value @('@echo off', "$Command > `"$work\out.txt`" 2>&1", "echo %ERRORLEVEL% > `"$exitFile`"")
    $name = 'norma-test-' + [guid]::NewGuid().ToString('N')
    & schtasks.exe /Create /TN $name /TR "`"$script`"" /SC ONCE /ST 00:00 /RU SYSTEM /RL HIGHEST /F | Out-Null
    try {
        & schtasks.exe /Run /TN $name | Out-Null
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        while (-not (Test-Path -LiteralPath $exitFile) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 500 }
        if (-not (Test-Path -LiteralPath $exitFile)) { throw "the SYSTEM task did not end in $TimeoutSeconds s: $Command" }
        $output = if (Test-Path -LiteralPath "$work\out.txt") { Get-Content -LiteralPath "$work\out.txt" -Raw } else { '' }
        Write-Information -MessageData $output -InformationAction Continue
        return [int](Get-Content -LiteralPath $exitFile -Raw).Trim()
    } finally {
        & schtasks.exe /Delete /TN $name /F | Out-Null
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Install-NormaMsi {
    param([string]$Msi, [string]$Log, [string]$Properties = '')
    return (Invoke-AsSystem "msiexec.exe /i `"$Msi`" /qn /l*v `"$Log`" $Properties")
}

function Uninstall-NormaMsi {
    param([string]$Msi, [string]$Log)
    return (Invoke-AsSystem "msiexec.exe /x `"$Msi`" /qn /l*v `"$Log`"")
}
