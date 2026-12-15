#!/usr/bin/env bats
# check-versions.sh: plugin.json, marketplace entry and tag must agree.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  FIXTURES="$BATS_TEST_DIRNAME/fixtures"
  WORK="$(mktemp -d)"
  mkdir -p "$WORK/.github/plugin"
}

teardown() {
  rm -rf "$WORK"
}

# run_check PLUGIN_FIXTURE MARKETPLACE_FIXTURE [TAG]
run_check() {
  cp "$FIXTURES/$1" "$WORK/plugin.json"
  cp "$FIXTURES/$2" "$WORK/.github/plugin/marketplace.json"
  shift 2
  cd "$WORK" || return 1
  run bash "$ROOT/.github/scripts/check-versions.sh" "$@"
}

@test "versions match" {
  run_check plugin-ok.json marketplace-ok.json
  [ "$status" -eq 0 ]
}

@test "marketplace version differs from its ref" {
  run_check plugin-ok.json marketplace-mismatch.json
  [ "$status" -eq 1 ]
  [[ "$output" == *"marketplace version '1.2.4' differs from its source ref 'v1.2.2'"* ]]
}

@test "plugin.json ahead of the marketplace entry is allowed" {
  run_check plugin-ok.json marketplace-behind.json
  [ "$status" -eq 0 ]
}

@test "plugin.json ahead of the marketplace entry is allowed with the new tag" {
  run_check plugin-ok.json marketplace-behind.json v1.2.3
  [ "$status" -eq 0 ]
}

@test "marketplace entry newer than plugin.json" {
  run_check plugin-ok.json marketplace-ahead.json
  [ "$status" -eq 1 ]
  [[ "$output" == *"marketplace version '1.2.4' is newer than plugin.json version '1.2.3'"* ]]
}

@test "version is not SemVer" {
  run_check plugin-nonsemver.json marketplace-ok.json
  [ "$status" -eq 1 ]
  [[ "$output" == *"not MAJOR.MINOR.PATCH"* ]]
}

@test "tag equals v plus version" {
  run_check plugin-ok.json marketplace-ok.json v1.2.3
  [ "$status" -eq 0 ]
}

@test "tag does not equal v plus version" {
  run_check plugin-ok.json marketplace-ok.json v1.2.4
  [ "$status" -eq 1 ]
  [[ "$output" == *"tag 'v1.2.4' differs from v1.2.3"* ]]
}

@test "marketplace has no entry for the plugin" {
  run_check plugin-ok.json marketplace-missing.json
  [ "$status" -eq 1 ]
  [[ "$output" == *"has no plugin named norma"* ]]
}

@test "marketplace source is a local path" {
  run_check plugin-ok.json marketplace-source-local.json
  [ "$status" -eq 1 ]
  [[ "$output" == *"must be a github source"* ]]
}

@test "marketplace source ref is a branch" {
  run_check plugin-ok.json marketplace-ref-branch.json
  [ "$status" -eq 1 ]
  [[ "$output" == *"ref 'main' is not a release tag"* ]]
}

@test "marketplace source has no ref" {
  run_check plugin-ok.json marketplace-no-ref.json
  [ "$status" -eq 1 ]
  [[ "$output" == *"is not a release tag"* ]]
}

@test "the real repository files agree" {
  cd "$ROOT"
  run bash .github/scripts/check-versions.sh
  [ "$status" -eq 0 ]
}
