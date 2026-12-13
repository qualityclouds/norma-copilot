#!/usr/bin/env bats
# commit-signed-files.sh in a temporary repository that has a bare origin.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SCRIPT="$ROOT/.github/scripts/commit-signed-files.sh"
  WORK="$(mktemp -d)"
  git init --quiet --bare "$WORK/origin.git"
  git clone --quiet "$WORK/origin.git" "$WORK/repo" 2> /dev/null
  cd "$WORK/repo" || return 1
  git config user.name tester
  git config user.email tester@example.com
  mkdir scripts
  echo 'Write-Output 1' > scripts/a.ps1
  echo 'Write-Output 2' > scripts/b.psm1
  echo 'plain' > notes.txt
  git add -A
  git commit --quiet -m "first"
  git tag -a v1.0.0 -m v1.0.0
  SHA="$(git rev-parse HEAD)"
}

teardown() {
  cd "$BATS_TEST_DIRNAME" || true
  rm -rf "$WORK"
}

@test "commits the modified PowerShell files and moves the tag" {
  echo '# SIG # Begin signature block' >> scripts/a.ps1
  echo '# SIG # Begin signature block' >> scripts/b.psm1
  run bash "$SCRIPT" v1.0.0 "$SHA"
  [ "$status" -eq 0 ]
  [ "$(git rev-parse HEAD^)" = "$SHA" ]
  [ "$(git log -1 --format=%s)" = "Sign the PowerShell files of v1.0.0" ]
  [ "$(git log -1 --format=%an)" = "github-actions[bot]" ]
  [ "$(git diff --name-only HEAD^ HEAD | sort | tr '\n' ' ')" = "scripts/a.ps1 scripts/b.psm1 " ]
  [ "$(git rev-parse 'v1.0.0^{commit}')" = "$(git rev-parse HEAD)" ]
  [ "$(git cat-file -t v1.0.0)" = "tag" ]
}

@test "fails when the tag does not point to the expected commit" {
  echo '# signed' >> scripts/a.ps1
  run bash "$SCRIPT" v1.0.0 "0000000000000000000000000000000000000000"
  [ "$status" -eq 1 ]
  [[ "$output" == *"expected"* ]]
  [ "$(git rev-parse HEAD)" = "$SHA" ]
}

@test "fails when the tag does not exist" {
  run bash "$SCRIPT" v9.9.9 "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not found"* ]]
}

@test "fails on an untracked file" {
  echo '# signed' >> scripts/a.ps1
  echo 'new' > scripts/new.ps1
  run bash "$SCRIPT" v1.0.0 "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"unexpected changes"* ]]
  [ "$(git rev-parse HEAD)" = "$SHA" ]
}

@test "fails on a staged new file" {
  echo 'new' > scripts/new.ps1
  git add scripts/new.ps1
  run bash "$SCRIPT" v1.0.0 "$SHA"
  [ "$status" -eq 1 ]
  [ "$(git rev-parse HEAD)" = "$SHA" ]
}

@test "fails on a modified file that is not PowerShell" {
  echo '# signed' >> scripts/a.ps1
  echo 'changed' >> notes.txt
  run bash "$SCRIPT" v1.0.0 "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"notes.txt"* ]]
  [ "$(git rev-parse HEAD)" = "$SHA" ]
}

@test "fails when nothing changed" {
  run bash "$SCRIPT" v1.0.0 "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"nothing was signed"* ]]
}

@test "fails with the wrong number of arguments" {
  run bash "$SCRIPT" v1.0.0
  [ "$status" -eq 1 ]
  [[ "$output" == *"usage"* ]]
}
