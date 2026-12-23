#!/usr/bin/env bash
#
# A malformed YAML config fails rather than falling back to a default.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

printf 'targets:\n  - name: alpha\n   paths: [bad indent]\n' > "$WORK_DIR/what-changed.yaml"
run_cli summary
expect_failed
expect_output_contains "not valid YAML"
