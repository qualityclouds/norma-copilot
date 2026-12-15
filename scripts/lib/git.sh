#!/usr/bin/env bash
# All git reads. Every call has its own timeout and stops at the deadline of the hook call.

seconds_left() {
  local now
  now=$(date +%s)
  if [ -z "${NORMA_DEADLINE:-}" ]; then printf '3600'; return; fi
  if [ "$NORMA_DEADLINE" -gt "$now" ]; then printf '%s' $((NORMA_DEADLINE - now)); else printf '0'; fi
}

# run_with_limit SECONDS COMMAND...: runs the command and stops it after SECONDS (exit code 124 or 143).
# It uses timeout when the system has it. macOS has none and rule 6a forbids an install, so a watchdog takes its place.
run_with_limit() {
  local limit=$1
  shift
  if [ -z "${NORMA_FORCE_WATCHDOG:-}" ] && command -v timeout > /dev/null 2>&1; then
    timeout "$limit" "$@"
    return
  fi
  watchdog_run "$limit" "$@"
}

# watchdog_dog SECONDS PID: waits for the time to pass, then kills the process; a TERM signal ends the wait early.
watchdog_dog() {
  local nap
  sleep "$1" &
  nap=$!
  trap 'kill "$nap" 2> /dev/null; exit 0' TERM
  wait "$nap"
  kill "$2" 2> /dev/null; sleep 1; kill -9 "$2" 2> /dev/null
}

# watchdog_run SECONDS COMMAND...: the command runs in the background with the stdin of the caller, kept through fd 9
# (a background job of a script would read /dev/null), and a second process kills it when the time is over.
watchdog_run() {
  local limit=$1 pid dog status
  shift
  exec 9<&0
  "$@" <&9 &
  pid=$!
  exec 9<&-
  watchdog_dog "$limit" "$pid" > /dev/null 2>&1 &
  dog=$!
  wait "$pid"
  status=$?
  kill "$dog" 2> /dev/null
  wait "$dog" 2> /dev/null
  return "$status"
}

# run_git DIR ARG...: runs git in DIR with the options that make its output stable, within its own time limit.
run_git() {
  local dir=$1 left limit
  shift
  left=$(seconds_left)
  limit=10
  [ "$left" -lt "$limit" ] && limit=$left
  [ "$limit" -gt 0 ] || return 1
  GIT_TERMINAL_PROMPT=0 run_with_limit "$limit" git -C "$dir" -c core.quotepath=off --no-optional-locks "$@"
}

# mark_git_hung STATUS: sets NORMA_GIT_HUNG when the status is the one of a command stopped by its time limit.
mark_git_hung() {
  case $1 in 124 | 137 | 143) NORMA_GIT_HUNG=1 ;; esac
}

# strip_remote_credentials URL: prints the URL without the user and password of an http(s) remote (the scp-like ssh form stays).
strip_remote_credentials() {
  printf '%s' "$1" | sed -E 's#^([Hh][Tt][Tt][Pp][Ss]?://)[^/@]*@#\1#'
}

# repository CWD: sets NORMA_REPO_ROOT and NORMA_REMOTE (the remote is empty when there is none).
repository() {
  local first
  NORMA_REPO_ROOT=''; NORMA_REMOTE=''; NORMA_GIT_HUNG=''
  [ -n "$1" ] && [ -d "$1" ] || return 1
  NORMA_REPO_ROOT=$(run_git "$1" rev-parse --show-toplevel 2> /dev/null) || { mark_git_hung $?; NORMA_REPO_ROOT=''; return 1; }
  [ -n "$NORMA_REPO_ROOT" ] || return 1
  NORMA_REMOTE=$(run_git "$NORMA_REPO_ROOT" remote get-url origin 2> /dev/null) || { mark_git_hung $?; NORMA_REMOTE=''; }
  if [ -z "$NORMA_REMOTE" ]; then
    first=$(run_git "$NORMA_REPO_ROOT" remote 2> /dev/null | head -n 1)
    [ -z "$first" ] || NORMA_REMOTE=$(run_git "$NORMA_REPO_ROOT" remote get-url "$first" 2> /dev/null)
  fi
  NORMA_REMOTE=$(strip_remote_credentials "$NORMA_REMOTE")
  return 0
}

# dirty_files ROOT: fills FILE_PATH and FILE_OLD (deletions are dropped).
dirty_files() {
  local entry status path old='' rename=0
  FILE_PATH=(); FILE_OLD=(); FILE_MODE=()
  while IFS= read -r -d '' entry; do
    if [ "$rename" = 1 ]; then rename=0; FILE_OLD[${#FILE_PATH[@]} - 1]=$entry; continue; fi
    [ "${#entry}" -ge 4 ] || continue
    status=${entry:0:2}; path=${entry:3}
    case $status in *D*) continue ;; esac
    FILE_PATH+=("$path"); FILE_OLD+=(''); FILE_MODE+=('')
    case $status in *R* | *C*) rename=1 ;; esac
  done < <(run_git "$1" status --porcelain=v1 -z --untracked-files=no 2> /dev/null)
  : "$old"
}

# staged_files ROOT: fills FILE_PATH, FILE_OLD and FILE_MODE with the staged files (rename aware).
staged_files() {
  local entry mode letter expect=0 old=''
  FILE_PATH=(); FILE_OLD=(); FILE_MODE=()
  while IFS= read -r -d '' entry; do
    if [ "$expect" -gt 0 ]; then
      if [ "$expect" = 2 ]; then old=$entry; expect=1; continue; fi
      FILE_PATH+=("$entry"); FILE_OLD+=("$old"); FILE_MODE+=("$mode"); expect=0; old=''
      continue
    fi
    [[ $entry == :* ]] || continue
    set -- $entry
    mode=$2; letter=${5:0:1}
    case $letter in R | C) expect=2 ;; *) expect=1 ;; esac
  done < <(run_git "$1" diff --cached --raw -z -M --diff-filter=ACMR --no-ext-diff 2> /dev/null)
}

tracked_mode() {
  local line
  line=$(run_git "$1" ls-files -s -- "$2" 2> /dev/null | head -n 1)
  printf '%s' "${line%% *}"
}

# worktree_hashes ROOT PATH...: prints one "hash<TAB>path" line for each path.
worktree_hashes() {
  local root=$1 hashes p i=0
  shift
  [ "$#" -gt 0 ] || return 0
  hashes=$(printf '%s\n' "$@" | run_git "$root" hash-object --stdin-paths 2> /dev/null) || return 0
  while IFS= read -r p; do
    i=$((i + 1))
    printf '%s\t%s\n' "$p" "${!i}"
  done <<< "$hashes"
}
