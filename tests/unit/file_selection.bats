#!/usr/bin/env bats
# Unit tests of file_selection.sh: the F-68 name rules and the batches (tests/cases/batches.json).

setup() {
  jq() { command jq -b "$@"; } # on Windows jq writes CRLF unless it runs in binary mode
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  NORMA_ROOT=$ROOT
  # shellcheck source=../../scripts/lib/file_selection.sh
  . "$ROOT/scripts/lib/file_selection.sh"
}

@test "excluded names follow the rules of excluded-files.txt" {
  for name in .env .env.local README.md notes.txt data.CSV docs/guide.rst; do excluded_name "$name"; done
  for name in requirements.txt requirements-dev.txt constraints.txt app.py logo.png; do ! excluded_name "$name"; done
}

@test "a file with a NUL byte is binary" {
  printf 'a\0b' > "$BATS_TEST_TMPDIR/bin"
  printf 'abc' > "$BATS_TEST_TMPDIR/txt"
  has_nul_byte "$BATS_TEST_TMPDIR/bin"
  ! has_nul_byte "$BATS_TEST_TMPDIR/txt"
}

@test "split_batches follows the shared cases" {
  local row sizes got want
  while IFS= read -r row; do
    SEND_PATH=(); SEND_SIZE=()
    while IFS= read -r size; do [ -n "$size" ] || continue; SEND_PATH+=("f"); SEND_SIZE+=("$size"); done < <(jq -r '.sizes[]' <<< "$row")
    split_batches
    got=''
    for batch in "${NORMA_BATCHES[@]+"${NORMA_BATCHES[@]}"}"; do set -- $batch; got="$got $#"; done
    want=$(jq -r '.batches | map(tostring) | join(" ")' <<< "$row")
    [ "${got# }" = "$want" ]
  done < <(jq -c '.[]' "$ROOT/tests/cases/batches.json")
}

@test "select_files keeps exactly the files that file-selection.json marks as sent" {
  local row repo i
  # shellcheck source=../../scripts/lib/git.sh
  . "$ROOT/scripts/lib/git.sh"
  NORMA_TMP="$BATS_TEST_TMPDIR/tmp"; mkdir -p "$NORMA_TMP"
  repo="$BATS_TEST_TMPDIR/repo"; git init -q "$repo"
  i=0
  while IFS= read -r row; do
    i=$((i + 1))
    path=$(jq -r .path <<< "$row")
    mkdir -p "$repo/$(dirname "$path")"
    jq -j .content <<< "$row" > "$repo/$path"
    FILE_PATH=("$path"); FILE_OLD=(''); FILE_MODE=("$(jq -r .mode <<< "$row")")
    select_files "$repo" disk
    got=0; [ "${#SEND_PATH[@]}" -eq 1 ] && got=1
    want=0; [ "$(jq -r .sent <<< "$row")" = true ] && want=1
    [ "$got" = "$want" ] || { echo "case $(jq -r .name <<< "$row")"; false; }
  done < <(jq -c '.[]' "$ROOT/tests/cases/file-selection.json")
}

@test "select_files in disk mode skips a tracked file that is a link to a file outside the repository" {
  local repo="$BATS_TEST_TMPDIR/repo"
  # shellcheck source=../../scripts/lib/git.sh
  . "$ROOT/scripts/lib/git.sh"
  NORMA_TMP="$BATS_TEST_TMPDIR/tmp"; mkdir -p "$NORMA_TMP"
  git init -q "$repo"
  printf 'secret' > "$BATS_TEST_TMPDIR/outside.txt"
  ln -s "$BATS_TEST_TMPDIR/outside.txt" "$repo/app.py"
  [ -L "$repo/app.py" ] || skip "this system cannot create symbolic links"
  FILE_PATH=("app.py"); FILE_OLD=(''); FILE_MODE=("100644")
  select_files "$repo" disk
  [ "${#SEND_PATH[@]}" -eq 0 ]
}

@test "select_files cuts a 3 MB file at 1 MB + 1 byte, from the disk and from the index, and still reads the small file" {
  local repo="$BATS_TEST_TMPDIR/repo"
  # shellcheck source=../../scripts/lib/git.sh
  . "$ROOT/scripts/lib/git.sh"
  NORMA_TMP="$BATS_TEST_TMPDIR/tmp"; mkdir -p "$NORMA_TMP"
  git init -q "$repo"
  head -c 3145728 /dev/zero | tr '\0' 'a' > "$repo/big.py"
  printf 'print(1)' > "$repo/small.py"
  git -C "$repo" add big.py small.py
  FILE_PATH=("big.py" "small.py"); FILE_OLD=('' ''); FILE_MODE=("100644" "100644")
  for source in disk index; do
    select_files "$repo" "$source"
    [ "${#SEND_PATH[@]}" -eq 2 ]
    [ "${SEND_SIZE[0]}" -eq 1048577 ]
    [ "${SEND_SIZE[1]}" -eq 8 ]
  done
}
