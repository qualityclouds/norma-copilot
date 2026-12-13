#!/usr/bin/env bats
# install-and-check.sh with a stub copilot command on the PATH.

bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SCRIPT="$ROOT/.github/scripts/install-and-check.sh"
  STUBS="$(mktemp -d)"
  CALLS="$STUBS/calls.txt"
  export CALLS STUB_VERSION=1.2.3
  cat > "$STUBS/copilot" << 'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
echo "HOME=$HOME COPILOT_HOME=$COPILOT_HOME" >> "$CALLS"
[ "$STUB_FAIL" = "$2 $3" ] && exit 1
[ "$1 $2" = "plugin list" ] && echo "norma@norma-copilot (v$STUB_VERSION)"
exit 0
STUB
  chmod +x "$STUBS/copilot"
  export PATH="$STUBS:$PATH"
}

teardown() {
  rm -rf "$STUBS"
}

@test "adds the marketplace, installs the plugin and accepts the expected version" {
  run bash "$SCRIPT" qualityclouds/norma-copilot 1.2.3
  [ "$status" -eq 0 ]
  grep -qx 'plugin marketplace add qualityclouds/norma-copilot' "$CALLS"
  grep -qx 'plugin install norma@norma-copilot' "$CALLS"
}

@test "runs the CLI with its own home folder" {
  run bash "$SCRIPT" qualityclouds/norma-copilot 1.2.3
  [ "$status" -eq 0 ]
  run ! grep -q "HOME=$HOME " "$CALLS"
}

@test "fails when the installed version differs" {
  STUB_VERSION=1.2.2 run bash "$SCRIPT" qualityclouds/norma-copilot 1.2.3
  [ "$status" -eq 1 ]
  [[ "$output" == *"the installed version is not v1.2.3"* ]]
}

@test "fails when the marketplace cannot be added" {
  STUB_FAIL="marketplace add" run bash "$SCRIPT" qualityclouds/norma-copilot 1.2.3
  [ "$status" -eq 1 ]
  [[ "$output" == *"cannot add the marketplace"* ]]
}

@test "fails when the plugin cannot be installed" {
  STUB_FAIL="install norma@norma-copilot" run bash "$SCRIPT" qualityclouds/norma-copilot 1.2.3
  [ "$status" -eq 1 ]
  [[ "$output" == *"cannot install"* ]]
}

@test "fails without the two arguments" {
  run bash "$SCRIPT" qualityclouds/norma-copilot
  [ "$status" -eq 1 ]
  [[ "$output" == *"usage"* ]]
}

# Signature check of the installed files (signing on). The stub install copies $FILES into the
# CLI home, as a github source install would.

stage_installed_plugin() {
  FILES="$(mktemp -d)"
  export FILES
  local dir="$FILES/installed-plugins/norma-copilot/norma"
  mkdir -p "$dir/hooks"
  echo '{"name":"norma"}' > "$dir/plugin.json"
  printf '%s\n' "$1" > "$dir/hooks/run.ps1"
  cat > "$STUBS/copilot" << 'STUB'
#!/usr/bin/env bash
[ "$1 $2" = "plugin list" ] && echo "norma@norma-copilot (v$STUB_VERSION)"
[ "$1 $2" = "plugin install" ] && cp -R "$FILES/." "$COPILOT_HOME/"
exit 0
STUB
}

@test "signed: accepts installed files with a signature block and a passing checker" {
  stage_installed_plugin '# SIG # Begin signature block'
  AUTHENTICODE_CHECKER=true run bash "$SCRIPT" qualityclouds/norma-copilot 1.2.3 signed
  [ "$status" -eq 0 ]
  [[ "$output" == *"signatures of the installed files are valid"* ]]
}

@test "signed: fails when an installed .ps1 has no signature block" {
  stage_installed_plugin 'Write-Output 1'
  AUTHENTICODE_CHECKER=true run bash "$SCRIPT" qualityclouds/norma-copilot 1.2.3 signed
  [ "$status" -eq 1 ]
  [[ "$output" == *"without a signature block"* ]]
}

@test "signed: fails when the Authenticode checker rejects the files" {
  stage_installed_plugin '# SIG # Begin signature block'
  AUTHENTICODE_CHECKER=false run bash "$SCRIPT" qualityclouds/norma-copilot 1.2.3 signed
  [ "$status" -eq 1 ]
  [[ "$output" == *"no valid Authenticode signature"* ]]
}

@test "signed: fails when the installed plugin files cannot be found" {
  AUTHENTICODE_CHECKER=true run bash "$SCRIPT" qualityclouds/norma-copilot 1.2.3 signed
  [ "$status" -eq 1 ]
  [[ "$output" == *"cannot find the installed plugin files"* ]]
}

@test "signed: the Windows check needs CODE_SIGNING_THUMBPRINT and passes it to the checker" {
  stage_installed_plugin '# SIG # Begin signature block'
  printf '#!/usr/bin/env bash\necho MINGW64_NT\n' > "$STUBS/uname"
  chmod +x "$STUBS/uname"
  run bash "$SCRIPT" qualityclouds/norma-copilot 1.2.3 signed
  [ "$status" -eq 1 ]
  [[ "$output" == *"CODE_SIGNING_THUMBPRINT is not set"* ]]
  # shellcheck disable=SC2016 # literal text on purpose
  grep -q 'ExpectedThumbprint \$thumbprint -Path' "$SCRIPT"
}

@test "signed: the Windows check strips spaces from the thumbprint before it calls the checker" {
  stage_installed_plugin '# SIG # Begin signature block'
  printf '#!/usr/bin/env bash\necho MINGW64_NT\n' > "$STUBS/uname"
  # shellcheck disable=SC2016 # literal text on purpose
  printf '#!/usr/bin/env bash\necho "$#" > "$STUBS/ps-argc.txt"\necho "$*" > "$STUBS/ps-args.txt"\n' > "$STUBS/powershell"
  chmod +x "$STUBS/uname" "$STUBS/powershell"
  export STUBS
  CODE_SIGNING_THUMBPRINT='a1 b2 c3 d4' run bash "$SCRIPT" qualityclouds/norma-copilot 1.2.3 signed
  [ "$status" -eq 0 ]
  [ "$(cat "$STUBS/ps-argc.txt")" -eq 7 ]
  grep -q -- '-ExpectedThumbprint a1b2c3d4 -Path' "$STUBS/ps-args.txt"
}

@test "unsigned runs do not look at signatures" {
  AUTHENTICODE_CHECKER=false run bash "$SCRIPT" qualityclouds/norma-copilot 1.2.3
  [ "$status" -eq 0 ]
}

@test "fails when the third argument is not 'signed'" {
  run bash "$SCRIPT" qualityclouds/norma-copilot 1.2.3 yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"'signed' or nothing"* ]]
}
