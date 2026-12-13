#!/usr/bin/env bash
# Decides the ci-ok status check from the results of the jobs it needs.
# Input (environment): NEEDS_JSON = the "needs" context of the job as JSON,
#                      SKIP_PLUGIN_GATES = "true" when the release skips the plugin-gates job.
# Every job must be "success". Only the plugin-gates job may be "skipped", and only when
# SKIP_PLUGIN_GATES is "true" (the admin override of the release, see release.yml).
set -eu

die() {
  echo "ci-ok: $1" >&2
  exit 1
}

allowed_result() {
  local job="$1" result="$2"
  [ "$result" = "success" ] && return 0
  [ "$job" = "plugin-gates" ] && [ "$result" = "skipped" ] && [ "${SKIP_PLUGIN_GATES:-}" = "true" ]
}

main() {
  [ -n "${NEEDS_JSON:-}" ] || die "NEEDS_JSON is not set"
  local failed=0 job result
  while IFS=$'\t' read -r job result; do
    result="${result%$'\r'}"
    echo "job $job: $result"
    allowed_result "$job" "$result" || { echo "a job ended with: $result ($job)"; failed=1; }
  done < <(jq -r 'to_entries[] | [.key, .value.result] | @tsv' <<< "$NEEDS_JSON")
  [ "$failed" -eq 0 ] || exit 1
}

main "$@"
