#!/usr/bin/env bash
#
# With no baseline, summary says so and still lists the files, and targets names every target.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

make_two_target_repo

run_repo_cli summary
expect_exit 0
expect_output_contains "No baseline recorded yet, so every file counts as new"
expect_output_contains "src/a.ts"
expect_output_contains "unit:"

run_repo_cli targets
expect_exit 0
expect_output_contains "unit"
expect_output_contains "documentation"
