#!/usr/bin/env bash
# Stages the files of the managed install for the PKG under a folder, with the layout of the target volume:
#   <OUT>/Library/Application Support/Norma/copilot/   the runtime (the list of installers/runtime-files.sh) and uninstall.sh
#   <OUT>/private/etc/github-copilot/policy.d/norma.json   the policy hook file (/etc is a link to private/etc on macOS)
# Usage: stage-payload.sh OUT
# The modes are set here (no group or world write); the ownership root:wheel is set by pkgbuild and by the postinstall script.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
OUT=${1:?usage: stage-payload.sh OUT}
RUNTIME="$OUT/Library/Application Support/Norma/copilot"
POLICY_DIR="$OUT/private/etc/github-copilot/policy.d"

[ ! -e "$OUT" ] || [ -z "$(ls -A "$OUT")" ] || { echo "stage-payload.sh: $OUT is not empty" >&2; exit 1; }
mkdir -p "$RUNTIME" "$POLICY_DIR"

while IFS= read -r file; do
  mkdir -p "$RUNTIME/$(dirname "$file")"
  cp "$ROOT/$file" "$RUNTIME/$file"
done < <("$ROOT/installers/runtime-files.sh")
cp "$HERE/uninstall.sh" "$RUNTIME/uninstall.sh"
bash "$ROOT/installers/policy/build-policy-file.sh" macos "$POLICY_DIR/norma.json"

find "$OUT" -type d -exec chmod 755 {} +
find "$OUT" -type f -exec chmod 644 {} +
find "$RUNTIME" -type f \( -name '*.sh' \) -exec chmod 755 {} +
