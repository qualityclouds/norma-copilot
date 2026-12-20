#!/usr/bin/env bats
# AC1 and AC5 on macOS: the real PKG installed and removed on the runner. It needs macOS, pkgbuild and a root that does not
# ask for a password (the macos-latest runner has one). Anywhere else the tests skip.
bats_require_minimum_version 1.5.0

setup() {
  [ "$(uname -s)" = Darwin ] || skip "needs macOS"
  command -v pkgbuild > /dev/null || skip "needs pkgbuild"
  sudo -n true 2> /dev/null || skip "needs sudo without a password"
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  PKG="$BATS_TEST_TMPDIR/norma.pkg"
  POLICY=/etc/github-copilot/policy.d/norma.json
  RUNTIME="/Library/Application Support/Norma/copilot"
}

teardown() {
  [ "$(uname -s)" = Darwin ] || return 0
  sudo -n bash "$RUNTIME/uninstall.sh" > /dev/null 2>&1 || true
}

install_pkg() {
  bash "$ROOT/installers/macos/build-pkg.sh" "$(jq -r .version "$ROOT/plugin.json")" "$PKG"
  sudo -n installer -pkg "$PKG" -target /
}

@test "the package installs the policy file and the runtime with root:wheel and no group or world write" {
  install_pkg
  [ -f "$POLICY" ]
  for item in /etc/github-copilot /etc/github-copilot/policy.d "$POLICY" "$RUNTIME" "$RUNTIME/scripts/norma-hook.sh"; do
    [ "$(stat -f '%Su:%Sg' "$item")" = root:wheel ]
    [ -z "$(find "$item" -prune \( -perm -020 -o -perm -002 \))" ]
  done
}

@test "the installed policy file is the generated file, and the hook runs the installed copy" {
  install_pkg
  bash "$ROOT/installers/policy/build-policy-file.sh" macos "$BATS_TEST_TMPDIR/fresh.json"
  cmp "$POLICY" "$BATS_TEST_TMPDIR/fresh.json"
  echo '{"sessionId":"s1","cwd":"/tmp"}' | /bin/bash "$RUNTIME/scripts/norma-hook.sh" sessionStart policy > /dev/null
}

@test "uninstall.sh removes the policy file, the runtime and the package receipt" {
  install_pkg
  pkgutil --pkg-info com.qualityclouds.norma.copilot > /dev/null
  sudo -n bash "$RUNTIME/uninstall.sh"
  [ ! -e "$POLICY" ]
  [ ! -e "$RUNTIME" ]
  run ! pkgutil --pkg-info com.qualityclouds.norma.copilot
}

@test "the package refuses to install over a link at the policy folder" {
  sudo -n mkdir -p /etc
  sudo -n ln -s /tmp/norma-elsewhere /etc/github-copilot
  bash "$ROOT/installers/macos/build-pkg.sh" 0.0.1 "$PKG"
  run sudo -n installer -pkg "$PKG" -target /
  sudo -n rm -f /etc/github-copilot
  [ "$status" -ne 0 ]
}
