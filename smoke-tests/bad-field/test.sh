#!/usr/bin/env bash
#
# A config with a bad field fails and names the field.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

echo 'targets: []' > "$WORK_DIR/what-changed.yaml"
run_cli summary
expect_failed
expect_output_contains "targets"
