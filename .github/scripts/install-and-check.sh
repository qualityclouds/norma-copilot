#!/usr/bin/env bash
# Installs the plugin with the Copilot CLI from a marketplace and checks the installed version.
# Usage: install-and-check.sh MARKETPLACE EXPECTED_VERSION
# MARKETPLACE is what "copilot plugin marketplace add" takes: owner/repo or a local folder.
# The CLI runs with its own home, config and cache folders, so the machine state does not matter.
set -eu

die() {
  echo "install-and-check: $1" >&2
  exit 1
}

isolate_cli_state() {
  local iso="$1"
  mkdir -p "$iso/home" "$iso/copilot" "$iso/config" "$iso/cache" "$iso/data" "$iso/state"
  export HOME="$iso/home" USERPROFILE="$iso/home" COPILOT_HOME="$iso/copilot"
  export XDG_CONFIG_HOME="$iso/config" XDG_CACHE_HOME="$iso/cache"
  export XDG_DATA_HOME="$iso/data" XDG_STATE_HOME="$iso/state"
}

main() {
  [ "$#" -eq 2 ] || die "usage: install-and-check.sh MARKETPLACE EXPECTED_VERSION"
  local marketplace="$1" version="$2" iso
  iso="$(mktemp -d)"
  isolate_cli_state "$iso"
  copilot plugin marketplace add "$marketplace" || die "cannot add the marketplace $marketplace"
  copilot plugin install norma@norma-copilot || die "cannot install norma@norma-copilot"
  copilot plugin list | tee "$iso/list.txt"
  grep -qF "norma@norma-copilot (v$version)" "$iso/list.txt" || die "the installed version is not v$version"
  echo "installed norma v$version from $marketplace"
}

main "$@"
