#!/usr/bin/env bash
# Records the answers of the real GET /api/v1/plugin/copilot/status endpoint (QSA-2918) as samples for the stub of the tests.
# The script calls the endpoint over HTTP, so a sample is the body that the server sends, byte for byte.
# It needs a running qai-orchestrator, the token of a Norma account in NORMA_STATUS_TOKEN, and the remote of a repository
# that the organization of the account imported (it gives the "linked" sample).
# "not-in-norma" is asked with a remote that no organization imported, "no-remote" with an empty remote_url.
# Usage: NORMA_STATUS_TOKEN=... tests/contract/record-status-samples.sh API_BASE LINKED_REMOTE
#   (run it again when the contract changes; the stub and the tests expect the account and repository of the samples)
set -eu

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
API_BASE=${1:?usage: record-status-samples.sh API_BASE LINKED_REMOTE}
LINKED_REMOTE=${2:?usage: record-status-samples.sh API_BASE LINKED_REMOTE}
: "${NORMA_STATUS_TOKEN:?NORMA_STATUS_TOKEN is not set}"
OUT="$ROOT/tests/contract/status-response-samples"
NOT_IMPORTED_REMOTE='https://github.com/norma-samples/not-imported.git'

# record NAME REMOTE: asks the endpoint and writes the body, unchanged, to NAME.json. Any status but 200 stops the run.
record() {
  local code
  code=$(curl -sS -o "$OUT/$1.json.tmp" -w '%{http_code}' -G "${API_BASE%/}/api/v1/plugin/copilot/status" \
    -H "Authorization: Bearer $NORMA_STATUS_TOKEN" --data-urlencode "remote_url=$2")
  if [ "$code" != 200 ]; then
    rm -f "$OUT/$1.json.tmp"
    echo "record-status-samples: the status endpoint answered $code for $1" >&2
    exit 1
  fi
  mv -f "$OUT/$1.json.tmp" "$OUT/$1.json"
}

record linked "$LINKED_REMOTE"
record not-in-norma "$NOT_IMPORTED_REMOTE"
record no-remote ''
