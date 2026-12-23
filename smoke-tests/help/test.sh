#!/usr/bin/env bash
#
# --help, or no subcommand at all, prints the usage text and reports no changes.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

run_cli --help
expect_exit 0
expect_output_contains "init"
expect_output_contains "summary"
expect_output_contains "changes"
expect_output_contains "targets"
expect_output_contains "baseline"
expect_output_contains "cache"

run_cli
expect_exit 0
expect_output_contains "Usage: what-changed"
expect_output_contains "summary"
expect_output_lacks "Changed since the baseline"
