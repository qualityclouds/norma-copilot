#!/usr/bin/env bash
# Checks that the marketplace entry keeps its version and its ref together (version X.Y.Z with the
# ref vX.Y.Z, so users never get old code under a new version number), that it installs a released
# tag (a github source with a vX.Y.Z ref), that plugin.json is not older than the entry, and that
# the release tag (optional) equals "v" + the plugin.json version. plugin.json may be ahead of the
# entry: the release workflow moves version and ref of the entry together after the release.
# Usage: check-versions.sh [TAG]
# Run it at the repository root. Exit 0 when all versions agree, 1 otherwise.
set -u

PLUGIN_FILE="plugin.json"
MARKETPLACE_FILE=".github/plugin/marketplace.json"
PLUGIN_NAME="norma"
FAILED=0

json_field() {
  jq -r "$2" "$1"
}

fail() {
  echo "check-versions: $1" >&2
  FAILED=1
}

check_semver() {
  [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "$PLUGIN_FILE version '$1' is not MAJOR.MINOR.PATCH"
}

marketplace_field() {
  json_field "$MARKETPLACE_FILE" ".plugins[] | select(.name == \"$PLUGIN_NAME\") | $1"
}

is_older() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" = "$1" ]
}

check_marketplace() {
  local version="$1" listed
  listed="$(marketplace_field .version)"
  [ -n "$listed" ] || { fail "$MARKETPLACE_FILE has no plugin named $PLUGIN_NAME"; return; }
  is_older "$version" "$listed" && fail "marketplace version '$listed' is newer than $PLUGIN_FILE version '$version'"
  return 0
}

check_source() {
  local source ref listed
  source="$(marketplace_field '.source | if type == "object" then .source else "local" end')"
  [ "$source" = "github" ] || { fail "marketplace source must be a github source that names a release ref, not '$source'"; return; }
  ref="$(marketplace_field '.source.ref // empty')"
  [[ "$ref" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { fail "marketplace source ref '$ref' is not a release tag vMAJOR.MINOR.PATCH"; return; }
  listed="$(marketplace_field .version)"
  [ "$listed" = "${ref#v}" ] || fail "marketplace version '$listed' differs from its source ref '$ref'"
}

check_tag() {
  local version="$1" tag="$2"
  [ -z "$tag" ] && return
  [ "$tag" = "v$version" ] || fail "tag '$tag' differs from v$version"
}

main() {
  local tag="${1:-}" version
  [ -f "$PLUGIN_FILE" ] || { fail "$PLUGIN_FILE not found"; return 1; }
  [ -f "$MARKETPLACE_FILE" ] || { fail "$MARKETPLACE_FILE not found"; return 1; }
  version="$(json_field "$PLUGIN_FILE" .version)"
  check_semver "$version"
  check_marketplace "$version"
  check_source
  check_tag "$version" "$tag"
  return "$FAILED"
}

main "$@"
