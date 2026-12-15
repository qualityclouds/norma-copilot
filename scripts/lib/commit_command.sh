#!/usr/bin/env bash
# Finds out if a shell command is a git commit, and if its index is what the commit takes (plain).
# The command is split like a shell does (quotes, separators) and the git options are read as tokens.
# The same rules as CommitCommand.ps1; tests/cases/commit-commands.json holds the shared cases.

NORMA_SEP=$'\x1e'

# shell_tokens COMMAND: fills NORMA_TOK with words; NORMA_SEP separates the segments.
shell_tokens() {
  local cmd=$1 i=0 n=${#1} c q='' word='' inword=0 next prev
  NORMA_TOK=()
  while [ "$i" -lt "$n" ]; do
    c=${cmd:i:1}; next=${cmd:i+1:1}; prev=''
    [ "$i" -gt 0 ] && prev=${cmd:i-1:1}
    if [ -n "$q" ]; then tok_quoted; else tok_plain; fi
    i=$((i + 1))
  done
  tok_flush
}

# These work on the variables of shell_tokens (bash has dynamic scope).
# tok_quoted: one character inside quotes.
tok_quoted() {
  if [ "$c" = "$q" ]; then q=''; return 0; fi
  if [ "$q" != '"' ] || [ "$c" != '\' ]; then word+=$c; return 0; fi
  i=$((i + 1)); c=${cmd:i:1}
  case $c in '"' | '\' | '$' | '`') word+=$c ;; *) word+="\\$c" ;; esac
}

# tok_plain: one character outside quotes.
tok_plain() {
  case $c in
    "'" | '"') q=$c; inword=1 ;;
    '\') i=$((i + 1)); word+=${cmd:i:1}; inword=1 ;;
    ' ' | $'\t') tok_flush ;;
    ';' | $'\n' | '|' | ')') tok_flush; tok_sep ;;
    '`' | '(') tok_flush; tok_sep; NORMA_TOK+=('$('); tok_sep ;;
    '&') tok_ampersand ;;
    '$') tok_dollar ;;
    *) word+=$c; inword=1 ;;
  esac
}

tok_ampersand() {
  if [ "$next" = '>' ] || [ "$prev" = '>' ] || [ "$prev" = '<' ]; then word+=$c; inword=1; return 0; fi
  tok_flush; tok_sep
  # A command that is sent to the background is not alone: the word & makes a segment of its own.
  if [ "$next" != '&' ] && [ "$prev" != '&' ]; then NORMA_TOK+=('&'); tok_sep; fi
}

tok_dollar() {
  if [ "$next" != '(' ]; then word+=$c; inword=1; return 0; fi
  tok_flush; tok_sep; NORMA_TOK+=('$('); tok_sep; i=$((i + 1))
}

# tok_flush and tok_sep close the word and the segment.
tok_flush() {
  if [ "$inword" = 1 ]; then NORMA_TOK+=("$word"); fi
  word=''; inword=0
}

tok_sep() {
  local last=$(( ${#NORMA_TOK[@]} - 1 ))
  if [ "$last" -ge 0 ] && [ "${NORMA_TOK[$last]}" != "$NORMA_SEP" ]; then NORMA_TOK+=("$NORMA_SEP"); fi
}

# The words of a segment that are not redirections go to NORMA_WORDS.
drop_redirections() {
  local word skip=0
  NORMA_WORDS=()
  for word in "$@"; do
    if [ "$skip" = 1 ]; then skip=0; continue; fi
    if [[ $word =~ ^[0-9]*(\>\>?|\<)$ ]]; then skip=1; continue; fi
    if [[ $word =~ ^[0-9]*[\<\>] ]] || [[ $word == '&>'* ]]; then continue; fi
    NORMA_WORDS+=("$word")
  done
}

join_repo_path() {
  if [ -z "$1" ] || [[ $2 == /* ]]; then printf '%s' "$2"; else printf '%s/%s' "$1" "$2"; fi
}

# git_global_option: reads the git option at words[i] and moves i past it (uses the variables of commit_segment).
git_global_option() {
  case ${words[$i]} in
    -C) NORMA_SEG_REPO=$(join_repo_path "$NORMA_SEG_REPO" "${words[$((i + 1))]:-}"); i=$((i + 2)) ;;
    -c) remember_alias "${words[$((i + 1))]:-}"; i=$((i + 2)) ;;
    --git-dir | --work-tree | --namespace | --exec-path | --config-env | --super-prefix) NORMA_SEG_PLAIN=0; i=$((i + 2)) ;;
    --git-dir=* | --work-tree=* | --namespace=* | --exec-path=* | --config-env=* | --super-prefix=*) NORMA_SEG_PLAIN=0; i=$((i + 1)) ;;
    *) i=$((i + 1)) ;;
  esac
}

# remember_alias NAME=VALUE: keeps a git -c alias.<name>=<value> option; the command is then never plain.
remember_alias() {
  case $1 in [Aa][Ll][Ii][Aa][Ss].*=*) ;; *) return 0 ;; esac
  NORMA_SEG_PLAIN=0
  NORMA_SEG_ALIASES+="${1#*.}"$'\n'
}

# alias_expansion NAME: prints what the alias stands for: a -c option of this command first, then the git config.
alias_expansion() {
  local line name lower
  lower=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
  while IFS= read -r line; do
    name=$(printf '%s' "${line%%=*}" | tr '[:upper:]' '[:lower:]')
    if [ "$name" = "$lower" ]; then printf '%s' "${line#*=}"; return 0; fi
  done <<< "$NORMA_SEG_ALIASES"
  if declare -F run_git > /dev/null; then run_git "${NORMA_SEG_REPO:-.}" config --get "alias.$1" 2> /dev/null; return 0; fi
  git -C "${NORMA_SEG_REPO:-.}" config --get "alias.$1" 2> /dev/null
  return 0
}

# commit_subcommand WORD: succeeds for commit and for an alias that expands to a commit (then NORMA_SEG_VIA_ALIAS=1).
# An alias that runs a shell command (!...) counts when that command holds the word commit.
commit_subcommand() {
  local name=$1 hops=0 expansion re='(^|[^A-Za-z0-9_-])commit($|[^A-Za-z0-9_-])'
  NORMA_SEG_VIA_ALIAS=0
  while [ "$hops" -lt 5 ]; do
    [ "$name" != commit ] || return 0
    case $name in '' | -* | *[!A-Za-z0-9_.-]*) return 1 ;; esac
    expansion=$(alias_expansion "$name")
    [ -n "$expansion" ] || return 1
    NORMA_SEG_VIA_ALIAS=1
    if [[ $expansion =~ $re ]]; then return 0; fi
    [[ $expansion != '!'* ]] || return 1
    name=${expansion%%[[:space:]]*}
    hops=$((hops + 1))
  done
  return 1
}

# commit_segment WORD...: sets NORMA_SEG_COMMIT (0 or 1), NORMA_SEG_PLAIN (0 or 1) and NORMA_SEG_REPO.
commit_segment() {
  local i=0 name words=("$@") plain=1
  NORMA_SEG_COMMIT=0; NORMA_SEG_PLAIN=1; NORMA_SEG_REPO=''; NORMA_SEG_ALIASES=''
  while [ "$i" -lt "${#words[@]}" ]; do
    if [[ ${words[$i]} =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then env_assignment_plain "${words[$i]}" || plain=0
    elif ! shell_keyword "${words[$i]}"; then break; fi
    i=$((i + 1))
  done
  [ "$i" -lt "${#words[@]}" ] || return 0
  name=${words[$i]##*/}; name=${name%.exe}
  if wrapper_command "$name"; then wrapped_commit "${words[@]:$((i + 1))}"; return 0; fi
  if [ "$name" != git ]; then nested_git_commit "${words[@]:$((i + 1))}"; return 0; fi
  i=$((i + 1))
  while [ "$i" -lt "${#words[@]}" ] && [[ ${words[$i]} == -* ]]; do git_global_option; done
  commit_subcommand "${words[$i]:-}" || return 0
  NORMA_SEG_COMMIT=1; [ "$plain" = 1 ] || NORMA_SEG_PLAIN=0
  [ "$NORMA_SEG_VIA_ALIAS" = 0 ] || { NORMA_SEG_PLAIN=0; return 0; }
  commit_options_plain "${words[@]:$((i + 1))}" || NORMA_SEG_PLAIN=0
}

# shell_keyword WORD: succeeds for the words that open a command inside a compound command (then, do, {, ! ...).
shell_keyword() {
  case $1 in if | then | else | elif | while | until | do | '{' | '}' | '!') return 0 ;; esac
  return 1
}

# nested_git_commit WORD...: any other command (timeout 30 git commit, sudo git commit, xargs git commit) that
# holds a git word followed by a commit is a commit that is never plain.
nested_git_commit() {
  local words=("$@") j name
  for j in "${!words[@]}"; do
    name=${words[$j]##*/}; name=${name%.exe}
    [ "$name" = git ] || continue
    commit_segment "${words[@]:$j}"
    [ "$NORMA_SEG_COMMIT" = 0 ] || { NORMA_SEG_PLAIN=0; return 0; }
  done
  NORMA_SEG_COMMIT=0; NORMA_SEG_PLAIN=1; NORMA_SEG_REPO=''
}

# env_assignment_plain NAME=VALUE: fails for the variables that move git to another index, tree or repository.
env_assignment_plain() {
  case ${1%%=*} in GIT_DIR | GIT_WORK_TREE | GIT_INDEX_FILE | GIT_NAMESPACE | GIT_OBJECT_DIRECTORY) return 1 ;; esac
  return 0
}

# wrapper_command NAME: succeeds for a command that runs another command line (the commit inside is not checked).
wrapper_command() {
  case $1 in
    command | env | exec | time | nice | nohup | eval | bash | sh | zsh | dash | cmd | pwsh | powershell | Invoke-E[x]pression | ie[x] | Start-Process) return 0 ;;
  esac
  return 1
}

# wrapped_commit WORD...: a wrapper whose words hold a git commit is a commit that is never plain.
wrapped_commit() {
  local text="$*" re='(^|[[:space:]/\])git(\.exe)?([[:space:]]+(-[Cc][[:space:]]+[^[:space:]]+|-[^[:space:]]+))*[[:space:]]+commit([[:space:]]|$)'
  [[ $text =~ $re ]] || return 0
  NORMA_SEG_COMMIT=1; NORMA_SEG_PLAIN=0
}

# commit_options_plain OPTION...: fails when the commit takes more than the index.
commit_options_plain() {
  local opt skip=0
  for opt in "$@"; do
    if [ "$skip" = 1 ]; then skip=0; continue; fi
    case $opt in
      --) return 1 ;;
      --*) long_option_widens "$opt" && return 1; long_option_takes_value "$opt" && skip=1 ;;
      -?*) short_cluster "$opt" || return 1; skip=$NORMA_TAKES_NEXT ;;
      *) return 1 ;;
    esac
  done
  return 0
}

