#!/usr/bin/env bash
#
# Capturing a target the config does not name is refused.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

make_two_target_repo

run_repo_cli baseline capture nosuchtarget
expect_failed
expect_output_contains "nosuchtarget"
