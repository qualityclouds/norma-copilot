#!/usr/bin/env bats
# Unit tests of merge_answers (output.sh) with tests/cases/answers-merge.json.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  # shellcheck source=../../scripts/lib/output.sh
  . "$ROOT/scripts/lib/output.sh"
}

@test "merge_answers prints the progress lines first and one final object" {
  local row files=() i n got want_final want_progress
  while IFS= read -r row; do
    files=()
    n=$(jq '.answers | length' <<< "$row")
    for ((i = 0; i < n; i++)); do
      jq -r ".answers[$i][]" <<< "$row" > "$BATS_TEST_TMPDIR/answer$i"
      files+=("$BATS_TEST_TMPDIR/answer$i")
    done
    got=$(merge_answers "${files[@]}")
    want_final=$(jq -r .final <<< "$row")
    want_progress=$(jq -r '.progress[]' <<< "$row")
    [ "$(tail -n 1 <<< "$got")" = "$want_final" ]
    [ "$(grep -c '^{"type":"progress"' <<< "$got" || true)" = "$(jq '.progress | length' <<< "$row")" ]
    if [ -n "$want_progress" ]; then [ "$(head -n 1 <<< "$got")" = "$(head -n 1 <<< "$want_progress")" ]; fi
  done < <(jq -c '.[]' "$ROOT/tests/cases/answers-merge.json")
}

@test "format_deny and format_block escape the reason" {
  [ "$(format_deny 'a "b"')" = '{"permissionDecision":"deny","permissionDecisionReason":"a \"b\""}' ]
  [ "$(format_block 'x')" = '{"decision":"block","reason":"x"}' ]
}
