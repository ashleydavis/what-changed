#!/usr/bin/env bash
#
# A config with an unrecognised extension is refused rather than guessed at.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

write_config
echo 'targets: []' > "$WORK_DIR/what-changed.conf"
run_cli summary --config what-changed.conf
expect_failed
expect_output_contains "unrecognised extension"
