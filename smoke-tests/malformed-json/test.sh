#!/usr/bin/env bash
#
# A malformed JSON config fails and names JSON, not YAML.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

echo "{ not json" > "$WORK_DIR/what-changed.json"
run_cli summary
expect_failed
expect_output_contains "not valid JSON"
