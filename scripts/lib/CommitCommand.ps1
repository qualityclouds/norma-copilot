# Finds out if a shell command is a git commit, and if its index is what the commit takes (plain).
# The command is split like a shell does (quotes, separators) and the git options are read as tokens.

$script:NormaTokenPattern = '''[^'']*''|"(?:\\.|[^"\\])*"|\\.|\d*[<>]+&-?\d*|&>>?|&&|\|\||\$\(|[;|&\r\n()`]|\s+|[^\s''"\;|&()`]+'
$script:NormaSeparatorPattern = '^(&&|\|\||\$\(|[;|&\r\n()`])$'
$script:NormaFlagOnlyGlobal = @('--no-pager', '-p', '--paginate', '--no-replace-objects', '--literal-pathspecs', '--glob-pathspecs', '--noglob-pathspecs', '--icase-pathspecs', '--bare', '--no-optional-locks', '--no-advice', '--no-lazy-fetch')
$script:NormaLocationGlobal = '^--(git-dir|work-tree|namespace|exec-path|config-env|super-prefix)(=|$)'
$script:NormaCommitValueOptions = @('--message', '--file', '--author', '--date', '--reuse-message', '--reedit-message', '--fixup', '--squash', '--template', '--cleanup', '--trailer', '--pathspec-from-file')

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
        if ($piece -match '^\s+$') { if ($null -ne $current) { [void]$words.Add($current); $current = $null }; continue }
        if ($piece -notmatch $script:NormaSeparatorPattern) { $current = $current + (ConvertFrom-NormaShellPiece $piece); continue }
        if ($null -ne $current) { [void]$words.Add($current); $current = $null }
        if ($words.Count -gt 0) { [void]$segments.Add(@(Select-NormaNonRedirection $words.ToArray())); $words.Clear() }
        if ($piece -match '^(\$\(|`|\()$') { [void]$segments.Add(@('$(')) }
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
    $result = @{ Index = 0; RepoPath = ''; Plain = $true }
    while ($result.Index -lt $Words.Count -and $Words[$result.Index].StartsWith('-')) {
        $word = $Words[$result.Index]
        if ($word -ceq '-C' -and $result.Index + 1 -lt $Words.Count) {
            $result.RepoPath = Join-NormaRepoPath $result.RepoPath $Words[$result.Index + 1]
            $result.Index += 2
        } elseif ($word -ceq '-c') { $result.Index += 2 }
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

function Test-NormaCommitIsPlain {
    param([string[]]$Options)
    $skip = $false
    foreach ($option in $Options) {
        if ($skip) { $skip = $false; continue }
        if ($option -eq '--' -or $option -match '^--(all|include|only|interactive|patch)$') { return $false }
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

function Get-NormaCommitSegment {
    param([string[]]$Words)
    $gitWords = Get-NormaGitWord $Words
    if ($null -eq $gitWords) { return $null }
    $global = Read-NormaGitGlobal $gitWords
    if ($global.Index -ge $gitWords.Count -or $gitWords[$global.Index] -ne 'commit') { return $null }
    $options = @($gitWords | Select-Object -Skip ($global.Index + 1))
    return @{ RepoPath = $global.RepoPath; Plain = ($global.Plain -and (Test-NormaCommitIsPlain $options)) }
}

function Get-NormaCommitForm {
    param([string]$Command)
    $form = @{ IsCommit = $false; IsPlain = $false; RepoPath = '' }
    if ($Command -notmatch 'commit') { return $form }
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
