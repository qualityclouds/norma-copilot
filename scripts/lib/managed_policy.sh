#!/usr/bin/env bash
# The managed install (PKG): a policy hook file that only root can write. When it is trusted, the plugin copy of the
# hooks stands down, so each event gives one check (rule 37a). The copy mode is the second argument of norma-hook.sh:
# "policy" in the commands of the policy hook file, empty in the plugin. No environment variable changes it.

# The path that the Copilot runtime reads on macOS and Linux. It is a literal on purpose.
policy_file_path() { printf '%s' '/etc/github-copilot/policy.d/norma.json'; }

managed_install_folder() { printf '%s' '/Library/Application Support/Norma/copilot'; }

# trusted_item PATH: no link, root owns it and no group or world may write.
trusted_item() {
  [ ! -L "$1" ] || return 1
  [ -n "$(find "$1" -prune -user 0 ! -perm -020 ! -perm -002 2> /dev/null)" ] || return 1
}

# trusted_policy_file FILE: the file, its two folders and the runtime folder that the policy commands run (with its
# scripts folder and the folder above it) are all trusted items. A user who changes one of them changes what runs.
trusted_policy_file() {
  local item runtime
  [ -f "$1" ] || return 1
  runtime=$(managed_install_folder)
  for item in "$1" "$(dirname "$1")" "$(dirname "$(dirname "$1")")" "$(dirname "$runtime")" "$runtime" "$runtime/scripts"; do
    [ -e "$item" ] || return 1
    trusted_item "$item" || return 1
  done
}

# plugin_stands_down COPY EVENT: succeeds for the plugin copy, for an event other than status, with a trusted policy file.
plugin_stands_down() {
  if [ "$1" = policy ] || [ "$2" = status ]; then return 1; fi
  trusted_policy_file "$(policy_file_path)"
}

# managed_status_line: the status line of a managed install; it sets the config of the managed folder.
managed_status_line() {
  trusted_policy_file "$(policy_file_path)" || return 1
  [ -r "$(managed_install_folder)/config/norma.json" ] || return 1
  read_config "$(managed_install_folder)" ignore_env
  printf 'Managed policy hooks: active (version %s from %s); plugin hooks stand down\n' "$NORMA_VERSION" "$(managed_install_folder)"
}
