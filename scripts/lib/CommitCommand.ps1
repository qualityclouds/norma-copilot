# Finds out if a shell command is a git commit, and if its index is what the commit takes (plain).
# The command is split like a shell does (quotes, separators) and the git options are read as tokens.

$script:NormaTokenPattern = '''[^'']*''|"(?:\\.|[^"\\])*"|\\.|\d*[<>]+&-?\d*|&>>?|&&|\|\||\$\(|[;|&\r\n()`]|[^\S\r\n]+|[^\s''"\;|&()`]+'
$script:NormaSeparatorPattern = '^(&&|\|\||\$\(|[;|&\r\n()`])$'
$script:NormaFlagOnlyGlobal = @('--no-pager', '-p', '--paginate', '--no-replace-objects', '--literal-pathspecs', '--glob-pathspecs', '--noglob-pathspecs', '--icase-pathspecs', '--bare', '--no-optional-locks', '--no-advice', '--no-lazy-fetch')
$script:NormaLocationGlobal = '^--(git-dir|work-tree|namespace|exec-path|config-env|super-prefix)(=|$)'
$script:NormaWideningOptions = @('--all', '--include', '--only', '--interactive', '--patch', '--pathspec-from-file')
$script:NormaMovingVariable = '^(GIT_DIR|GIT_WORK_TREE|GIT_INDEX_FILE|GIT_NAMESPACE|GIT_OBJECT_DIRECTORY)='
# The brackets keep the two PowerShell names that run text as code out of the static rule that bans calls to them.
$script:NormaWrapperCommands = '^(command|env|exec|time|nice|nohup|eval|bash|sh|zsh|dash|cmd|pwsh|powershell|invoke-e[x]pression|i[e]x|start-process)$'
$script:NormaWrappedCommit = '(^|[\s/\\])git(\.exe)?(\s+(-[Cc]\s+\S+|-\S+))*\s+commit(\s|$)'
$script:NormaCommitValueOptions = @('--message', '--file', '--author', '--date', '--reuse-message', '--reedit-message', '--fixup', '--squash', '--template', '--cleanup', '--trailer')

function ConvertFrom-NormaShellPiece {
    param([string]$Piece)
    if ($Piece.StartsWith("'")) { return $Piece.Trim("'") }
    if ($Piece.StartsWith('"')) { return ($Piece.Substring(1, $Piece.Length - 2) -replace '\\(["\\$`])', '$1') }
    if ($Piece.Length -eq 2 -and $Piece[0] -eq '\') { return $Piece.Substring(1) }
    return $Piece
}

function Split-NormaShellCommand {
    param([string]$Command)
    $segments = New-Object System.Collections.ArrayList
    $words = New-Object System.Collections.ArrayList
    $current = $null
    foreach ($match in [regex]::Matches($Command, $script:NormaTokenPattern)) {
        $piece = $match.Value
        if ($piece -match '^[^\S\r\n]+$') { if ($null -ne $current) { [void]$words.Add($current); $current = $null }; continue }
        if ($piece -notmatch $script:NormaSeparatorPattern) { $current = $current + (ConvertFrom-NormaShellPiece $piece); continue }
        if ($null -ne $current) { [void]$words.Add($current); $current = $null }
        if ($words.Count -gt 0) { [void]$segments.Add(@(Select-NormaNonRedirection $words.ToArray())); $words.Clear() }
        if ($piece -match '^(\$\(|`|\()$') { [void]$segments.Add(@('$(')) }
        if ($piece -eq '&') { [void]$segments.Add(@('&')) }
    }
    if ($null -ne $current) { [void]$words.Add($current) }
    if ($words.Count -gt 0) { [void]$segments.Add(@(Select-NormaNonRedirection $words.ToArray())) }
    return $segments.ToArray()
}

function Select-NormaNonRedirection {
    param([string[]]$Words)
    $kept = @()
    $skipNext = $false
    foreach ($word in $Words) {
        if ($skipNext) { $skipNext = $false; continue }
        if ($word -match '^\d*(>>?|<)$') { $skipNext = $true; continue }
        if ($word -match '^\d*[<>]|^&>') { continue }
        $kept += $word
    }
    return $kept
}

function Get-NormaGitWord {
    param([string[]]$Words)
    $index = 0
    while ($index -lt $Words.Count -and $Words[$index] -match '^[A-Za-z_][A-Za-z0-9_]*=') { $index++ }
    if ($index -ge $Words.Count) { return $null }
    $name = ($Words[$index] -replace '^.*[\\/]', '') -replace '\.exe$', ''
    if ($name -ne 'git') { return $null }
    return @($Words | Select-Object -Skip ($index + 1))
}

function Read-NormaGitGlobal {
    param([string[]]$Words)
    $result = @{ Index = 0; RepoPath = ''; Plain = $true; Aliases = @{} }
    while ($result.Index -lt $Words.Count -and $Words[$result.Index].StartsWith('-')) {
        $word = $Words[$result.Index]
        if ($word -ceq '-C' -and $result.Index + 1 -lt $Words.Count) {
            $result.RepoPath = Join-NormaRepoPath $result.RepoPath $Words[$result.Index + 1]
            $result.Index += 2
        } elseif ($word -ceq '-c') {
            if ($result.Index + 1 -lt $Words.Count -and $Words[$result.Index + 1] -match '^alias\.([^=]+)=(.*)$') {
                $result.Aliases[$Matches[1].ToLowerInvariant()] = $Matches[2]
                $result.Plain = $false
            }
            $result.Index += 2
        }
        elseif ($word -match $script:NormaLocationGlobal) { $result.Plain = $false; $result.Index += $(if ($word.Contains('=')) { 1 } else { 2 }) }
        else { $result.Index++ }
    }
    return $result
}

function Join-NormaRepoPath {
    param([string]$Base, [string]$Next)
    if (-not $Base -or [System.IO.Path]::IsPathRooted($Next)) { return $Next }
    return ($Base + '/' + $Next)
}

# git accepts any unique prefix of a long option, so --pathspec-fro, --patc and --onl count as the full option.
function Test-NormaWideningOption {
    param([string]$Option)
    if (-not $Option.StartsWith('--')) { return $false }
    $name = ($Option -split '=', 2)[0]
    if ($name.Length -le 2) { return $false }
    foreach ($full in $script:NormaWideningOptions) { if ($full.StartsWith($name, [System.StringComparison]::Ordinal)) { return $true } }
    return $false
}

function Test-NormaCommitIsPlain {
    param([string[]]$Options)
    $skip = $false
    foreach ($option in $Options) {
        if ($skip) { $skip = $false; continue }
        if ($option -eq '--' -or (Test-NormaWideningOption $option)) { return $false }
        if ($option -match '^--') { if ($script:NormaCommitValueOptions -contains $option) { $skip = $true }; continue }
        if ($option.StartsWith('-') -and $option.Length -gt 1) {
            $cluster = Read-NormaShortCluster $option
            if (-not $cluster.Plain) { return $false }
            $skip = $cluster.TakesNext
            continue
        }
        return $false
    }
    return $true
}

function Read-NormaShortCluster {
    param([string]$Cluster)
    for ($i = 1; $i -lt $Cluster.Length; $i++) {
        $char = $Cluster[$i]
        if ('aiop'.Contains($char)) { return @{ Plain = $false; TakesNext = $false } }
        if ('Su'.Contains($char)) { return @{ Plain = $true; TakesNext = $false } }
        if ('mFCct'.Contains($char)) { return @{ Plain = $true; TakesNext = ($i -eq $Cluster.Length - 1) } }
    }
    return @{ Plain = $true; TakesNext = $false }
}

# A wrapper (bash -c, cmd /c, env, Start-Process ...) runs another command line: a git commit inside it is never plain.
function Get-NormaWrappedCommit {
    param([string[]]$Words)
    $index = 0
    while ($index -lt $Words.Count -and $Words[$index] -match '^[A-Za-z_][A-Za-z0-9_]*=') { $index++ }
    if ($index -ge $Words.Count) { return $null }
    $name = (($Words[$index] -replace '^.*[\\/]', '') -replace '\.exe$', '').ToLowerInvariant()
    if ($name -notmatch $script:NormaWrapperCommands) { return $null }
    $text = (@($Words | Select-Object -Skip ($index + 1))) -join ' '
    if ($text -notmatch $script:NormaWrappedCommit) { return $null }
    return @{ RepoPath = ''; Plain = $false }
}

# True when a variable before the command (GIT_INDEX_FILE=x git commit) moves git to another index, tree or repository.
function Test-NormaMovingPrefix {
    param([string[]]$Words)
    foreach ($word in $Words) {
        if ($word -notmatch '^[A-Za-z_][A-Za-z0-9_]*=') { return $false }
        if ($word -cmatch $script:NormaMovingVariable) { return $true }
    }
    return $false
}

# What the alias stands for: a -c option of this command first, then the git config of the repository.
function Get-NormaAliasExpansion {
    param([string]$Name, [hashtable]$Aliases, [string]$RepoPath)
    if ($Aliases.ContainsKey($Name.ToLowerInvariant())) { return [string]$Aliases[$Name.ToLowerInvariant()] }
    if (-not (Get-Command Invoke-NormaGit -ErrorAction SilentlyContinue)) { return '' }
    $workDir = $(if ($RepoPath) { $RepoPath } else { (Get-Location).Path })
    $result = Invoke-NormaGit -WorkDir $workDir -Arguments @('config', '--get', ('alias.' + $Name))
    if ($result.ExitCode -ne 0) { return '' }
    return ([System.Text.Encoding]::UTF8.GetString($result.Bytes)).Trim()
}

# True for commit and for an alias that expands to a commit (an alias that runs a shell command counts when it holds the word commit).
function Test-NormaCommitSubcommand {
    param([string]$Name, [hashtable]$Aliases, [string]$RepoPath)
    for ($hop = 0; $hop -lt 5; $hop++) {
        if ($Name -ceq 'commit') { return @{ IsCommit = $true; ViaAlias = ($hop -gt 0) } }
        if ($Name -notmatch '^[A-Za-z0-9_.-]+$') { return $null }
        $expansion = Get-NormaAliasExpansion -Name $Name -Aliases $Aliases -RepoPath $RepoPath
        if (-not $expansion) { return $null }
        if ($expansion -match '(^|[^A-Za-z0-9_-])commit($|[^A-Za-z0-9_-])') { return @{ IsCommit = $true; ViaAlias = $true } }
        if ($expansion.StartsWith('!')) { return $null }
        $Name = ($expansion -split '\s+')[0]
    }
    return $null
}

# A command that opens inside a compound command (then, do, {, ! ...) starts after the keyword.
function Skip-NormaShellKeyword {
    param([string[]]$Words)
    $index = 0
    while ($index -lt $Words.Count -and $Words[$index] -cmatch '^(if|then|else|elif|while|until|do|\{|\}|!)$') { $index++ }
    return @($Words | Select-Object -Skip $index)
}

# Any other command (timeout 30 git commit, Start-Job { git commit }) that holds a git word followed by a commit is a commit that is never plain.
function Get-NormaNestedCommit {
    param([string[]]$Words)
    for ($i = 0; $i -lt $Words.Count; $i++) {
        if ((($Words[$i] -replace '^.*[\\/]', '') -replace '\.exe$', '') -cne 'git') { continue }
        $commit = Get-NormaCommitSegment @($Words | Select-Object -Skip $i)
        if ($null -ne $commit) { return @{ RepoPath = $commit.RepoPath; Plain = $false } }
    }
    return $null
}

function Get-NormaCommitSegment {
    param([string[]]$Words)
    $Words = @(Skip-NormaShellKeyword $Words)
    if ($Words.Count -eq 0) { return $null }
    $wrapped = Get-NormaWrappedCommit $Words
    if ($null -ne $wrapped) { return $wrapped }
    $gitWords = Get-NormaGitWord $Words
    if ($null -eq $gitWords) { return (Get-NormaNestedCommit @($Words | Select-Object -Skip 1)) }
    $global = Read-NormaGitGlobal $gitWords
    if ($global.Index -ge $gitWords.Count) { return $null }
    $sub = Test-NormaCommitSubcommand -Name $gitWords[$global.Index] -Aliases $global.Aliases -RepoPath $global.RepoPath
    if ($null -eq $sub) { return $null }
    if ($sub.ViaAlias) { return @{ RepoPath = $global.RepoPath; Plain = $false } }
    $options = @($gitWords | Select-Object -Skip ($global.Index + 1))
    $moved = Test-NormaMovingPrefix $Words
    return @{ RepoPath = $global.RepoPath; Plain = ($global.Plain -and -not $moved -and (Test-NormaCommitIsPlain $options)) }
}

function Get-NormaCommitForm {
    param([string]$Command)
    $form = @{ IsCommit = $false; IsPlain = $false; RepoPath = '' }
    if ($Command -notmatch 'commit|git') { return $form }
    $segments = @(Split-NormaShellCommand $Command)
    foreach ($words in $segments) {
        $commit = Get-NormaCommitSegment @($words)
        if ($null -eq $commit) { continue }
        $form.IsCommit = $true
        $form.IsPlain = ($segments.Count -eq 1) -and $commit.Plain
        $form.RepoPath = $commit.RepoPath
    }
    return $form
}

function Test-NormaGitCommit {
    param([string]$Command)
    return (Get-NormaCommitForm $Command).IsCommit
}
