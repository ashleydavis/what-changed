#!/usr/bin/env bash
#
# Run outside a git repository, the CLI fails and names git.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

write_config
run_cli summary
expect_failed
expect_output_contains "git ls-files failed"
