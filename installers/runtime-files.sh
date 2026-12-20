#!/usr/bin/env bash
# Prints the files of the plugin that the managed install copies to the machine, one path for each line, relative to the
# repository root. The MSI and the PKG both read this list, so the two installers carry the same runtime.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

cd "$ROOT"
printf '%s\n' plugin.json config/norma.json scripts/norma-hook.ps1 scripts/norma-hook.sh
find scripts/lib -type f \( -name '*.ps1' -o -name '*.sh' \) | LC_ALL=C sort
