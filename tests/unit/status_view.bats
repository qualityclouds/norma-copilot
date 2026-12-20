#!/usr/bin/env bats
# Unit tests of status_view.sh (the server lines of the status command) with tests/cases/status-answers.json.
# Status.Tests.ps1 / StatusView.Tests.ps1 run the same cases on PowerShell, so both scripts print the same lines.

setup() {
  jq() { command jq -b "$@"; } # on Windows jq writes CRLF unless it runs in binary mode
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  for module in json norma_api status_view; do
    # shellcheck source=/dev/null
    . "$ROOT/scripts/lib/$module.sh"
  done
}

@test "status_server_lines prints the lines of every shared case" {
  local row state
  while IFS= read -r row; do
    state=$(jq -r '.state // empty' <<< "$row")
    [ -n "$state" ] || state=$(status_state "$(jq -r .code <<< "$row")")
    actual=$(status_server_lines "$state" "$(jq -r .body <<< "$row")" "$(jq -r .retry <<< "$row")")
    expected=$(jq -r '.lines[]' <<< "$row")
    [ "$actual" = "$expected" ] || { echo "case: $(jq -r .name <<< "$row")"; echo "got:"; echo "$actual"; echo "want:"; echo "$expected"; return 1; }
  done < <(jq -c '.[]' "$ROOT/tests/cases/status-answers.json")
}

@test "status_clean removes control and bidi characters and keeps other text" {
  [ "$(status_clean $'a\nb\tc\x1b[0m\x7f')" = 'abc[0m' ]
  [ "$(status_clean $'x\xe2\x80\xaey\xe2\x81\xa6z\xd8\x9c')" = xyz ]
  [ "$(status_clean 'Compañía 日本 😀')" = 'Compañía 日本 😀' ]
}

@test "status_state maps the HTTP code" {
  [ "$(status_state 200)" = ok ]
  [ "$(status_state 401)" = invalid ]
  [ "$(status_state 429)" = busy ]
  for code in 000 403 500 503; do [ "$(status_state "$code")" = unavailable ]; done
}
