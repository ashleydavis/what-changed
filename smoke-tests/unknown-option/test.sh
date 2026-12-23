#!/usr/bin/env bash
#
# An unknown option fails, names it and exits non-zero.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

run_cli --nosuchoption
expect_failed
expect_output_contains "--nosuchoption"
