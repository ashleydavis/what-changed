#!/usr/bin/env bash
#
# Runs what-changed's smoke tests, in smoke-tests/, with smk from smoker. The tests drive the
# optimised build `zig build release` makes, which has to be built first.
#
# smk is the one named by SMK, or the one on the PATH. Arguments go to smk as they are, so with
# none every test runs, and with test names only those run.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

smk="${SMK:-smk}"
if ! command -v "$smk" > /dev/null 2>&1; then
    echo "No smk at \"$smk\". Put smoker's smk on the PATH, or set SMK to its path." >&2
    exit 1
fi

#
# Test runner directories, and the files of failed tests, go in the repository's tmp/. The tests
# stop git searching above their own directories, so a test's repository never finds this one.
#
export TMPDIR="$REPO_DIR/tmp/smoke-runs"
mkdir -p "$TMPDIR"

#
# The `+` form expands an empty array to nothing; bash 3.2, which macOS ships, treats a plain
# expansion of an empty array as an unset variable under `set -u`.
#
arguments=("$@")
exec "$smk" --suite "$REPO_DIR/smoke-tests" ${arguments[@]+"${arguments[@]}"}
