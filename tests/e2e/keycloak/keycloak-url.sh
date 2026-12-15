#!/usr/bin/env bash
# Prints the base URL of the test Keycloak: NORMA_E2E_KEYCLOAK when it is set, else the free host port that Docker
# gave to the compose project qsa-2921-keycloak. Prints nothing and exits 1 when Keycloak is not running.
set -eu

if [ -n "${NORMA_E2E_KEYCLOAK:-}" ]; then printf '%s\n' "$NORMA_E2E_KEYCLOAK"; exit 0; fi
folder=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
mapped=$(docker compose -f "$folder/compose.yml" port keycloak 8080 2> /dev/null) || exit 1
printf 'http://127.0.0.1:%s\n' "${mapped##*:}"
