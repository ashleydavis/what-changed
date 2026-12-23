#!/usr/bin/env bash
#
# An added file is reported under its target.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

make_captured_repo
echo "brand new" > "$REPO_DIR/src/b.ts"

run_repo_cli summary
expect_exit 0
expect_output_contains "src/b.ts"
