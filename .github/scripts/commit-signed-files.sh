#!/usr/bin/env bash
# Commits the signed PowerShell files on top of the tagged commit and moves the tag to that commit.
# Usage: commit-signed-files.sh TAG EXPECTED_SHA
# Run it in a checkout of the tag, after the signed files were copied over the working tree.
# It changes only the local repository. The caller checks the result and pushes the tag.
set -eu

die() {
  echo "commit-signed-files: $1" >&2
  exit 1
}

require_tag_at() {
  local tag="$1" sha="$2" tagged head
  tagged="$(git rev-parse --verify --quiet "refs/tags/$tag^{commit}")" || die "tag $tag not found"
  head="$(git rev-parse HEAD)"
  [ "$tagged" = "$sha" ] || die "tag $tag points to $tagged, expected $sha"
  [ "$head" = "$sha" ] || die "HEAD is $head, expected $sha"
}

require_only_signed_changes() {
  local status
  status="$(git status --porcelain)"
  [ -n "$status" ] || die "no file changed, nothing was signed"
  if echo "$status" | grep -Evq '^ ?M .*\.(ps1|psm1)$'; then
    die "unexpected changes (only modified .ps1 and .psm1 files are allowed):
$status"
  fi
}

commit_signed_files() {
  local tag="$1"
  git add -u
  git -c user.name="github-actions[bot]" \
    -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
    commit --quiet -m "Sign the PowerShell files of $tag"
}

move_tag() {
  local tag="$1"
  git -c user.name="github-actions[bot]" \
    -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
    tag --force --annotate -m "$tag" "$tag"
}

main() {
  [ "$#" -eq 2 ] || die "usage: commit-signed-files.sh TAG EXPECTED_SHA"
  local tag="$1" sha="$2"
  require_tag_at "$tag" "$sha"
  require_only_signed_changes
  commit_signed_files "$tag"
  move_tag "$tag"
  echo "tag $tag now points to $(git rev-parse HEAD)"
}

main "$@"
