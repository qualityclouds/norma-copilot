#!/usr/bin/env bash
# The result of the last live check of this machine, one small file for each Norma API and repository (QSA-2922).
# The hook saves it after it printed the answer. The status command reads it. The file holds no token and no file content.
# It is in the secret folder, not in COPILOT_PLUGIN_DATA: the skill that runs status has no COPILOT_PLUGIN_DATA.

NORMA_LAST_CHECK_MAX=400

# last_check_path API_BASE REMOTE
last_check_path() { printf '%s/last-check-%s' "$(secret_folder)" "$(issuer_key "$1"$'\n'"$2")"; }

# mark_last_check: run_check calls it when it starts to check a repository. run_event runs in a subshell, so the
# marker is a file. A path that makes no check (no remote, a refused tool, a split commit) leaves no marker.
mark_last_check() {
  printf '%s\n%s\n%s\n' "$NORMA_EVENT" "$NORMA_API_BASE" "$NORMA_REMOTE" > "$NORMA_TMP/last-check.marker" 2> /dev/null
  return 0
}

# last_check_summary LINES: prints the decision (allowed, blocked or refused), then one line of text with the progress
# messages and the first line of the reason, without control characters and with at most 400 characters.
last_check_summary() {
  local line final='' text='' reason decision
  while IFS= read -r line; do
    case $line in
      '{"type":"progress"'* | '{"type": "progress"'*) text="${text:+$text }$(status_clean "$(json_get_string message "$line")")" ;;
      '{'*) final=$line ;;
    esac
  done <<< "$1"
  case $(answer_kind "$final") in block) decision=blocked ;; deny) decision=refused ;; *) decision=allowed ;; esac
  reason=$(json_unescape "$(answer_raw_reason "$final")")
  reason=$(status_clean "${reason%%$'\n'*}")
  [ -z "$reason" ] || text="${text:+$text }$reason"
  printf '%s\n%s\n' "$decision" "${text:0:$NORMA_LAST_CHECK_MAX}"
}

# write_last_check FILE EVENT DECISION MESSAGE: a temporary file, then a rename, with mode 600. An error is ignored.
write_last_check() {
  local temp="$1.tmp.$$"
  (umask 077; mkdir -p "$(dirname "$1")" \
    && printf 'time=%s\nevent=%s\ndecision=%s\nmessage=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$2" "$3" "$4" > "$temp" \
    && mv -f "$temp" "$1" && chmod 600 "$1") > /dev/null 2>&1 || rm -f "$temp" 2> /dev/null
  return 0
}

# save_last_check ANSWER: ANSWER is the text that the hook printed. Nothing is saved without a marker.
save_last_check() {
  local marker=$NORMA_TMP/last-check.marker event api remote summary
  [ -s "$marker" ] || return 0
  { read -r event; read -r api; read -r remote; } < "$marker"
  [ -n "$remote" ] || return 0
  summary=$(last_check_summary "$1")
  write_last_check "$(last_check_path "$api" "$remote")" "$event" "${summary%%$'\n'*}" "${summary#*$'\n'}"
}

# last_check_value FILE KEY
last_check_value() { sed -n "s/^$2=//p" "$1" | head -n 1; }

last_check_phrase() {
  case $1/$2 in
    preToolUse/allowed) printf 'before commit, the commit was allowed' ;;
    preToolUse/refused) printf 'before commit, the commit was refused' ;;
    agentStop/allowed) printf 'end of turn, the changes were allowed' ;;
    agentStop/blocked) printf 'end of turn, the agent was asked to fix issues' ;;
    *) printf 'the result is not known' ;;
  esac
}

# last_check_line REMOTE: the status line for the repository of this folder.
last_check_line() {
  local file time message
  file=$(last_check_path "$NORMA_API_BASE" "$1")
  time=$(status_clean "$(last_check_value "$file" time 2> /dev/null)")
  if [ -z "$1" ] || [ -z "$time" ]; then printf 'Last live check on this machine: none yet\n'; return 0; fi
  message=$(status_clean "$(last_check_value "$file" message)")
  printf 'Last live check on this machine: %s, %s.%s\n' "$time" \
    "$(last_check_phrase "$(last_check_value "$file" event)" "$(last_check_value "$file" decision)")" "${message:+ $message}"
}
