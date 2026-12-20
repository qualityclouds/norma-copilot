#!/usr/bin/env bash
# Builds the PKG of the managed install on macOS. Usage: build-pkg.sh VERSION OUT_PKG [SIGNING_IDENTITY]
# pkgbuild makes the component package, productbuild wraps it in the product archive that MDM tools and the installer accept.
# With a signing identity (a Developer ID Installer certificate) productbuild signs the product archive.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERSION=${1:?usage: build-pkg.sh VERSION OUT_PKG [SIGNING_IDENTITY]}
OUT_PKG=${2:?usage: build-pkg.sh VERSION OUT_PKG [SIGNING_IDENTITY]}
IDENTITY=${3:-}
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

bash "$HERE/stage-payload.sh" "$WORK/payload"
pkgbuild --root "$WORK/payload" --scripts "$HERE/scripts" --identifier com.qualityclouds.norma.copilot \
  --version "$VERSION" --install-location / --ownership recommended "$WORK/component.pkg"
SIGN=()
if [ -n "$IDENTITY" ]; then SIGN=(--sign "$IDENTITY"); fi
productbuild --package "$WORK/component.pkg" --version "$VERSION" ${SIGN[@]+"${SIGN[@]}"} "$OUT_PKG"
echo "built $OUT_PKG"
