#!/usr/bin/env bash
#
# A file that cannot be read is reported with the reason it cannot be read.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

#
# chmod cannot make a file unreadable as root, where it is not enforced, or on Windows, where it
# does not control read access. The file stays readable there and the tool reports it as an
# ordinary added file, so in either case the test passes at once without checking it.
#
if [ "$(id -u)" = "0" ]; then
    echo "SKIP: running as root, where chmod cannot make a file unreadable."
    exit 0
fi
if [ "${OS:-}" = "Windows_NT" ]; then
    echo "SKIP: on Windows, where chmod cannot make a file unreadable."
    exit 0
fi

make_repo
printf '.what-changed/\n' > "$REPO_DIR/.gitignore"
mkdir -p "$REPO_DIR/src"
printf 'targets:\n  - name: unit\n    paths:\n      - src\n' > "$REPO_DIR/what-changed.yaml"
echo "locked" > "$REPO_DIR/src/locked.ts"
chmod 000 "$REPO_DIR/src/locked.ts"

run_repo_cli changes
expect_exit 0
expect_output_contains "src/locked.ts"
expect_output_contains "permission denied"

run_repo_cli changes --output json
expect_exit 0
expect_output_contains "\"reason\""
expect_output_contains "permission denied"
