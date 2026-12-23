#!/usr/bin/env bash
#
# init sets an empty project up, and a second init says it is already set up.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

init_dir="$SMK_TEST_DIR/init-project"
mkdir -p "$init_dir"

run_cli_in "$init_dir" init
expect_exit 0
expect_output_contains "what-changed.yaml"
expect_output_contains ".gitignore"
expect_file_exists "$init_dir/what-changed.yaml"
expect_file_exists "$init_dir/.gitignore"
expect_file_contains "$init_dir/.gitignore" ".what-changed/"

run_cli_in "$init_dir" init
expect_exit 0
expect_output_contains "already has a what-changed config"
expect_output_contains "already ignores"
