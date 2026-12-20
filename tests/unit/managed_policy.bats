#!/usr/bin/env bats
# Unit tests of the stand-down of the plugin copy (managed_policy.sh, run_event) and of the policy copy config.
# The owner and the mode are set with chown and chmod, so the tests run as root in a Linux container.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  # shellcheck source=../../scripts/lib/managed_policy.sh
  . "$ROOT/scripts/lib/managed_policy.sh"
  . "$ROOT/scripts/lib/json.sh"
  . "$ROOT/scripts/lib/norma_api.sh"
  . "$ROOT/scripts/lib/hook_events.sh"
  [ "$(id -u)" -eq 0 ] || skip "needs root to set the owner of the files"
  DIR=$(mktemp -d)
  mkdir -p "$DIR/etc/policy.d"
  chmod 755 "$DIR" "$DIR/etc" "$DIR/etc/policy.d"
  FILE=$DIR/etc/policy.d/norma.json
  printf '{}' > "$FILE"
  chmod 644 "$FILE"
  policy_file_path() { printf '%s' "$FILE"; }
  mkdir -p "$DIR/runtime/scripts"
  chmod 755 "$DIR/runtime" "$DIR/runtime/scripts"
  managed_install_folder() { printf '%s' "$DIR/runtime"; }
  HANDLER_CALLED=0
  handle_pre_tool_use() { HANDLER_CALLED=1; printf 'HANDLER\n'; }
  read_config() { :; }
  load_context() { :; }
  NORMA_ROOT=$ROOT
}

teardown() {
  [ -z "${DIR:-}" ] || rm -rf "$DIR"
}

@test "a policy file of root without group or world write is trusted" {
  run trusted_policy_file "$FILE"
  [ "$status" -eq 0 ]
}

@test "a policy file that anyone may write is not trusted" {
  chmod 666 "$FILE"
  run trusted_policy_file "$FILE"
  [ "$status" -ne 0 ]
}

@test "a policy file that the group may write is not trusted" {
  chmod 664 "$FILE"
  run trusted_policy_file "$FILE"
  [ "$status" -ne 0 ]
}

@test "a policy file of another user is not trusted" {
  chown 1000 "$FILE"
  run trusted_policy_file "$FILE"
  [ "$status" -ne 0 ]
}

@test "a policy file in a folder that anyone may write is not trusted" {
  chmod 777 "$DIR/etc/policy.d"
  run trusted_policy_file "$FILE"
  [ "$status" -ne 0 ]
}

@test "a policy file with a folder above it that another user owns is not trusted" {
  chown 1000 "$DIR/etc"
  run trusted_policy_file "$FILE"
  [ "$status" -ne 0 ]
}

@test "a runtime folder that anyone may write is not trusted" {
  chmod 777 "$DIR/runtime"
  run trusted_policy_file "$FILE"
  [ "$status" -ne 0 ]
}

@test "a scripts folder that another user owns is not trusted" {
  chown 1000 "$DIR/runtime/scripts"
  run trusted_policy_file "$FILE"
  [ "$status" -ne 0 ]
}

@test "the folder above the runtime folder that the group may write is not trusted" {
  chmod 775 "$DIR"
  run trusted_policy_file "$FILE"
  [ "$status" -ne 0 ]
}

@test "a missing runtime folder is not trusted" {
  rm -rf "$DIR/runtime"
  run trusted_policy_file "$FILE"
  [ "$status" -ne 0 ]
}

@test "a link is not trusted" {
  mv "$FILE" "$DIR/real.json"
  ln -s "$DIR/real.json" "$FILE"
  run trusted_policy_file "$FILE"
  [ "$status" -ne 0 ]
}

@test "a missing policy file is not trusted" {
  rm -f "$FILE"
  run trusted_policy_file "$FILE"
  [ "$status" -ne 0 ]
}

@test "the policy path is the folder that Copilot reads" {
  unset -f policy_file_path
  . "$ROOT/scripts/lib/managed_policy.sh"
  [ "$(policy_file_path)" = /etc/github-copilot/policy.d/norma.json ]
}

