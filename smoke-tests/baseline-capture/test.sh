#!/usr/bin/env bash
#
# baseline capture records the tree, after which no file has changed.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

make_two_target_repo

run_repo_cli baseline capture
expect_exit 0
expect_output_contains "Captured the baseline for"

run_repo_cli summary
expect_exit 0
expect_output_contains "No files have changed since the baseline"

run_repo_cli targets
expect_exit 0
expect_output_lacks "unit"
