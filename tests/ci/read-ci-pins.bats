#!/usr/bin/env bats
# read-ci-pins.sh with a stub gh command on the PATH.

SHA40="0123456789abcdef0123456789abcdef01234567"

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SCRIPT="$ROOT/.github/scripts/read-ci-pins.sh"
  STUBS="$(mktemp -d)"
  export STUB_ARGS_FILE="$STUBS/list-args" STUB_RUN=4242 STUB_PINS="{\"awesome_copilot_sha\":\"$SHA40\",\"copilot_cli_version\":\"1.0.4\"}"
  cat > "$STUBS/gh" << 'STUB'
#!/usr/bin/env bash
if [ "$1 $2" = "run list" ]; then
  echo "$*" > "$STUB_ARGS_FILE"
  [ -n "$STUB_RUN" ] && echo "$STUB_RUN"
  exit 0
fi
if [ "$1 $2" = "run download" ]; then
  [ "$STUB_NO_ARTIFACT" = "1" ] && exit 1
  while [ "$#" -gt 0 ]; do
    [ "$1" = "--dir" ] && echo "$STUB_PINS" > "$2/pins.json"
    shift
  done
  exit 0
fi
exit 1
STUB
  chmod +x "$STUBS/gh"
  export PATH="$STUBS:$PATH"
}

teardown() {
  rm -rf "$STUBS"
}

@test "prints the pins of the passing run" {
  run bash "$SCRIPT" "$SHA40"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "awesome_copilot_sha=$SHA40" ]
  [ "${lines[1]}" = "copilot_cli_version=1.0.4" ]
}

@test "fails and names the override when no ci run passed" {
  STUB_RUN="" run bash "$SCRIPT" "$SHA40"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no passing ci run on main"* ]]
  [[ "$output" == *"RELEASE_SKIP_PLUGIN_GATES=true"* ]]
}

@test "fails when the run has no pins artifact" {
  STUB_NO_ARTIFACT=1 run bash "$SCRIPT" "$SHA40"
  [ "$status" -eq 1 ]
  [[ "$output" == *"has no ci-pins artifact"* ]]
}

@test "fails when the awesome-copilot commit is missing" {
  STUB_PINS='{"copilot_cli_version":"1.0.4"}' run bash "$SCRIPT" "$SHA40"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no awesome-copilot commit"* ]]
}

@test "fails when the Copilot CLI version is not a version" {
  STUB_PINS="{\"awesome_copilot_sha\":\"$SHA40\",\"copilot_cli_version\":\"latest\"}" run bash "$SCRIPT" "$SHA40"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no Copilot CLI version"* ]]
}

@test "fails without the commit argument" {
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"usage"* ]]
}

@test "lists only the push runs on main" {
  run bash "$SCRIPT" "$SHA40"
  [ "$status" -eq 0 ]
  grep -q -- "--branch main --event push" "$STUB_ARGS_FILE"
}
