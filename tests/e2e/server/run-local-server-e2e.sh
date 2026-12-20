#!/usr/bin/env bash
# Local E2E of the plugin against the real server (QSA-2927): starts the API of the QSA-2918 stack and the test Keycloak of
# QSA-2921, runs a command with their addresses in the environment, and removes both stacks with their volumes.
# Usage: NORMA_SERVER_STACK_DIR=<qai-orchestrator checkout with QSA-2918> run-local-server-e2e.sh [command [args...]]
# The command sees NORMA_API_BASE (the API), NORMA_E2E_KEYCLOAK and NORMA_ISSUER. Without a command the script prints them
# and stops at once after the start check (a smoke run of the stacks).
# Both stacks use project names that start with qsa-2927- and image tags with the suffix qsa-2927, so they never touch
# another stack on the machine.
set -eu

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KEYCLOAK_COMPOSE="$HERE/../keycloak/compose.yml"
SERVER_PROJECT=qsa-2927-server
KEYCLOAK_PROJECT=qsa-2927-keycloak
: "${NORMA_SERVER_STACK_DIR:?set NORMA_SERVER_STACK_DIR to the qai-orchestrator checkout that has the plugin API (QSA-2918)}"
SERVER_COMPOSE="$NORMA_SERVER_STACK_DIR/docker-compose.test.yml"
[ -f "$SERVER_COMPOSE" ] || { echo "run-local-server-e2e: $SERVER_COMPOSE does not exist" >&2; exit 1; }

export TEST_IMAGE_TAG=qsa-2927
export ORCHESTRATOR_E2E_TEST_API_PORT="${ORCHESTRATOR_E2E_TEST_API_PORT:-18927}"
# The stack publishes its database on a fixed host port by default (5437), which another stack may hold.
export ORCHESTRATOR_TEST_DB_PORT="${ORCHESTRATOR_TEST_DB_PORT:-15927}"

server() { docker compose -p "$SERVER_PROJECT" -f "$SERVER_COMPOSE" -f "$HERE/compose.override.yml" "$@"; }
keycloak() { docker compose -p "$KEYCLOAK_PROJECT" -f "$KEYCLOAK_COMPOSE" "$@"; }

stop_stacks() {
  server down -v --remove-orphans > /dev/null 2>&1 || true
  keycloak down -v --remove-orphans > /dev/null 2>&1 || true
}
trap stop_stacks EXIT

start_stacks() {
  server up -d --build --wait orchestrator-e2e-api-test
  keycloak up -d
  local mapped
  mapped=$(keycloak port keycloak 8080)
  NORMA_E2E_KEYCLOAK="http://127.0.0.1:${mapped##*:}"
  export NORMA_E2E_KEYCLOAK
  bash "$HERE/../keycloak/wait-for-keycloak.sh" "$NORMA_E2E_KEYCLOAK"
  export NORMA_API_BASE="http://127.0.0.1:$ORCHESTRATOR_E2E_TEST_API_PORT"
  export NORMA_ISSUER="$NORMA_E2E_KEYCLOAK/realms/norma-plugin-test"
}

main() {
  start_stacks
  echo "NORMA_API_BASE=$NORMA_API_BASE"
  echo "NORMA_E2E_KEYCLOAK=$NORMA_E2E_KEYCLOAK"
  echo "NORMA_ISSUER=$NORMA_ISSUER"
  [ "$#" -eq 0 ] || "$@"
}

main "$@"
