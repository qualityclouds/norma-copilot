#!/usr/bin/env bash
# Builds the PKG of the managed install on macOS. Usage: build-pkg.sh VERSION OUT_PKG [SIGNING_IDENTITY]
# With a signing identity (a Developer ID Installer certificate) the package is signed with productsign.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERSION=${1:?usage: build-pkg.sh VERSION OUT_PKG [SIGNING_IDENTITY]}
OUT_PKG=${2:?usage: build-pkg.sh VERSION OUT_PKG [SIGNING_IDENTITY]}
IDENTITY=${3:-}
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

bash "$HERE/stage-payload.sh" "$WORK/payload"
pkgbuild --root "$WORK/payload" --scripts "$HERE/scripts" --identifier com.qualityclouds.norma.copilot \
  --version "$VERSION" --install-location / --ownership recommended "$WORK/unsigned.pkg"
if [ -n "$IDENTITY" ]; then
  productsign --sign "$IDENTITY" "$WORK/unsigned.pkg" "$OUT_PKG"
else
  cp "$WORK/unsigned.pkg" "$OUT_PKG"
fi
echo "built $OUT_PKG"
