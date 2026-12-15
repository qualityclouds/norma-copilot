#!/usr/bin/env bats
# Unit tests of commit_command.sh with the cases that CommitCommand.ps1 also runs (tests/cases/commit-commands.json).

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  # shellcheck source=../../scripts/lib/commit_command.sh
  . "$ROOT/scripts/lib/commit_command.sh"
}

@test "every shared case gives the same commit form" {
  local row command want_commit want_plain want_repo got_commit got_plain failures=0
  while IFS= read -r row; do
    command=$(jq -r .command <<< "$row")
    want_commit=$(jq -r .isCommit <<< "$row")
    want_plain=$(jq -r .isPlain <<< "$row")
    want_repo=$(jq -r .repoPath <<< "$row")
    commit_form "$command"
    got_commit=false; [ "$NORMA_IS_COMMIT" = 1 ] && got_commit=true
    got_plain=false; [ "$NORMA_IS_PLAIN" = 1 ] && got_plain=true
    if [ "$got_commit" != "$want_commit" ] || [ "$got_plain" != "$want_plain" ] || [ "$NORMA_REPO_PATH" != "$want_repo" ]; then
      echo "FAIL: $command -> $got_commit $got_plain [$NORMA_REPO_PATH]"
      failures=$((failures + 1))
    fi
  done < <(jq -c '.[]' "$ROOT/tests/cases/commit-commands.json")
  [ "$failures" -eq 0 ]
}

@test "an alias of the git config that stands for commit is a commit that is not plain" {
  local repo="$BATS_TEST_TMPDIR/repo"
  git init -q "$repo"
  git -C "$repo" config alias.ci commit
  git -C "$repo" config alias.cm 'ci -v'
  git -C "$repo" config alias.sh '!f() { git commit "$@"; }; f'
  git -C "$repo" config alias.st status
  local command
  for command in 'ci -m x' 'cm -m x' 'sh -m x'; do
    commit_form "git -C $repo $command"
    [ "$NORMA_IS_COMMIT" = 1 ]
    [ "$NORMA_IS_PLAIN" = 0 ]
  done
  commit_form "git -C $repo st"
  [ "$NORMA_IS_COMMIT" = 0 ]
  commit_form "git -C $repo unknown-thing"
  [ "$NORMA_IS_COMMIT" = 0 ]
}
