#!/usr/bin/env bash
#
# With no config file the CLI fails and lists every name it looked for.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

run_cli summary
expect_exit 1
expect_output_contains "what-changed.yaml"
expect_output_contains "what-changed.yml"
expect_output_contains "what-changed.json"
