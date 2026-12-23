#!/usr/bin/env bash
#
# --version, -v and the version subcommand say which build this is.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

run_cli --version
expect_exit 0
expect_output_not_empty

run_cli -v
expect_exit 0
expect_output_not_empty

run_cli version
expect_exit 0
expect_output_contains "what-changed"

run_cli version --output json
expect_exit 0
expect_output_contains "\"version\""
expect_output_contains "\"commitHash\""
