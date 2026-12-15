#!/usr/bin/env bash
# Installs the plugin with the Copilot CLI from a marketplace and checks the installed version.
# Usage: install-and-check.sh MARKETPLACE EXPECTED_VERSION [signed]
# With "signed" (the release runs with CODE_SIGNING_ENABLED = true), every installed .ps1 and .psm1
# file must carry a signature block, and on Windows its Authenticode signature must be valid and
# timestamped, and signed by the certificate of CODE_SIGNING_THUMBPRINT (Test-AuthenticodeSignatures.ps1;
# the variable is required when that Windows check runs). AUTHENTICODE_CHECKER replaces that Windows check
# (an empty value switches it off): the command takes the plugin folder as its last argument.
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

find_installed_plugin() {
  local root="$1" manifest
  while IFS= read -r manifest; do
    [ "$(jq -r '.name // empty' "$manifest" 2>/dev/null)" = "norma" ] && { dirname "$manifest"; return 0; }
  done < <(find "$root" -name plugin.json -not -path '*/node_modules/*' 2>/dev/null)
  return 1
}

default_authenticode_checker() {
  local thumbprint
  thumbprint="$(printf '%s' "${CODE_SIGNING_THUMBPRINT:-}" | tr -d '[:space:]')"
  case "$(uname -s)" in
    MINGW* | MSYS* | CYGWIN*) echo "powershell -NoProfile -File $(dirname "$0")/Test-AuthenticodeSignatures.ps1 -ExpectedThumbprint $thumbprint -Path" ;;
  esac
}

native_path() {
  if command -v cygpath > /dev/null; then cygpath -w "$1"; else echo "$1"; fi
}

check_signatures() {
  local plugin_dir="$1" unsigned checker
  unsigned="$(find "$plugin_dir" \( -name '*.ps1' -o -name '*.psm1' \) -type f -exec grep -L '^# SIG # Begin signature block' {} + || true)"
  [ -z "$unsigned" ] || die "installed files without a signature block: $unsigned"
  checker="${AUTHENTICODE_CHECKER-$(default_authenticode_checker)}"
  if [ -z "${AUTHENTICODE_CHECKER+x}" ] && [ -n "$checker" ]; then
    [ -n "${CODE_SIGNING_THUMBPRINT:-}" ] || die "CODE_SIGNING_THUMBPRINT is not set: cannot tell who signed the installed files"
  fi
  [ -z "$checker" ] && return 0
  # shellcheck disable=SC2086 # the checker is a command line made of words
  $checker "$(native_path "$plugin_dir")" || die "an installed file has no valid Authenticode signature of the Quality Clouds certificate with a timestamp"
  echo "signatures of the installed files are valid"
}

check_installed_signatures() {
  local plugin_dir
  plugin_dir="$(find_installed_plugin "$COPILOT_HOME")" || die "cannot find the installed plugin files under $COPILOT_HOME"
  check_signatures "$plugin_dir"
}

main() {
  [ "$#" -ge 2 ] && [ "$#" -le 3 ] || die "usage: install-and-check.sh MARKETPLACE EXPECTED_VERSION [signed]"
  local marketplace="$1" version="$2" signed="${3:-}" iso
  [ -z "$signed" ] || [ "$signed" = "signed" ] || die "the third argument is 'signed' or nothing"
  iso="$(mktemp -d)"
  isolate_cli_state "$iso"
  copilot plugin marketplace add "$marketplace" || die "cannot add the marketplace $marketplace"
  copilot plugin install norma@norma-copilot || die "cannot install norma@norma-copilot"
  copilot plugin list | tee "$iso/list.txt"
  grep -qF "norma@norma-copilot (v$version)" "$iso/list.txt" || die "the installed version is not v$version"
  [ "$signed" != "signed" ] || check_installed_signatures
  echo "installed norma v$version from $marketplace"
}

main "$@"
