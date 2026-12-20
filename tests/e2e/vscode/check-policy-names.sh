#!/usr/bin/env bash
# Checks that the VS Code setting and policy names that docs/managed-deployment.md tells an administrator to set exist in
# the current VS Code. A name that VS Code does not know is ignored without a message, so a wrong name in the doc would
# leave a machine unprotected. Usage: check-policy-names.sh [VS_CODE_APP_FOLDER]
# Without an argument the script downloads the current stable portable VS Code (a zip on Windows, a tar.gz on Linux) into a
# new empty folder, so it never reads an installed or an old VS Code, and removes the folder at the end. With an argument it
# reads that folder (the one that holds resources/app/out, or the versioned folder that holds it).
# A name is accepted when it is a policy of the shipped ADMX template (policies/VSCode.admx, the list of policies of
# `code --export-policy-data`) or a word of the code of VS Code. `code --export-policy-data` itself writes nothing on a
# built VS Code (the command returns early when the product is built), so the ADMX is the exported policy list.
set -eu

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
DOC="$ROOT/docs/managed-deployment.md"
WORK=""

cleanup() { [ -z "$WORK" ] || rm -rf "$WORK"; }
trap cleanup EXIT

# The names are the words of the doc inside backticks on a line that starts with "- Name:".
names() { sed -n 's/^- Name: `\([A-Za-z.]*\)`.*/\1/p' "$DOC"; }

# Downloads into the new empty folder $WORK/vscode, which the caller made (WORK must be set in the shell that cleans up).
download_vscode() {
  local target="$WORK/vscode" url
  mkdir "$target"
  case "$(uname -s)" in
    Linux*)
      url="https://update.code.visualstudio.com/latest/linux-x64/stable"
      curl -fsSL --retry 3 -o "$WORK/vscode.archive" "$url"
      tar -xzf "$WORK/vscode.archive" -C "$target" --strip-components=1
      ;;
    *)
      url="https://update.code.visualstudio.com/latest/win32-x64-archive/stable"
      curl -fsSL --retry 3 -o "$WORK/vscode.archive" "$url"
      unzip -q "$WORK/vscode.archive" -d "$target"
      ;;
  esac
}

# The folder that holds resources/app/out: the given one, or its newest versioned subfolder (Windows zip, user install).
app_folder() {
  local base="$1" nested
  [ ! -d "$base/resources/app/out" ] || { printf '%s' "$base"; return; }
  nested=$(ls -dt "$base"/*/resources/app/out 2> /dev/null | head -n 1)
  [ -z "$nested" ] || dirname "$(dirname "$(dirname "$nested")")"
}

known() {
  local app="$1" name="$2" admx
  admx=$(find "$app/.." "$app" -maxdepth 2 -path '*policies/VSCode.admx' 2> /dev/null | head -n 1)
  if [ -n "$admx" ] && grep -qF "policy name=\"$name\"" "$admx"; then return 0; fi
  grep -rqF --include='*.js' -- "$name" "$app/resources/app/out"
}

main() {
  local base app missing=0 name
  if [ -n "${1:-}" ]; then
    base="$1"
  else
    WORK=$(mktemp -d)
    download_vscode
    base="$WORK/vscode"
  fi
  app=$(app_folder "$base")
  if [ -z "$app" ]; then echo "check-policy-names: no resources/app/out under $base" >&2; exit 1; fi
  [ -n "$(names)" ] || { echo "check-policy-names: the doc lists no name"; exit 1; }
  while IFS= read -r name; do
    if known "$app" "$name"; then echo "found: $name"; else echo "MISSING: $name"; missing=1; fi
  done < <(names)
  exit "$missing"
}

main "$@"
