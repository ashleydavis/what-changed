#!/usr/bin/env bash
#
# A fresh baseline capture clears every change back to unchanged.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

make_captured_repo
echo "edited source" > "$REPO_DIR/src/a.ts"
echo "brand new" > "$REPO_DIR/src/b.ts"

run_repo_cli baseline capture
expect_exit 0

run_repo_cli summary
expect_exit 0
expect_output_contains "No files have changed since the baseline"
