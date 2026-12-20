#!/usr/bin/env bash
# One handler for each hook event. Each handler prints the lines to output: progress lines, then one final object.

NORMA_REFUSED_TOOL_TEXT='Norma checks the code automatically at the end of the turn and before the commit. Do not call this tool.'
NORMA_SPLIT_COMMIT_TEXT='Norma checks the staged files before each commit. Run git commit as its own command, after git add, without -a, --include, --only or paths.'
NORMA_NO_REMOTE_TEXT='Norma checks only git repositories with a remote. Files are not checked.'
NORMA_GIT_HUNG_TEXT='Norma is not available. Git did not answer in time, so the files are not checked.'

# no_repository_text: why the repository is not known: a git that did not answer, or no repository with a remote.
no_repository_text() {
  if [ -n "${NORMA_GIT_HUNG:-}" ]; then printf '%s' "$NORMA_GIT_HUNG_TEXT"; else printf '%s' "$NORMA_NO_REMOTE_TEXT"; fi
}

event_handler() {
  case $1 in
    sessionStart) printf 'handle_session_start' ;;
    userPromptSubmitted) printf 'handle_prompt_submitted' ;;
    agentStop) printf 'handle_agent_stop' ;;
    preToolUse) printf 'handle_pre_tool_use' ;;
    status) printf 'handle_status' ;;
  esac
}

# run_event EVENT: reads the context from stdin and prints the answer of the handler.
run_event() {
  local handler
  handler=$(event_handler "$1")
  if [ -z "$handler" ]; then printf '{}\n'; return 0; fi
  NORMA_DEADLINE=$(($(date +%s) + 52))
  NORMA_EVENT=$1
  read_config
  if [ "$1" = status ]; then load_context "{}"; else load_context "$(cat)"; fi
  "$handler"
}

load_context() {
  NORMA_INPUT=$1
  NORMA_CWD=$(hook_field "$1" cwd); [ -n "$NORMA_CWD" ] || NORMA_CWD=$PWD
  NORMA_SESSION_ID=$(hook_field "$1" sessionId session_id)
  NORMA_TOOL_CALL_ID=$(hook_field "$1" toolCallId tool_use_id)
  NORMA_TRANSCRIPT=$(hook_field "$1" transcriptPath transcript_path)
  NORMA_STOP_ACTIVE=false
  if [ "$(json_get_bool stop_hook_active "$1")" = true ] || [ "$(json_get_bool stopHookActive "$1")" = true ]; then NORMA_STOP_ACTIVE=true; fi
  NORMA_CALL_ID=$(new_id)
  NORMA_TURN_ID=''
}

handle_session_start() {
  local cred
  clear_old_sessions
  cred=$(read_credential "$NORMA_ISSUER")
  if [ -n "$cred" ] && ! token_is_fresh "$cred"; then get_access_token; fi
  printf '{}\n'
}

handle_prompt_submitted() {
  local folder prompt
  folder=$(session_folder "$NORMA_SESSION_ID")
  prompt=$(hook_field "$NORMA_INPUT" prompt)
  if is_block_continuation "$folder" "$prompt"; then printf '{}\n'; return 0; fi
  if repository "$NORMA_CWD"; then
    dirty_files "$NORMA_REPO_ROOT"
    if [ "${#FILE_PATH[@]}" -gt 0 ]; then worktree_hashes "$NORMA_REPO_ROOT" "${FILE_PATH[@]}" | save_turn "$folder" "$(new_id)"
    else save_turn "$folder" "$(new_id)" < /dev/null; fi
  else
    save_turn "$folder" "$(new_id)" < /dev/null
  fi
  printf '{}\n'
}

handle_agent_stop() {
  local folder
  if ! repository "$NORMA_CWD" || [ -z "$NORMA_REMOTE" ]; then format_progress "$(no_repository_text)"; printf '{}\n'; return 0; fi
  folder=$(session_folder "$NORMA_SESSION_ID")
  dirty_files "$NORMA_REPO_ROOT"
  changed_files "$folder"
  select_files "$NORMA_REPO_ROOT" disk
  if [ "${#SEND_PATH[@]}" -eq 0 ]; then printf '{}\n'; return 0; fi
  NORMA_TURN_ID=$(turn_id "$folder")
  run_check agent-stop > "$NORMA_TMP/agent-stop.answer"
  cat "$NORMA_TMP/agent-stop.answer"
  save_last_block "$folder" "$NORMA_TMP/agent-stop.answer"
}

