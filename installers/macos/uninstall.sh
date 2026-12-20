#!/usr/bin/env bash
# Removes the managed install of Norma for GitHub Copilot from this Mac. Run it as root:
#   sudo "/Library/Application Support/Norma/copilot/uninstall.sh"
# The policy hook file goes first: with the file gone the Copilot runtime stops running the hooks of the install folder,
# and the plugin hooks run again. Then the runtime goes, and the package receipt is forgotten.
set -euo pipefail

# NORMA_PKG_TEST_ROOT is a prefix for tests only; it is empty on a real Mac.
PREFIX=${NORMA_PKG_TEST_ROOT:-}
PKG_ID=com.qualityclouds.norma.copilot
POLICY_DIR="$PREFIX/etc/github-copilot/policy.d"
RUNTIME="$PREFIX/Library/Application Support/Norma/copilot"

if [ -z "$PREFIX" ] && [ "$(id -u)" -ne 0 ]; then
  echo "uninstall.sh: run it as root (sudo)" >&2
  exit 1
fi

rm -f "$POLICY_DIR/norma.json"
rm -rf "$RUNTIME"
rmdir "$POLICY_DIR" "$PREFIX/etc/github-copilot" "$PREFIX/Library/Application Support/Norma" 2> /dev/null || true
if [ -z "$PREFIX" ] || [ -n "${NORMA_PKGUTIL:-}" ]; then
  "${NORMA_PKGUTIL:-pkgutil}" --forget "$PKG_ID" > /dev/null 2>&1 || true
fi
echo "Norma managed install removed"
