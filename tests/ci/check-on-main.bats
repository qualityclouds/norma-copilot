#!/usr/bin/env bats
# check-on-main.sh in a temporary repository whose origin/main is a local ref.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SCRIPT="$ROOT/.github/scripts/check-on-main.sh"
  WORK="$(mktemp -d)"
  cd "$WORK" || return 1
  git init --quiet .
  git config user.name tester
  git config user.email tester@example.com
  add_commit first
  MAIN_SHA="$(git rev-parse HEAD)"
  git update-ref refs/remotes/origin/main "$MAIN_SHA"
}

teardown() {
  cd "$BATS_TEST_DIRNAME" || true
  rm -rf "$WORK"
}

add_commit() {
  git -c commit.gpgsign=false commit --quiet --allow-empty -m "$1"
}

@test "passes for the tip of main" {
  run bash "$SCRIPT" "$MAIN_SHA"
  [ "$status" -eq 0 ]
}

@test "passes for an older commit of main" {
  add_commit second
  git update-ref refs/remotes/origin/main HEAD
  run bash "$SCRIPT" "$MAIN_SHA"
  [ "$status" -eq 0 ]
}

@test "fails for a commit that is not on main" {
  git checkout --quiet -b side
  add_commit side
  run bash "$SCRIPT" "$(git rev-parse HEAD)"
  [ "$status" -eq 1 ]
  [[ "$output" == *"is not on main"* ]]
}

@test "fails when origin/main is missing" {
  git update-ref -d refs/remotes/origin/main
  run bash "$SCRIPT" "$MAIN_SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"origin/main not found"* ]]
}

@test "fails when the commit does not exist" {
  run bash "$SCRIPT" 0123456789012345678901234567890123456789
  [ "$status" -eq 1 ]
  [[ "$output" == *"not found"* ]]
}

@test "fails without an argument" {
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"usage"* ]]
}
