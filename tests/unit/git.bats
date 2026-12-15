#!/usr/bin/env bats
# Unit tests of run_with_limit in git.sh: the timeout path and the watchdog path (macOS has no timeout).

bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  # shellcheck source=../../scripts/lib/git.sh
  . "$ROOT/scripts/lib/git.sh"
}

# now_ms: the clock in milliseconds (date has no %N on macOS; perl is on every runner).
now_ms() { perl -MTime::HiRes=time -e 'printf "%d", time() * 1000'; }

# elapsed COMMAND...: runs it and prints the milliseconds it took.
elapsed() {
  local start end
  start=$(now_ms)
  "$@" > /dev/null 2>&1 || true
  end=$(now_ms)
  printf "%s" $((end - start))
}

@test "the watchdog stops a command that is too slow, far before its 30 seconds" {
  export NORMA_FORCE_WATCHDOG=1
  local took
  took=$(elapsed run_with_limit 1 sleep 30)
  [ "$took" -lt 3000 ]
  run -143 run_with_limit 1 sleep 30
}

@test "the watchdog passes the stdin to the command" {
  export NORMA_FORCE_WATCHDOG=1
  run run_with_limit 5 sh -c 'cat' <<< 'a.txt'
  [ "$status" -eq 0 ]
  [ "$output" = a.txt ]
}

@test "the watchdog keeps the exit code and the output of a fast command" {
  export NORMA_FORCE_WATCHDOG=1
  run run_with_limit 5 sh -c 'echo out; exit 7'
  [ "$status" -eq 7 ]
  [ "$output" = out ]
}

@test "the watchdog returns at once for a fast command: no wait for its timer" {
  export NORMA_FORCE_WATCHDOG=1
  [ "$(elapsed run_with_limit 20 true)" -lt 3000 ]
}

@test "with timeout the limit is the timeout of the system" {
  command -v timeout > /dev/null 2>&1 || skip "this system has no timeout"
  run -124 run_with_limit 1 sleep 30
}

@test "the credentials of an http remote are removed and the rest stays" {
  local row got failures=0
  while IFS= read -r row; do
    got=$(strip_remote_credentials "$(jq -r .remote <<< "$row")")
    [ "$got" = "$(jq -r .want <<< "$row")" ] || { echo "FAIL: $row -> $got"; failures=$((failures + 1)); }
  done < <(jq -c '.[]' "$ROOT/tests/cases/remote-urls.json")
  [ "$failures" -eq 0 ]
}
