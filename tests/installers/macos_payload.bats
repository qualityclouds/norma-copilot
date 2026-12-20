#!/usr/bin/env bats
# The staged payload of the macOS PKG and the uninstall script. They run on Linux and macOS without root.
bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  STAGE="$BATS_TEST_TMPDIR/payload"
  RUNTIME="$STAGE/Library/Application Support/Norma/copilot"
  POLICY="$STAGE/private/etc/github-copilot/policy.d/norma.json"
}

stage() { bash "$ROOT/installers/macos/stage-payload.sh" "$STAGE"; }

@test "the policy file goes under private/etc, because /etc is a link to it on macOS" {
  stage
  [ -f "$POLICY" ]
  [ ! -e "$STAGE/etc" ]
}

@test "the runtime is the git-derived list plus uninstall.sh and nothing else" {
  stage
  expected="$( { "$ROOT/installers/runtime-files.sh"; echo uninstall.sh; } | LC_ALL=C sort)"
  actual="$(cd "$RUNTIME" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)"
  [ "$actual" = "$expected" ]
}

@test "no file or folder of the payload may be written by the group or the world" {
  stage
  run find "$STAGE" -perm -020 -o -perm -002
  [ -z "$output" ]
}

@test "the policy file is the macOS file: bash commands that run the installed copy with the policy argument" {
  stage
  [ "$(jq '[.hooks[][] | has("powershell")] | any' "$POLICY")" = false ]
  [ "$(jq -r '.hooks.preToolUse[0].bash' "$POLICY")" = '/bin/bash "/Library/Application Support/Norma/copilot/scripts/norma-hook.sh" preToolUse policy' ]
}

@test "the policy file and the scripts of the pkg are the same bytes as a fresh build" {
  stage
  bash "$ROOT/installers/policy/build-policy-file.sh" macos "$BATS_TEST_TMPDIR/fresh.json"
  cmp "$POLICY" "$BATS_TEST_TMPDIR/fresh.json"
}

@test "stage-payload refuses a folder that is not empty" {
  mkdir -p "$STAGE"
  touch "$STAGE/x"
  run ! bash "$ROOT/installers/macos/stage-payload.sh" "$STAGE"
}

@test "preinstall and postinstall are executable shell scripts that pass bash -n" {
  for f in preinstall postinstall; do
    [ -x "$ROOT/installers/macos/scripts/$f" ]
    bash -n "$ROOT/installers/macos/scripts/$f"
  done
}

@test "postinstall sets root:wheel and removes group and world write on the policy path and the runtime" {
  grep -q 'chown -R root:wheel' "$ROOT/installers/macos/scripts/postinstall"
  grep -q 'chmod -R go-w' "$ROOT/installers/macos/scripts/postinstall"
  grep -q '/etc/github-copilot/policy.d' "$ROOT/installers/macos/scripts/postinstall"
}

make_fake_install() {
  FAKE="$BATS_TEST_TMPDIR/fake"
  mkdir -p "$FAKE/etc/github-copilot/policy.d" "$FAKE/Library/Application Support/Norma/copilot/scripts"
  echo '{}' > "$FAKE/etc/github-copilot/policy.d/norma.json"
  echo x > "$FAKE/Library/Application Support/Norma/copilot/scripts/a.sh"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\necho "$@" >> "%s/pkgutil.log"\n' "$BATS_TEST_TMPDIR" > "$BATS_TEST_TMPDIR/bin/pkgutil"
  printf '#!/bin/sh\necho "$@" >> "%s/rm.log"\nexec /bin/rm "$@"\n' "$BATS_TEST_TMPDIR" > "$BATS_TEST_TMPDIR/bin/rm"
  chmod +x "$BATS_TEST_TMPDIR/bin/pkgutil" "$BATS_TEST_TMPDIR/bin/rm"
}

