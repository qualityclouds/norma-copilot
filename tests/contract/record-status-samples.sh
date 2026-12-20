#!/usr/bin/env bash
# Records the answers of GET /api/v1/plugin/copilot/status (QSA-2918) as samples for the stub of the tests.
# The answer body is made by the real response model and the real messages of a qai-orchestrator checkout (feature/QSA-2918
# or later), so the shape is the one the server sends: null, not a missing key, for a field that has no value.
# Usage: tests/contract/record-status-samples.sh PATH_TO_QAI_ORCHESTRATOR   (run it again when the contract changes)
set -eu

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVER=${1:?usage: record-status-samples.sh PATH_TO_QAI_ORCHESTRATOR}
PYTHON=python3
command -v python3 > /dev/null 2>&1 && python3 -c 'import sys' > /dev/null 2>&1 || PYTHON=python

PYTHONPATH="$SERVER" "$PYTHON" -c '
import sys
from datetime import datetime, timezone
from orchestrator.src.domain.copilot_hooks import hook_messages
from orchestrator.src.domain.copilot_hooks.copilot_status import (
    AccountView, CopilotStatus, LastLiveCheckView, OrganisationView, RepositoryStatus)
from orchestrator.src.infrastructure.controllers.responses.copilot_status_response import CopilotStatusResponse

out = sys.argv[1]
account = AccountView(user_id="user-0001", username="dev@example.com")
organisation = OrganisationView(id="org-0001", name="Acme")
checked = LastLiveCheckView(checked_at=datetime(2026, 12, 14, 14, 2, 11, tzinfo=timezone.utc))
samples = {
    "linked": CopilotStatus(account, organisation, RepositoryStatus("linked", id="7", name="demo", url="https://github.com/acme/demo"), checked),
    "not-in-norma": CopilotStatus(account, organisation, RepositoryStatus("not_in_norma", message=hook_messages.NOT_IN_NORMA), None),
    "no-remote": CopilotStatus(account, organisation, RepositoryStatus("no_remote", message=hook_messages.NO_GIT_REMOTE), None),
}
for name, status in samples.items():
    with open("%s/%s.json" % (out, name), "w", encoding="utf-8", newline="\n") as handle:
        handle.write(CopilotStatusResponse.from_status(status).model_dump_json())
' "$ROOT/tests/contract/status-response-samples"
