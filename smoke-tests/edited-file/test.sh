#!/usr/bin/env bash
#
# An edited file is reported under the target that watches it, and only that target.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

make_captured_repo
echo "edited source" > "$REPO_DIR/src/a.ts"

run_repo_cli summary
expect_exit 0
expect_output_contains "unit: 1 changed"
expect_output_contains "documentation: unchanged"
expect_output_contains "src/a.ts"

run_repo_cli targets
expect_exit 0
expect_output_contains "unit"
expect_output_lacks "documentation"

run_repo_cli changes
expect_exit 0
expect_output_contains "Changed since the baseline:"
expect_output_contains "src/a.ts"
expect_output_lacks "unit:"

run_repo_cli summary
expect_exit 0
expect_output_contains "src/a.ts"
