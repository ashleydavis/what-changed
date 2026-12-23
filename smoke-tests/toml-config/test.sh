#!/usr/bin/env bash
#
# A TOML config is refused rather than parsed.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

printf '[[targets]]\nname = "alpha"\npaths = ["dir-a"]\n' > "$WORK_DIR/what-changed.toml"
run_cli summary --config what-changed.toml
expect_failed
expect_output_contains "unrecognised extension"
