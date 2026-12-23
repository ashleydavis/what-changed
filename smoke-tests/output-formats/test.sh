#!/usr/bin/env bash
#
# --output json and --output yaml render the same change as data, and an unknown format is refused.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

make_captured_repo
echo "edited source" > "$REPO_DIR/src/a.ts"

run_repo_cli changes --output json
expect_exit 0
expect_output_contains "\"changed\""
expect_output_contains "src/a.ts"
expect_output_lacks "Changed since the baseline:"

run_repo_cli changes --output yaml
expect_exit 0
expect_output_contains "changed:"
expect_output_contains "src/a.ts"
expect_output_lacks "Changed since the baseline:"

run_repo_cli targets --output json
expect_exit 0
expect_output_contains "\"targets\""
expect_output_contains "unit"

run_repo_cli changes --output xml
expect_failed
expect_output_contains "Unknown --output format"
expect_output_contains "text, json, yaml"
