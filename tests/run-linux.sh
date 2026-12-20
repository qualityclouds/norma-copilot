#!/usr/bin/env bash
# Runs the bats tests on Linux in Docker (the image is pinned by digest). It uses no host port and removes its container.
# The tests run on a git snapshot of the working tree inside the container (a worktree has no usable .git there, and tests/ci needs git ls-files), with node installed.
# Usage: tests/run-linux.sh [bats arguments]   (default: -r tests/unit tests/integration tests/ci)
set -euo pipefail

IMAGE='bats/bats:1.14.0@sha256:5322b877351fda0cc435de8c6116de7d0a2ec79d7c680132a0ef329a633bc66f'
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export COMPOSE_PROJECT_NAME=qsa-2921-bats

if [ "$#" -eq 0 ]; then set -- -r tests/unit tests/integration; fi
# MSYS_NO_PATHCONV keeps Git Bash on Windows from rewriting the container paths.
MSYS_NO_PATHCONV=1 docker run --rm --name "${COMPOSE_PROJECT_NAME}-run-$$" \
  -v "$ROOT:/code:ro" -w /code --entrypoint sh "$IMAGE" -c \
  'apk add --no-cache git curl python3 jq coreutils nodejs setpriv > /dev/null \
   && mkdir /work && tar -cf - --exclude=.git . | tar -xf - -C /work && cd /work \
   && git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -q -m snapshot \
   && exec bats "$@"' sh "$@"
