#!/usr/bin/env bash
# Points the marketplace entry of the plugin at a release tag: the "ref" of its github source and
# the version of the entry change together, so the listed version always names the installed code.
# Usage: set-marketplace-ref.sh TAG [MARKETPLACE_FILE]
# The release workflow runs it on a copy of main and opens a pull request with the result.
set -eu

PLUGIN_NAME="norma"

die() {
  echo "set-marketplace-ref: $1" >&2
  exit 1
}

write_ref() {
  local tag="$1" file="$2" updated
  updated="$(mktemp)"
  jq --arg name "$PLUGIN_NAME" --arg tag "$tag" \
    '(.plugins[] | select(.name == $name)) |= (.source.ref = $tag | .version = ($tag | ltrimstr("v")))' "$file" > "$updated" || die "cannot update $file"
  mv "$updated" "$file"
}

main() {
  [ "$#" -ge 1 ] && [ "$#" -le 2 ] || die "usage: set-marketplace-ref.sh TAG [MARKETPLACE_FILE]"
  local tag="$1" file="${2:-.github/plugin/marketplace.json}"
  [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "'$tag' is not a release tag vMAJOR.MINOR.PATCH"
  [ -f "$file" ] || die "$file not found"
  [ "$(jq -r --arg name "$PLUGIN_NAME" '[.plugins[] | select(.name == $name)] | length' "$file")" = "1" ] || die "$file has not exactly one plugin named $PLUGIN_NAME"
  write_ref "$tag" "$file"
  echo "marketplace entry of $PLUGIN_NAME now points to $tag"
}

main "$@"
