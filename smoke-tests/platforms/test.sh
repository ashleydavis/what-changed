#!/usr/bin/env bash
#
# A target for another platform is never named as affected, and summary says why.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

#
# One target names this machine's platform and one names a platform this machine is not, so the
# same config checks both sides wherever the suite runs.
#
case "$(uname -s)" in
    Linux)  host_platform="linux";  other_platform="darwin" ;;
    Darwin) host_platform="darwin"; other_platform="linux"  ;;
    *)      host_platform="win32";  other_platform="linux"  ;;
esac

make_repo
printf '.what-changed/\n' > "$REPO_DIR/.gitignore"
mkdir -p "$REPO_DIR/src"
echo "original source" > "$REPO_DIR/src/a.ts"
cat > "$REPO_DIR/what-changed.yaml" <<CONFIG
targets:
  - name: unit
    paths:
      - src

  - name: here-only
    paths:
      - src
    platforms:
      - $host_platform

  - name: elsewhere-only
    paths:
      - src
    platforms:
      - $other_platform
CONFIG

run_repo_cli baseline capture
expect_exit 0
echo "changed again" > "$REPO_DIR/src/a.ts"

run_repo_cli targets
expect_exit 0
expect_output_contains "unit"
expect_output_contains "here-only"
expect_output_lacks "elsewhere-only"

run_repo_cli summary
expect_exit 0
expect_output_contains "elsewhere-only: wrong-platform"
expect_output_lacks "elsewhere-only: unchanged"
expect_output_lacks "Watched by no target"

run_repo_cli summary --output json
expect_exit 0
expect_output_contains "\"appliesHere\": false"
expect_output_contains "\"appliesHere\": true"

run_repo_cli targets list
expect_exit 0
expect_output_contains "unit"
expect_output_contains "here-only"
expect_output_lacks "elsewhere-only"

run_repo_cli baseline capture
expect_exit 0

run_repo_cli targets
expect_exit 0
expect_output_lacks "unit"

run_repo_cli targets list
expect_exit 0
expect_output_contains "unit"

run_repo_cli targets list --output json
expect_exit 0
expect_output_contains "\"targets\""
expect_output_contains "unit"
