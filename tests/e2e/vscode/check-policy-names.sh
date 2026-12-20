#!/usr/bin/env bash
# Checks that the VS Code setting and policy names that docs/managed-deployment.md tells an administrator to set exist in
# an installed VS Code. A name that VS Code does not know is ignored without a message, so a wrong name in the doc would
# leave a machine unprotected. Usage: check-policy-names.sh [VS_CODE_APP_FOLDER]
# The folder is the one that holds resources/app (default: found from the code command). Without VS Code it prints a
# message and exits 0 (the check is manual: it needs the product).
set -eu

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
DOC="$ROOT/docs/managed-deployment.md"

find_app() {
  [ -z "${1:-}" ] || { printf '%s' "$1"; return; }
  local bin
  bin=$(command -v code) || return 0
  local base resources
  base=$(dirname "$(dirname "$(readlink -f "$bin")")")
  # A VS Code with a versioned folder (Windows user install, after an update) keeps resources/app in a subfolder.
  # The newest one is the one that runs after the update.
  resources=$(ls -dt "$base"/*/resources/app/out 2> /dev/null | head -n 1)
  if [ -n "$resources" ]; then dirname "$(dirname "$(dirname "$resources")")"; else printf '%s' "$base"; fi
}

# The names are the words of the doc inside backticks on a line that starts with "- Name:".
names() { sed -n 's/^- Name: `\([A-Za-z.]*\)`.*/\1/p' "$DOC"; }

main() {
  local app missing=0 name
  app=$(find_app "${1:-}")
  if [ -z "$app" ] || [ ! -d "$app/resources/app/out" ]; then echo "check-policy-names: no VS Code found, nothing to check"; exit 0; fi
  [ -n "$(names)" ] || { echo "check-policy-names: the doc lists no name"; exit 1; }
  while IFS= read -r name; do
    if grep -rqF --include='*.js' -- "$name" "$app/resources/app/out"; then echo "found: $name"; else echo "MISSING: $name"; missing=1; fi
  done < <(names)
  exit "$missing"
}

main "$@"