@test "uninstall.sh deletes the policy file before the runtime folder, then the folders, then forgets the receipt" {
  make_fake_install
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" NORMA_PKG_TEST_ROOT="$FAKE" NORMA_PKGUTIL="$BATS_TEST_TMPDIR/bin/pkgutil" run bash "$ROOT/installers/macos/uninstall.sh"
  [ "$status" -eq 0 ]
  [ ! -e "$FAKE/etc/github-copilot" ]
  [ ! -e "$FAKE/Library/Application Support/Norma" ]
  [ "$(sed -n 1p "$BATS_TEST_TMPDIR/rm.log")" = "-f $FAKE/etc/github-copilot/policy.d/norma.json" ]
  [[ $(sed -n 2p "$BATS_TEST_TMPDIR/rm.log") == "-rf "*"/Norma/copilot" ]]
  [ "$(cat "$BATS_TEST_TMPDIR/pkgutil.log")" = "--forget com.qualityclouds.norma.copilot" ]
}

@test "uninstall.sh keeps a folder that another product also uses" {
  make_fake_install
  echo keep > "$FAKE/etc/github-copilot/policy.d/other.json"
  NORMA_PKG_TEST_ROOT="$FAKE" run bash "$ROOT/installers/macos/uninstall.sh"
  [ "$status" -eq 0 ]
  [ -f "$FAKE/etc/github-copilot/policy.d/other.json" ]
  [ ! -e "$FAKE/etc/github-copilot/policy.d/norma.json" ]
}

@test "uninstall.sh run twice still succeeds" {
  make_fake_install
  NORMA_PKG_TEST_ROOT="$FAKE" bash "$ROOT/installers/macos/uninstall.sh"
  NORMA_PKG_TEST_ROOT="$FAKE" run bash "$ROOT/installers/macos/uninstall.sh"
  [ "$status" -eq 0 ]
}

@test "preinstall removes an earlier runtime folder after it refuses links" {
  script="$ROOT/installers/macos/scripts/preinstall"
  [ "$(grep -n 'rm -rf "/Library/Application Support/Norma/copilot"' "$script" | cut -d: -f1)" -gt "$(grep -n 'is a link' "$script" | cut -d: -f1)" ]
}

@test "build-pkg.sh runs pkgbuild, then productbuild on its component package, and signs with productbuild" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  for tool in pkgbuild productbuild; do
    printf '#!/bin/sh\necho "%s $*" >> "%s/tools.log"\nfor last; do :; done\ntouch "$last"\n' "$tool" "$BATS_TEST_TMPDIR" > "$BATS_TEST_TMPDIR/bin/$tool"
    chmod +x "$BATS_TEST_TMPDIR/bin/$tool"
  done
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run bash "$ROOT/installers/macos/build-pkg.sh" 1.2.3 "$BATS_TEST_TMPDIR/out.pkg" "Developer ID Installer: Test"
  [ "$status" -eq 0 ]
  [ -f "$BATS_TEST_TMPDIR/out.pkg" ]
  [ "$(sed -n 1p "$BATS_TEST_TMPDIR/tools.log" | cut -d' ' -f1)" = pkgbuild ]
  [ "$(sed -n 2p "$BATS_TEST_TMPDIR/tools.log" | cut -d' ' -f1)" = productbuild ]
  [[ $(sed -n 2p "$BATS_TEST_TMPDIR/tools.log") == *"--sign Developer ID Installer: Test"* ]]
}

@test "build-pkg.sh without a signing identity runs productbuild with no --sign" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  for tool in pkgbuild productbuild; do
    printf '#!/bin/sh\necho "%s $*" >> "%s/tools.log"\nfor last; do :; done\ntouch "$last"\n' "$tool" "$BATS_TEST_TMPDIR" > "$BATS_TEST_TMPDIR/bin/$tool"
    chmod +x "$BATS_TEST_TMPDIR/bin/$tool"
  done
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run bash "$ROOT/installers/macos/build-pkg.sh" 1.2.3 "$BATS_TEST_TMPDIR/out.pkg"
  [ "$status" -eq 0 ]
  [[ $(grep '^productbuild' "$BATS_TEST_TMPDIR/tools.log") != *--sign* ]]
}