# long_option_widens --name[=value]: succeeds when git reads it as an option that takes more than the index.
# git accepts any unique prefix of a long option, so --pathspec-fro, --patc and --onl count as the full option.
long_option_widens() {
  local name=${1%%=*} full
  [ "${#name}" -gt 2 ] || return 1
  for full in --all --include --only --interactive --patch --pathspec-from-file; do
    case $full in "$name"*) return 0 ;; esac
  done
  return 1
}

# long_option_takes_value --name: succeeds for the options that read the next word as their value.
long_option_takes_value() {
  case $1 in
    --message | --file | --author | --date | --reuse-message | --reedit-message | --fixup | --squash | --template | --cleanup | --trailer) return 0 ;;
  esac
  return 1
}

# short_cluster -abc: fails for -a -i -o -p; sets NORMA_TAKES_NEXT when the cluster ends with an option that takes a value.
short_cluster() {
  local cluster=$1 i=1 ch
  NORMA_TAKES_NEXT=0
  while [ "$i" -lt "${#cluster}" ]; do
    ch=${cluster:i:1}
    case $ch in
      a | i | o | p) return 1 ;;
      S | u) return 0 ;;
      m | F | C | c | t) if [ "$i" -eq $((${#cluster} - 1)) ]; then NORMA_TAKES_NEXT=1; fi; return 0 ;;
    esac
    i=$((i + 1))
  done
  return 0
}

# commit_form COMMAND: sets NORMA_IS_COMMIT, NORMA_IS_PLAIN and NORMA_REPO_PATH (each 0 or 1, or a path).
commit_form() {
  local tok current=() segments=0
  NORMA_IS_COMMIT=0; NORMA_IS_PLAIN=0; NORMA_REPO_PATH=''
  case $1 in *commit* | *git*) ;; *) return 0 ;; esac
  shell_tokens "$1"
  NORMA_SEGMENTS=()
  for tok in "${NORMA_TOK[@]}" "$NORMA_SEP"; do
    if [ "$tok" != "$NORMA_SEP" ]; then current+=("$tok"); continue; fi
    [ "${#current[@]}" -gt 0 ] || continue
    NORMA_SEGMENTS+=("$(printf '%s\x1f' "${current[@]}")")
    current=()
  done
  analyse_segments
}

analyse_segments() {
  local raw words w
  for raw in "${NORMA_SEGMENTS[@]}"; do
    words=()
    while IFS= read -r -d $'\x1f' w; do words+=("$w"); done < <(printf '%s' "$raw")
    drop_redirections "${words[@]}"
    commit_segment "${NORMA_WORDS[@]}"
    [ "$NORMA_SEG_COMMIT" = 1 ] || continue
    NORMA_IS_COMMIT=1; NORMA_REPO_PATH=$NORMA_SEG_REPO
    if [ "${#NORMA_SEGMENTS[@]}" -eq 1 ] && [ "$NORMA_SEG_PLAIN" = 1 ]; then NORMA_IS_PLAIN=1; else NORMA_IS_PLAIN=0; fi
  done
}
