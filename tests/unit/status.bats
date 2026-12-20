#!/usr/bin/env bats
# Unit tests of handle_status (hook_events.sh) with the credential, the repository and the server line replaced.
# The integration tests in tests/integration/status.bats run the real script against the stub.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  # shellcheck source=../../scripts/lib/hook_events.sh
  . "$ROOT/scripts/lib/hook_events.sh"
  # shellcheck source=../../scripts/lib/managed_policy.sh
  . "$ROOT/scripts/lib/managed_policy.sh"
  trusted_policy_file() { return 1; }
  NORMA_VERSION=1.2.3 NORMA_ISSUER=https://id.example.test/realms/t NORMA_CWD=/work/demo NORMA_REMOTE=''
  CREDENTIAL=''
  read_credential() { printf '%s' "$CREDENTIAL"; }
  read_when_unchecked() { printf 'allow'; }
  status_server_line() { printf 'Norma server: SERVER-LINE %s' "${1:-}"; }
  repository() { NORMA_REMOTE=$REMOTE_FOR_TEST; [ -n "$REMOTE_FOR_TEST" ]; }
}

@test "status without a credential says not logged in" {
  REMOTE_FOR_TEST=https://github.com/acme/demo.git
  run handle_status
  [ "$status" -eq 0 ]
  [[ $output == *'Norma plugin version: 1.2.3'* ]]
  [[ $output == *'Norma login: not logged in (https://id.example.test/realms/t)'* ]]
  [[ $output == *'Repository remote: https://github.com/acme/demo.git'* ]]
  [[ $output == *'When Norma cannot check: allow'* ]]
  [[ $output == *'Norma server: SERVER-LINE'* ]]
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
  [[ $output == *'Repository remote: none'* ]]
}

@test "status never prints the credential" {
  CREDENTIAL='access=SECRET-ACCESS;refresh=SECRET-REFRESH;exp=1'
  REMOTE_FOR_TEST=''
  run handle_status
  [[ $output != *SECRET* ]]
}

@test "status gives the remote to the server line, and nothing when there is no remote" {
  REMOTE_FOR_TEST=https://github.com/acme/demo.git
  run handle_status
  [[ $output == *'Norma server: SERVER-LINE https://github.com/acme/demo.git'* ]]
  REMOTE_FOR_TEST=''
  run handle_status
  [[ $output != *'SERVER-LINE https'* ]]
}
