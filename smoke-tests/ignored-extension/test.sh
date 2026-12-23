#!/usr/bin/env bash
#
# A changed file with an ignored extension is never reported.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

make_captured_repo
echo "edited notes" > "$REPO_DIR/src/notes.md"

run_repo_cli summary
expect_exit 0
expect_output_lacks "notes.md"
