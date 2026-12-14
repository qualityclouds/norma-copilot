#!/usr/bin/env bats
# Unit tests of file_selection.sh: the F-68 name rules and the batches (tests/cases/batches.json).

setup() {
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
