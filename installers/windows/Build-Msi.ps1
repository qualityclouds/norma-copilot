<#
.SYNOPSIS
Builds the MSI of the managed install of Norma for GitHub Copilot with WiX 5.0.2.
.PARAMETER Version
Three-part product version. Default: the version of plugin.json.
.PARAMETER OutFile
The MSI to write.
.PARAMETER PolicyFile
The generated policy hook file for Windows. Default: built here with installers/policy/build-policy-file.sh (needs bash and jq).
.PARAMETER PublisherCertificate
A .cer file. With it the MSI also installs the certificate in the TrustedPublisher store (the variant for AllSigned machines).
.NOTES
Dependency review (norma-harness dependency-review) of WiX Toolset 5.0.2, dotnet tool "wix" and its extensions:
publisher WiX Toolset Team (.NET Foundation, wixtoolset.org, source github.com/wixtoolset/wix), licence MS-RL, the
tool runs on the build machine only and never reaches the installed machine; version pinned to 5.0.2 here and in CI.
#>
[CmdletBinding()]
param(
    [string]$Version,
    [Parameter(Mandatory = $true)][string]$OutFile,
    [string]$PolicyFile,
    [string]$PublisherCertificate
)

$ErrorActionPreference = 'Stop'
$WixVersion = '5.0.2'
$Here = $PSScriptRoot
$Root = (Resolve-Path (Join-Path $Here '..\..')).Path

function Get-RuntimeFileList {
    $scripts = @(& git -C $Root ls-files scripts)
    if ($LASTEXITCODE -ne 0) { throw 'git ls-files failed' }
    return @($scripts + @('config/norma.json', 'plugin.json', 'LICENSE') | Sort-Object { $_ } -CaseSensitive)
}

function ConvertTo-XmlText {
    param([string]$Text)
    return [System.Security.SecurityElement]::Escape($Text)
}

function New-DirectoryXml {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'A helper of the build script: it only builds text.')]
    param([string[]]$Files)
    $folders = @($Files | ForEach-Object { Split-Path -Path $_ -Parent } | Where-Object { $_ } | Sort-Object -Unique)
    $lines = @()
    foreach ($folder in $folders) {
        $parent = Split-Path -Path $folder -Parent
        $parentId = if ($parent) { 'd_' + ($parent -replace '[\\/]', '_') } else { 'INSTALLFOLDER' }
        $id = 'd_' + ($folder -replace '[\\/]', '_')
        $lines += ('    <DirectoryRef Id="{0}"><Directory Id="{1}" Name="{2}" /></DirectoryRef>' -f $parentId, $id, (Split-Path -Path $folder -Leaf))
    }
    return $lines
}

function New-RuntimeFragment {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'A helper of the build script: it only builds text.')]
    param([string[]]$Files)
    $components = @()
    $index = 0
    foreach ($file in $Files) {
        $index++
        $folder = Split-Path -Path ($file -replace '/', '\') -Parent
        $dir = if ($folder) { 'd_' + ($folder -replace '[\\/]', '_') } else { 'INSTALLFOLDER' }
        $source = ConvertTo-XmlText (Join-Path $Root ($file -replace '/', '\'))
        $components += ('      <Component Id="rf{0:D3}" Directory="{1}"><File Id="rff{0:D3}" Source="{2}" KeyPath="yes" /></Component>' -f $index, $dir, $source)
    }
    $head = '<Wix xmlns="http://wixtoolset.org/schemas/v4/wxs">', '  <Fragment>'
    $middle = New-DirectoryXml $Files
    $tail = '  </Fragment>', '  <Fragment>', '    <ComponentGroup Id="RuntimeFiles">'
    $end = '    </ComponentGroup>', '  </Fragment>', '</Wix>'
    return (@($head + $middle + $tail + $components + $end) -join "`r`n")
}

function New-PolicyFile {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'A helper of the build script: it writes the file the build needs.')]
    param([string]$Target)
    & bash (Join-Path $Root 'installers/policy/build-policy-file.sh') windows $Target
    if ($LASTEXITCODE -ne 0) { throw 'build-policy-file.sh failed' }
}

function Assert-WixVersion {
    $found = (& wix --version) -replace '\+.*$', ''
    if ($found -ne $WixVersion) { throw "WiX $WixVersion is required, found $found" }
}

if (-not $Version) { $Version = (Get-Content -LiteralPath (Join-Path $Root 'plugin.json') -Raw | ConvertFrom-Json).version }
Assert-WixVersion
$work = Join-Path ([System.IO.Path]::GetTempPath()) ('norma-msi-' + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($work)
try {
    if (-not $PolicyFile) { $PolicyFile = Join-Path $work 'norma.json'; New-PolicyFile $PolicyFile }
    $fragment = Join-Path $work 'RuntimeFiles.wxs'
    [System.IO.File]::WriteAllText($fragment, (New-RuntimeFragment (Get-RuntimeFileList)), (New-Object System.Text.UTF8Encoding($false)))
    $arguments = @('build', (Join-Path $Here 'Package.wxs'), $fragment, '-arch', 'x64', '-d', "Version=$Version", '-d', "PolicyFile=$PolicyFile", '-o', $OutFile)
    if ($PublisherCertificate) {
        & wix extension add -g "WixToolset.Iis.wixext/$WixVersion"
        $arguments += @('-ext', 'WixToolset.Iis.wixext', '-d', "PublisherCertificate=$PublisherCertificate")
    }
    & wix @arguments
    if ($LASTEXITCODE -ne 0) { throw "wix build failed with exit code $LASTEXITCODE" }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
