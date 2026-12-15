#!/usr/bin/env bash
# Prints the pins of the ci run that passed on main for a commit, as "name=value" lines
# (the format of $GITHUB_OUTPUT): awesome_copilot_sha and copilot_cli_version.
# Usage: read-ci-pins.sh SHA
# Needs the gh CLI with GH_TOKEN and GH_REPO. The ci workflow uploads the artifact "ci-pins".
# The release runs the plugin gates with these pins, so a change of awesome-copilot or of the
# Copilot CLI after the merge cannot block it. When no pins exist, an administrator can set the
# repository variable RELEASE_SKIP_PLUGIN_GATES=true to skip only the plugin-gates job.
set -eu

die() {
  echo "read-ci-pins: $1" >&2
  echo "read-ci-pins: an administrator can set RELEASE_SKIP_PLUGIN_GATES=true to skip only plugin-gates in the release" >&2
  exit 1
}

find_run() {
  local sha="$1" run
  run="$(gh run list --workflow ci.yml --branch main --event push --commit "$sha" --status success \
    --json databaseId --jq '.[0].databaseId // empty')" || die "cannot list the ci runs of $sha"
  [ -n "$run" ] || die "no passing ci run on main for commit $sha"
  echo "$run"
}

main() {
  [ "$#" -eq 1 ] || die "usage: read-ci-pins.sh SHA"
  local run dir sha cli
  run="$(find_run "$1")"
  dir="$(mktemp -d)"
  gh run download "$run" --name ci-pins --dir "$dir" || die "ci run $run has no ci-pins artifact"
  sha="$(jq -r '.awesome_copilot_sha // empty' "$dir/pins.json")"
  cli="$(jq -r '.copilot_cli_version // empty' "$dir/pins.json")"
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || die "the pins of run $run have no awesome-copilot commit"
  [[ "$cli" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.]+)?$ ]] || die "the pins of run $run have no Copilot CLI version"
  echo "awesome_copilot_sha=$sha"
  echo "copilot_cli_version=$cli"
}

main "$@"
