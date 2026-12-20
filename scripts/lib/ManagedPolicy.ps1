# The managed install (MSI): a policy hook file that only an administrator can write. When it is trusted, the plugin
# copy of the hooks stands down, so each event gives one check (rule 37a). The copy mode is a parameter of the entry
# script: 'policy' for the commands of the policy file, empty for the plugin. No environment variable changes it.

$script:NormaTrustedOwnerSids = @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
$script:NormaWriteRights = [System.Security.AccessControl.FileSystemRights]'WriteData, AppendData, Delete, DeleteSubdirectoriesAndFiles, ChangePermissions, TakeOwnership'

# The path that the Copilot runtime reads. It is a literal on purpose: no environment variable may move it.
function Get-NormaPolicyFilePath {
    return 'C:\ProgramData\GitHub\Copilot\policy.d\norma.json'
}

function Get-NormaManagedInstallFolder {
    return 'C:\ProgramData\Norma\copilot'
}

function Get-NormaSecurity {
    param([string]$Path)
    if ([System.IO.Directory]::Exists($Path)) { return [System.IO.Directory]::GetAccessControl($Path) }
    return [System.IO.File]::GetAccessControl($Path)
}

function Get-NormaFileOwnerSid {
    param([string]$Path)
    $security = Get-NormaSecurity $Path
    return $security.GetOwner([System.Security.Principal.SecurityIdentifier]).Value
}

function Test-NormaAdminOwner {
    param([string]$Sid)
    return ($script:NormaTrustedOwnerSids -contains $Sid)
}

function Test-NormaReparsePoint {
    param([string]$Path)
    return (([System.IO.File]::GetAttributes($Path) -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
}

# The SIDs that are not administrators and hold an allow rule that changes the item (write, delete, owner, permissions).
function Get-NormaUntrustedWriterSid {
    param([string]$Path)
    $security = Get-NormaSecurity $Path
    $rules = $security.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier])
    $writers = @($rules | Where-Object { $_.AccessControlType -eq 'Allow' -and ($_.FileSystemRights -band $script:NormaWriteRights) -ne 0 })
    return @($writers | ForEach-Object { $_.IdentityReference.Value } | Where-Object { -not (Test-NormaAdminOwner $_) })
}

# One item (a file or a folder of the chain) is trusted when it is no link, an administrator owns it and no one else may change it.
function Test-NormaTrustedItem {
    param([string]$Path)
    if (Test-NormaReparsePoint $Path) { return $false }
    if (-not (Test-NormaAdminOwner (Get-NormaFileOwnerSid $Path))) { return $false }
    return (@(Get-NormaUntrustedWriterSid $Path).Count -eq 0)
}

# Everything that a user could replace to change what the policy hooks run: the policy file and the three folders above
# it (policy.d, Copilot, GitHub), and the runtime folder that the policy commands start, with its scripts folder.
function Get-NormaPolicyTrustChain {
    param([string]$PolicyFile)
    $chain = @($PolicyFile)
    $folder = [System.IO.Path]::GetDirectoryName($PolicyFile)
    foreach ($level in 1..3) {
        $chain += $folder
        $folder = [System.IO.Path]::GetDirectoryName($folder)
    }
    $runtime = Get-NormaManagedInstallFolder
    return @($chain + $runtime + (Join-Path $runtime 'scripts'))
}

function Test-NormaTrustedPolicyFile {
    param([string]$PolicyFile)
    try {
        if (-not [System.IO.File]::Exists($PolicyFile)) { return $false }
        foreach ($item in (Get-NormaPolicyTrustChain $PolicyFile)) {
            if (-not [System.IO.Directory]::Exists($item) -and -not [System.IO.File]::Exists($item)) { return $false }
            if (-not (Test-NormaTrustedItem $item)) { return $false }
        }
        return $true
    } catch {
        return $false
    }
}

# True when this call is the plugin copy, the event is not status and a trusted policy file runs the hooks instead.
function Test-NormaPluginStandsDown {
    param([string]$Copy, [string]$HookEvent, [string]$PolicyFile)
    if ($Copy -eq 'policy' -or $HookEvent -eq 'status') { return $false }
    return (Test-NormaTrustedPolicyFile $PolicyFile)
}

# Copilot may still write the hook input when the hook has already decided: read it to the end and drop it.
function Clear-NormaHookInput {
    try { [Console]::OpenStandardInput().CopyTo([System.IO.Stream]::Null) } catch { Write-Verbose 'no input to drop' }
}

# The settings of the managed install, from its own folder. The environment never changes them.
function Get-NormaManagedConfig {
    return (Read-NormaConfig (Get-NormaManagedInstallFolder) $false)
}

# For status: the configuration that the checks use. It is the managed one when the trusted policy file runs the hooks.
function Resolve-NormaStatusConfig {
    param($PluginConfig)
    if (-not (Test-NormaTrustedPolicyFile (Get-NormaPolicyFilePath))) { return @{ Config = $PluginConfig; Managed = $false } }
    try { return @{ Config = (Get-NormaManagedConfig); Managed = $true } } catch { return @{ Config = $PluginConfig; Managed = $false } }
}

function Get-NormaManagedStatusLine {
    param($Resolved)
    if (-not $Resolved.Managed) { return @() }
    return @('Managed policy hooks: active (version ' + $Resolved.Config.Version + ' from ' + (Get-NormaManagedInstallFolder) + '); plugin hooks stand down')
}
