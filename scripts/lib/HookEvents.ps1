# One handler for each hook event. Each handler returns the lines to print: progress lines, then one final object.

$script:NormaHandlers = @{
    sessionStart        = 'Invoke-NormaSessionStart'
    userPromptSubmitted = 'Invoke-NormaPromptSubmitted'
    agentStop           = 'Invoke-NormaAgentStop'
    preToolUse          = 'Invoke-NormaPreToolUse'
    status              = 'Invoke-NormaStatus'
}
$script:NormaRefusedToolText = 'Norma checks the code automatically at the end of the turn and before the commit. Do not call this tool.'
$script:NormaNoRemoteText = 'Norma checks only git repositories with a remote. Files are not checked.'
$script:NormaGitHungText = 'Norma is not available. Git did not answer in time, so the files are not checked.'
$script:NormaSplitCommitText = 'Norma checks the staged files before each commit. Run git commit as its own command, after git add, without -a, --include, --only or paths.'

# Why the repository is not known: a git that did not answer (its last call did not finish), or no repository with a remote.
function Get-NormaNoRepositoryText {
    if ($script:NormaGitHung) { return $script:NormaGitHungText }
    return $script:NormaNoRemoteText
}

function Invoke-NormaHook {
    param([string]$HookEvent)
    $handler = $script:NormaHandlers[$HookEvent]
    if (-not $handler) { return @('{}') }
    if (Test-NormaPluginStandsDown $script:NormaCopy $HookEvent (Get-NormaPolicyFilePath)) { Clear-NormaHookInput; return @('{}') }
    $script:NormaDeadline = [datetime]::UtcNow.AddSeconds(52)
    $hookInput = if ($HookEvent -eq 'status') { New-Object PSObject } else { Read-NormaHookInput }
    $context = Get-NormaContext $HookEvent $hookInput
    return @(& $handler $context)
}

function Get-NormaContext {
    param([string]$HookEvent, $HookInput)
    $cwd = [string](Get-NormaField $HookInput @('cwd'))
    if (-not $cwd) { $cwd = (Get-Location).Path }
    return @{
        HookEvent = $HookEvent; Input = $HookInput; Cwd = $cwd; Config = $(if ($HookEvent -eq 'preToolUse') { $null } else { Get-NormaConfig })
        SessionId = [string](Get-NormaField $HookInput @('sessionId', 'session_id'))
        ToolCallId = [string](Get-NormaField $HookInput @('toolCallId', 'tool_use_id'))
        TranscriptPath = [string](Get-NormaField $HookInput @('transcriptPath', 'transcript_path'))
        StopHookActive = [bool](Get-NormaField $HookInput @('stop_hook_active', 'stopHookActive'))
    }
}

function Invoke-NormaSessionStart {
    param($Context)
    Clear-NormaOldSession
    $credential = Read-NormaCredential $Context.Config.Issuer
    if ($credential -and -not (Test-NormaTokenFresh $credential)) { [void](Get-NormaAccessToken $Context.Config) }
    return @('{}')
}

function Invoke-NormaPromptSubmitted {
    param($Context)
    $folder = Get-NormaSessionFolder $Context.SessionId
    $prompt = [string](Get-NormaField $Context.Input @('prompt'))
    if (Test-NormaBlockContinuation $folder $prompt) { return @('{}') }
    $repository = Get-NormaRepository $Context.Cwd
    $snapshot = @{}
    if ($repository) {
        $dirty = @(Get-NormaDirtyFile $repository.Root)
        $snapshot = Get-NormaWorktreeHash $repository.Root @($dirty | ForEach-Object { $_.Path })
    }
    Save-NormaTurn $folder ([guid]::NewGuid().ToString('N')) $snapshot
    return @('{}')
}

function Get-NormaTurnId {
    param([string]$SessionFolder)
    $turn = Read-NormaTurn $SessionFolder
    if ($turn) { return $turn.TurnId }
    return ''
}

