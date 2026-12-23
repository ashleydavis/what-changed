#!/usr/bin/env bash
#
# A changed file no target watches is called out separately.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

make_captured_repo
mkdir -p "$REPO_DIR/stray"
echo "stray" > "$REPO_DIR/stray/thing.ts"

run_repo_cli summary
expect_exit 0
expect_output_contains "Watched by no target"
expect_output_contains "stray/thing.ts"
