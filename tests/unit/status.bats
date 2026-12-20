#!/usr/bin/env bats
# Unit tests of handle_status (hook_events.sh) with the credential, the repository and the server answer replaced.
# The integration tests in tests/integration/status.bats run the real script against the stub.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  # shellcheck source=../../scripts/lib/hook_events.sh
  . "$ROOT/scripts/lib/hook_events.sh"
  NORMA_VERSION=1.2.3 NORMA_ISSUER=https://id.example.test/realms/t NORMA_CWD=/work/demo NORMA_REMOTE=''
  CREDENTIAL=''
  read_credential() { printf '%s' "$CREDENTIAL"; }
  read_when_unchecked() { printf 'allow'; }
  status_fetch() { FETCHED_REMOTE=${1:-}; NORMA_STATUS_STATE=unavailable; NORMA_STATUS_BODY=''; NORMA_STATUS_RETRY=''; }
  status_server_lines() { printf 'Norma server: SERVER-LINE %s\n' "$1"; }
  last_check_line() { printf 'Last live check on this machine: LAST-LINE %s\n' "$1"; }
  repository() { NORMA_REMOTE=$REMOTE_FOR_TEST; [ -n "$REMOTE_FOR_TEST" ]; }
}

@test "status without a credential says not logged in" {
  REMOTE_FOR_TEST=https://github.com/acme/demo.git
  run handle_status
  [ "$status" -eq 0 ]
  [[ $output == *'Norma plugin version: 1.2.3'* ]]
  [[ $output == *'Norma login: not logged in (https://id.example.test/realms/t)'* ]]
  [[ $output == *'Repository of this folder: https://github.com/acme/demo.git'* ]]
  [[ $output == *'When Norma cannot check: allow'* ]]
  [[ $output == *'Norma server: SERVER-LINE unavailable'* ]]
}

@test "status with a credential says logged in" {
  CREDENTIAL='access=a;refresh=r;exp=1'
  REMOTE_FOR_TEST=https://github.com/acme/demo.git
  run handle_status
  [[ $output == *'Norma login: logged in (https://id.example.test/realms/t)'* ]]
}

@test "status prints none when the folder has no repository or no remote" {
  REMOTE_FOR_TEST=''
  run handle_status
  [[ $output == *'Repository of this folder: none. Norma checks only git repositories with a remote. Files are not checked.'* ]]
}

@test "status never prints the credential" {
  CREDENTIAL='access=SECRET-ACCESS;refresh=SECRET-REFRESH;exp=1'
  REMOTE_FOR_TEST=''
  run handle_status
  [[ $output != *SECRET* ]]
}

@test "status gives the remote to the server, and nothing when there is no remote" {
  REMOTE_FOR_TEST=https://github.com/acme/demo.git
  handle_status > /dev/null
  [ "$FETCHED_REMOTE" = https://github.com/acme/demo.git ]
  REMOTE_FOR_TEST=''
  handle_status > /dev/null
  [ -z "$FETCHED_REMOTE" ]
}
