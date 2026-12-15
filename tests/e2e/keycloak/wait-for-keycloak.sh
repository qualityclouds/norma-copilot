#!/usr/bin/env bash
# Waits until the realm of the test Keycloak answers. Usage: wait-for-keycloak.sh [BASE_URL] [SECONDS] (BASE_URL defaults to keycloak-url.sh)
set -eu

base=${1:-$(bash "$(dirname "${BASH_SOURCE[0]}")/keycloak-url.sh")}
limit=${2:-180}
waited=0
until curl -sf --max-time 3 "$base/realms/norma-plugin-test/.well-known/openid-configuration" > /dev/null; do
  [ "$waited" -lt "$limit" ] || { echo "wait-for-keycloak: no answer from $base after $limit s" >&2; exit 1; }
  sleep 2
  waited=$((waited + 2))
done
