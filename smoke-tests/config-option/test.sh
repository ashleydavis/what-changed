#!/usr/bin/env bash
#
# --config needs a value, and the value reaches the subcommand.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

run_cli summary --config
expect_failed
expect_output_contains "option '--config <path>' argument missing"

run_cli summary --config definitely-not-here.yaml
expect_failed
expect_output_contains "definitely-not-here.yaml"
