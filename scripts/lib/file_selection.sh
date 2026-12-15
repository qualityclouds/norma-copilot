#!/usr/bin/env bash
# Which files go to Norma (F-68, F-69), and how they are grouped in batches (the limits of the server).

NORMA_BATCH_FILES=20
NORMA_BATCH_BYTES=65536
NORMA_PART_BYTES=1048577 # the server reads at most 1 MB + 1 byte of a part and answers "too large" for a bigger one

lowercase() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# The rules of excluded-files.txt in lower case, read once per hook call: a fork per rule and per file is slow with many files.
load_exclude_rules() {
  [ -n "${NORMA_EXCLUDE_RULES+x}" ] || NORMA_EXCLUDE_RULES=$(tr '[:upper:]' '[:lower:]' < "$NORMA_ROOT/scripts/excluded-files.txt")
}

# excluded_name PATH: true when the name is excluded (.env files, and the rules of excluded-files.txt; the last match wins).
excluded_name() {
  local name rule excluded=1 pattern
  name=$(lowercase "${1##*/}")
  case $name in .env | .env.*) return 0 ;; esac
  load_exclude_rules
  while IFS= read -r rule || [ -n "$rule" ]; do
    rule=${rule%$'\r'}
    case $rule in '' | '#'*) continue ;; esac
    pattern=${rule#!}
    # shellcheck disable=SC2053
    if [[ $name == $pattern ]]; then
      if [[ $rule == '!'* ]]; then excluded=1; else excluded=0; fi
    fi
  done <<< "$NORMA_EXCLUDE_RULES"
  return $excluded
}

has_nul_byte() {
  local all kept
  all=$(head -c 8000 "$1" | wc -c)
  kept=$(head -c 8000 "$1" | tr -d '\000' | wc -c)
  [ "$all" -ne "$kept" ]
}

# copy_capped OUTFILE COMMAND...: writes at most NORMA_PART_BYTES of the output of COMMAND to OUTFILE.
# It fails when COMMAND fails, unless the cap stopped it (a command that gets SIGPIPE).
copy_capped() {
  local out=$1 status
  shift
  "$@" 2> /dev/null | head -c "$NORMA_PART_BYTES" > "$out"
  status=${PIPESTATUS[0]}
  [ "$status" -eq 0 ] || [ "$(wc -c < "$out")" -ge "$NORMA_PART_BYTES" ]
}

# select_files ROOT SOURCE: keeps the files of FILE_PATH that are sent and writes their content to temp files.
# SOURCE is index (staged content) or disk. Fills SEND_PATH, SEND_NEW, SEND_BASE and SEND_SIZE.
select_files() {
  local root=$1 source=$2 i mode path newfile basefile old
  SEND_PATH=(); SEND_NEW=(); SEND_BASE=(); SEND_SIZE=()
  for i in "${!FILE_PATH[@]}"; do
    path=${FILE_PATH[$i]}; old=${FILE_OLD[$i]}; mode=${FILE_MODE[$i]}
    [ -n "$mode" ] || mode=$(tracked_mode "$root" "$path")
    case $mode in 100644 | 100755 | '') ;; *) continue ;; esac
    ! excluded_name "$path" || continue
    newfile=$NORMA_TMP/new.$i
    if [ "$source" = index ]; then copy_capped "$newfile" run_git "$root" cat-file blob ":$path" || continue
    else
      [ ! -L "$root/$path" ] || continue # a link on disk can point to a file outside the repository
      copy_capped "$newfile" cat "$root/$path" || continue
    fi
    ! has_nul_byte "$newfile" || continue
    basefile=$NORMA_TMP/base.$i
    copy_capped "$basefile" run_git "$root" cat-file blob "HEAD:${old:-$path}" || basefile=''
    SEND_PATH+=("$path"); SEND_NEW+=("$newfile"); SEND_BASE+=("$basefile"); SEND_SIZE+=("$(wc -c < "$newfile" | tr -d ' ')")
  done
}

# split_batches: fills NORMA_BATCHES with strings of indexes of SEND_*, at most 20 files and 64 KB (a bigger file goes alone).
split_batches() {
  local i size current='' count=0 total=0
  NORMA_BATCHES=()
  for i in "${!SEND_PATH[@]}"; do
    size=${SEND_SIZE[$i]}
    if [ "$size" -gt "$NORMA_BATCH_BYTES" ]; then
      [ -z "$current" ] || NORMA_BATCHES+=("$current")
      NORMA_BATCHES+=("$i"); current=''; count=0; total=0
      continue
    fi
    if [ "$count" -ge "$NORMA_BATCH_FILES" ] || { [ "$count" -gt 0 ] && [ $((total + size)) -gt "$NORMA_BATCH_BYTES" ]; }; then
      NORMA_BATCHES+=("$current"); current=''; count=0; total=0
    fi
    current="${current:+$current }$i"; count=$((count + 1)); total=$((total + size))
  done
  [ -z "$current" ] || NORMA_BATCHES+=("$current")
}
