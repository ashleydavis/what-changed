#!/usr/bin/env bash
#
# init never overwrites a config, and still adds the ignore line.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

init_dir="$SMK_TEST_DIR/init-existing"
mkdir -p "$init_dir"
printf 'targets:\n  - name: recognisable\n    paths:\n      - src\n' > "$init_dir/what-changed.yaml"

run_cli_in "$init_dir" init
expect_exit 0
expect_file_contains "$init_dir/what-changed.yaml" "recognisable"
expect_file_contains "$init_dir/.gitignore" ".what-changed/"
