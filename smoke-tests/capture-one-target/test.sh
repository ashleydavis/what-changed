#!/usr/bin/env bash
#
# Capturing one target leaves every other target still affected.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

make_captured_repo
echo "changed for both" > "$REPO_DIR/src/a.ts"
echo "changed for both" > "$REPO_DIR/documentation/guide.txt"

run_repo_cli baseline capture unit
expect_exit 0
expect_output_contains "unit"
expect_output_lacks "documentation"

run_repo_cli targets
expect_exit 0
expect_output_contains "documentation"
expect_output_lacks "unit"