function Invoke-NormaAgentStop {
    param($Context)
    # The reads that do not need the top folder start first, so that the four git calls run at the same time.
    $dirtyCall = Request-NormaDirtyFile $Context.Cwd
    $modesCall = Request-NormaTrackedMode $Context.Cwd
    $repository = Get-NormaRepository $Context.Cwd
    if (-not $repository -or -not $repository.RemoteUrl) {
        # A started git that nobody waits for is never stopped, and it keeps the pipes of the hook open.
        [void](Complete-NormaGit $dirtyCall); [void](Complete-NormaGit $modesCall)
        return @((Format-NormaProgress (Get-NormaNoRepositoryText)), '{}')
    }
    $folder = Get-NormaSessionFolder $Context.SessionId
    $dirty = @(Get-NormaDirtyFile $repository.Root $dirtyCall)
    $hashes = Get-NormaWorktreeHash $repository.Root @($dirty | ForEach-Object { $_.Path })
    $changed = Find-NormaTurnChange (Read-NormaTurn $folder) $dirty $hashes
    $selected = Select-NormaSentFile $changed (Get-NormaTrackedMode $repository.Root $modesCall)
    $files = @(Add-NormaFileContent $selected $repository.Root 'disk')
    if ($files.Count -eq 0) { return @('{}') }
    $Context.Repository = $repository
    $Context.TurnId = Get-NormaTurnId $folder
    $answer = Invoke-NormaCheck $Context $files 'agent-stop'
    Save-NormaLastBlock $folder $answer
    return $answer
}

function Save-NormaLastBlock {
    param([string]$Folder, [string[]]$Lines)
    $final = $Lines[$Lines.Count - 1]
    if ((Get-NormaAnswerKind $final) -ne 'block') { return }
    Save-NormaBlockReason $Folder ((ConvertFrom-Json $final).reason)
}

function Invoke-NormaPreToolUse {
    param($Context)
    $toolName = [string](Get-NormaField $Context.Input @('toolName', 'tool_name'))
    if (Test-NormaRefusedTool $toolName) { return @((Format-NormaDeny $script:NormaRefusedToolText)) }
    if ($toolName -ne 'powershell' -and $toolName -ne 'bash') { return @('{}') }
    $form = Get-NormaCommitForm (Get-NormaToolCommand $Context.Input)
    if (-not $form.IsCommit) { return @('{}') }
    $script:NormaCrashAnswer = if ((Read-NormaWhenUnchecked) -eq 'refuse') { Format-NormaDeny "Norma could not check this commit.`nYour organization requires a live check before each commit." } else { $null }
    if (-not $form.IsPlain) { return @((Format-NormaDeny $script:NormaSplitCommitText)) }
    return (Invoke-NormaCommitCheck $Context $form)
}

function Invoke-NormaCommitCheck {
    param($Context, $Form)
    $cwd = if ($Form.RepoPath) { Join-NormaRepoPath $Context.Cwd $Form.RepoPath } else { $Context.Cwd }
    $Context.Config = Get-NormaConfig
    $repository = Get-NormaRepository $cwd
    if (-not $repository -or -not $repository.RemoteUrl) { return (Resolve-NormaUnchecked $Context (Get-NormaNoRepositoryText)) }
    $staged = Select-NormaSentFile (Get-NormaStagedFile $repository.Root)
    $files = @(Add-NormaFileContent $staged $repository.Root 'index')
    if ($files.Count -eq 0) { return @('{}') }
    $Context.Repository = $repository
    $Context.TurnId = Get-NormaTurnId (Get-NormaSessionFolder $Context.SessionId)
    return (Invoke-NormaCheck $Context $files 'before-commit')
}

function Resolve-NormaUnchecked {
    param($Context, [string]$Message)
    $lines = @((Format-NormaProgress $Message))
    if ($Context.HookEvent -eq 'preToolUse' -and (Read-NormaWhenUnchecked) -eq 'refuse') {
        return $lines + (Format-NormaDeny ($Message + "`nYour organization requires a live check before each commit."))
    }
    return $lines + '{}'
}
