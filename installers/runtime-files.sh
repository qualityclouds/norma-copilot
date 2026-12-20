#!/usr/bin/env bash
# Prints the files of the plugin that the managed install copies to the machine, one path for each line, relative to the
# repository root. The MSI and the PKG both read this list, so the two installers carry the same runtime.
# The list comes from git: every tracked file of scripts, plus config/norma.json, plugin.json and LICENSE.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

cd "$ROOT"
{ git ls-files scripts; printf '%s\n' config/norma.json plugin.json LICENSE; } | LC_ALL=C sort