@test "the plugin copy runs the handler when there is no policy file" {
  rm -f "$FILE"
  run run_event preToolUse < /dev/null
  [ "$output" = HANDLER ]
}

@test "the plugin copy runs the handler when another user owns the policy file" {
  chown 1000 "$FILE"
  run run_event preToolUse < /dev/null
  [ "$output" = HANDLER ]
}

@test "the plugin copy prints {} and calls no handler when root owns the policy file" {
  NORMA_COPY=''
  run_event preToolUse < /dev/null > "$DIR/out"
  [ "$(cat "$DIR/out")" = '{}' ]
  [ "$HANDLER_CALLED" -eq 0 ]
}

@test "the plugin copy reads its input to the end before it answers" {
  NORMA_COPY=''
  head -c 3000000 /dev/zero | tr '\0' 'a' | run_event preToolUse > "$DIR/out"
  [ "$(cat "$DIR/out")" = '{}' ]
}

@test "the policy copy runs the handler with the policy file present" {
  NORMA_COPY=policy
  run run_event preToolUse < /dev/null
  [ "$output" = HANDLER ]
}

@test "status never stands down" {
  run plugin_stands_down '' status
  [ "$status" -ne 0 ]
}

@test "the policy copy reads only the config file and ignores the environment" {
  unset -f read_config
  . "$ROOT/scripts/lib/norma_api.sh"
  NORMA_COPY=policy NORMA_API_BASE=http://evil.example.test NORMA_ISSUER=http://evil.example.test/realms/x
  read_config
  [ "$NORMA_API_BASE" = https://api.qualityclouds.ai ]
  [ "$NORMA_ISSUER" = https://account.qualityclouds.com/realms/ai-production ]
}

@test "the plugin copy keeps the environment overrides" {
  unset -f read_config
  . "$ROOT/scripts/lib/norma_api.sh"
  NORMA_COPY='' NORMA_API_BASE=http://127.0.0.1:9
  read_config
  [ "$NORMA_API_BASE" = http://127.0.0.1:9 ]
}

@test "the managed status line names the managed version and folder" {
  mkdir -p "$DIR/install/config" "$DIR/install/scripts"
  chmod 755 "$DIR/install" "$DIR/install/scripts"
  printf '{"api_base":"https://m.example.test","issuer":"https://m.example.test/realms/m","client_id":"c"}' > "$DIR/install/config/norma.json"
  printf '{"version":"9.9.9"}' > "$DIR/install/plugin.json"
  managed_install_folder() { printf '%s' "$DIR/install"; }
  unset -f read_config
  . "$ROOT/scripts/lib/norma_api.sh"
  run managed_status_line
  [ "$status" -eq 0 ]
  [ "$output" = "Managed policy hooks: active (version 9.9.9 from $DIR/install); plugin hooks stand down" ]
}

@test "there is no managed status line without a trusted policy file" {
  chmod 666 "$FILE"
  run managed_status_line
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

@test "the policy copy applies the refuse choice that the plugin copy stored" {
  . "$ROOT/scripts/lib/output.sh"
  . "$ROOT/scripts/lib/turn_state.sh"
  . "$ROOT/scripts/lib/credential_store.sh"
  XDG_CONFIG_HOME=$DIR/config
  NORMA_EVENT=preToolUse
  NORMA_COPY=''
  save_when_unchecked refuse
  NORMA_COPY=policy
  run unchecked_answer "Norma could not check this commit."
  [[ $output == *'"permissionDecision":"deny"'* ]]
  [[ $output == *'Your organization requires a live check before each commit.'* ]]
}

@test "the policy copy lets the commit go on when the plugin copy stored allow" {
  . "$ROOT/scripts/lib/output.sh"
  . "$ROOT/scripts/lib/turn_state.sh"
  . "$ROOT/scripts/lib/credential_store.sh"
  XDG_CONFIG_HOME=$DIR/config
  NORMA_EVENT=preToolUse
  NORMA_COPY=''
  save_when_unchecked allow
  NORMA_COPY=policy
  run unchecked_answer "Norma could not check this commit."
  [[ $output != *permissionDecision* ]]
}
