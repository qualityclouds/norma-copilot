#!/usr/bin/env bash
# Checks that plugin.json, the marketplace entry and (optionally) the release tag agree,
# and that the marketplace entry installs a released tag (a github source with a vX.Y.Z ref).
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

check_marketplace() {
  local version="$1" listed
  listed="$(json_field "$MARKETPLACE_FILE" ".plugins[] | select(.name == \"$PLUGIN_NAME\") | .version")"
  [ -n "$listed" ] || { fail "$MARKETPLACE_FILE has no plugin named $PLUGIN_NAME"; return; }
  [ "$listed" = "$version" ] || fail "marketplace version '$listed' differs from $PLUGIN_FILE version '$version'"
}

check_source() {
  local source ref
  source="$(json_field "$MARKETPLACE_FILE" ".plugins[] | select(.name == \"$PLUGIN_NAME\") | .source | if type == \"object\" then .source else \"local\" end")"
  [ "$source" = "github" ] || { fail "marketplace source must be a github source that names a release ref, not '$source'"; return; }
  ref="$(json_field "$MARKETPLACE_FILE" ".plugins[] | select(.name == \"$PLUGIN_NAME\") | .source.ref // empty")"
  [[ "$ref" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "marketplace source ref '$ref' is not a release tag vMAJOR.MINOR.PATCH"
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
