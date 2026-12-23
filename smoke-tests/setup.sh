#!/usr/bin/env bash
#
# Copies the what-changed build under test into SMK_RUN_DIR/bin, where every test runs it from.
# The tests drive the optimised build `zig build release` makes, because that is what ships.
#
# SMOKE_BINARY, a path relative to the repository root, names the build outright. CI sets it,
# because on Windows this script cannot tell an ARM machine from an x64 one. Without it the build
# is picked from the platform this runs on. Windows is picked out by the OS variable it sets,
# rather than by uname, which reports the shell emulating a POSIX system rather than the system
# underneath.
#
set -euo pipefail

project_dir="$(cd "$SMK_SUITE_DIR/.." && pwd)"

if [ -n "${SMOKE_BINARY:-}" ]; then
    binary_path="$project_dir/$SMOKE_BINARY"
elif [ "${OS:-}" = "Windows_NT" ]; then
    binary_path="$project_dir/bin/x64/win/what-changed.exe"
elif [ "$(uname -s)" = "Darwin" ]; then
    if [ "$(uname -m)" = "arm64" ]; then
        binary_path="$project_dir/bin/arm64/mac/what-changed"
    else
        binary_path="$project_dir/bin/x64/mac/what-changed"
    fi
elif [ "$(uname -m)" = "aarch64" ]; then
    binary_path="$project_dir/bin/arm64/linux/what-changed"
else
    binary_path="$project_dir/bin/x64/linux/what-changed"
fi

if [ ! -x "$binary_path" ]; then
    echo "No executable at $binary_path. Build it first with 'zig build release'." >&2
    exit 1
fi

target_name="what-changed"
if [ "${OS:-}" = "Windows_NT" ]; then
    target_name="what-changed.exe"
fi

mkdir -p "$SMK_RUN_DIR/bin"
cp "$binary_path" "$SMK_RUN_DIR/bin/$target_name"
chmod +x "$SMK_RUN_DIR/bin/$target_name"
echo "Testing $binary_path."