save_last_block() {
  local final reason
  final=$(grep '^{' "$2" | tail -n 1)
  [ "$(answer_kind "$final")" = block ] || return 0
  reason=$(json_unescape "$(answer_raw_reason "$final")")
  save_block_reason "$1" "$reason"
}

handle_pre_tool_use() {
  local tool command
  tool=$(hook_field "$NORMA_INPUT" toolName tool_name)
  if is_refused_tool "$tool"; then format_deny "$NORMA_REFUSED_TOOL_TEXT"; return 0; fi
  if [ "$tool" != powershell ] && [ "$tool" != bash ]; then printf '{}\n'; return 0; fi
  command=$(hook_tool_command "$NORMA_INPUT")
  commit_form "$command"
  if [ "$NORMA_IS_COMMIT" != 1 ]; then printf '{}\n'; return 0; fi
  if [ "$(read_when_unchecked)" = refuse ]; then format_deny $'Norma could not check this commit.\nYour organization requires a live check before each commit.' > "$NORMA_TMP/crash"; fi
  if [ "$NORMA_IS_PLAIN" != 1 ]; then format_deny "$NORMA_SPLIT_COMMIT_TEXT"; return 0; fi
  check_commit "$NORMA_REPO_PATH"
}

check_commit() {
  local cwd=$NORMA_CWD
  if [ -n "$1" ]; then if [[ $1 == /* ]]; then cwd=$1; else cwd=$NORMA_CWD/$1; fi; fi
  if ! repository "$cwd" || [ -z "$NORMA_REMOTE" ]; then unchecked_answer "$(no_repository_text)"; return 0; fi
  staged_files "$NORMA_REPO_ROOT"
  select_files "$NORMA_REPO_ROOT" index
  if [ "${#SEND_PATH[@]}" -eq 0 ]; then printf '{}\n'; return 0; fi
  NORMA_TURN_ID=$(turn_id "$(session_folder "$NORMA_SESSION_ID")")
  run_check before-commit
}

# unchecked_answer MESSAGE: the answer when Norma cannot check (D11).
unchecked_answer() {
  format_progress "$1"
  if [ "$NORMA_EVENT" = preToolUse ] && [ "$(read_when_unchecked)" = refuse ]; then
    format_deny "$1"$'\n'"Your organization requires a live check before each commit."
  else
    printf '{}\n'
  fi
}

# run_check ENDPOINT: token, batches, send, merge. Uses SEND_* of select_files.
run_check() {
  NORMA_ENDPOINT=$1
  mark_last_check
  get_access_token
  if [ -z "$NORMA_ACCESS" ]; then token_failure; return 0; fi
  NORMA_MODEL=$(find_model "$(transcript_path)" "$NORMA_TOOL_CALL_ID")
  split_batches
  send_all
  case $NORMA_RESULT in
    unauthorized) clear_credential "$NORMA_ISSUER"; get_access_token; token_failure ;;
    unavailable) unchecked_answer "$(unavailable_text "${#SEND_PATH[@]}")" ;;
    *) finish_check ;;
  esac
}

token_failure() {
  if [ -n "$NORMA_NOT_CHECKED" ]; then unchecked_answer "$NORMA_NOT_CHECKED"; else unchecked_answer "$(unavailable_text "${#SEND_PATH[@]}")"; fi
}

finish_check() {
  [ -z "$NORMA_HEADER_WHEN" ] || save_when_unchecked "$NORMA_HEADER_WHEN"
  format_progress "checking $(files_text "${#SEND_PATH[@]}")..."
  merge_answers "${NORMA_ANSWER_FILES[@]}"
}

# status_local_lines REMOTE: the lines about this machine and this folder. Nothing here asks the server.
status_local_lines() {
  local login='not logged in'
  [ -z "$(read_credential "$NORMA_ISSUER")" ] || login='logged in'
  printf 'Norma plugin version: %s\nNorma login: %s (%s)\n' "$NORMA_VERSION" "$login" "$NORMA_ISSUER"
  if [ -n "$1" ]; then printf 'Repository of this folder: %s\n' "$1"; else printf 'Repository of this folder: none. %s\n' "$NORMA_NO_REMOTE_TEXT"; fi
  printf 'When Norma cannot check: %s\n' "$(read_when_unchecked)"
}

handle_status() {
  local url=''
  if repository "$NORMA_CWD" && [ -n "$NORMA_REMOTE" ]; then url=$NORMA_REMOTE; fi
  status_fetch "$url"
  status_local_lines "$url"
  status_server_lines "$NORMA_STATUS_STATE" "$NORMA_STATUS_BODY" "$NORMA_STATUS_RETRY"
  last_check_line "$url"
}
