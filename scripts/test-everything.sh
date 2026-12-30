#!/usr/bin/env bash
#
# Runs the test targets whose watched files have changed since they last passed, all at once. Stops
# the moment one fails, because one failure is enough to refuse a commit.
#
# what-changed picks the targets. It is the release locked in mise.toml rather than a build of the
# working tree, so a bug being written into the tool cannot skip the tests that would catch it.
#
# Options:
#   --force     Run every target that can run on this machine, changed or not.
#   --plan      Print the targets that would run, then exit.
#
set -euo pipefail

FORCE=false
PLAN_ONLY=false
for ARGUMENT in "$@"; do
    case "$ARGUMENT" in
        --force)
            FORCE=true
            ;;
        --plan)
            PLAN_ONLY=true
            ;;
        *)
            echo "Unknown option \"$ARGUMENT\". Known options: --force, --plan." >&2
            exit 1
            ;;
    esac
done

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

#
# Runs the given command, through mise when it is installed, so zig, smk and what-changed are the
# versions mise.toml sets.
#
run_tool() {
    if command -v mise > /dev/null 2>&1; then
        mise exec -- "$@"
    else
        "$@"
    fi
}

#
# Runs the target named by the first argument and returns its exit code.
#
run_target() {
    case "$1" in
        compile)
            run_tool zig build
            ;;
        test)
            run_tool zig build test
            ;;
        smoke)
            # The smoke tests drive the release build, so it is built from the working tree first.
            run_tool zig build release && run_tool ./scripts/smoke-tests.sh
            ;;
        perf)
            run_tool zig build perf
            ;;
        *)
            echo "Target \"$1\" is in what-changed.yaml but has no command. Add it to run_target in scripts/test-everything.sh." >&2
            return 1
            ;;
    esac
}

#
# Runs the target named by the first argument and records its baseline when it passes. The capture
# names the target because a bare `baseline capture` records every target, including any that failed.
#
run_and_capture() {
    run_target "$1" && run_tool what-changed baseline capture "$1"
}

# Asked in an assignment of its own, so a failure of what-changed stops the script instead of
# reading as an empty list.
if [ "$FORCE" = true ]; then
    TARGET_LINES="$(run_tool what-changed targets list)"
else
    TARGET_LINES="$(run_tool what-changed targets)"
fi

if [ -z "$TARGET_LINES" ]; then
    echo "Nothing to run: no target has changed since it last passed. Use --force to run every target."
    exit 0
fi

# The targets to run, each one a name run_target knows.
TARGETS=()
while IFS= read -r LINE; do
    TARGETS+=("$LINE")
done <<< "$TARGET_LINES"

if [ "$PLAN_ONLY" = true ]; then
    echo "Would run: ${TARGETS[*]}"
    exit 0
fi

#
# Kills the process with the given pid and everything it started. Killing only the target's own
# shell would leave the compiler or test runner under it working after this script has exited.
#
kill_tree() {
    local parent_pid="$1"
    local child_pid
    for child_pid in $(pgrep -P "$parent_pid"); do
        kill_tree "$child_pid"
    done
    # A process that finished before the signal reached it is already stopped, which is the aim.
    kill -TERM "$parent_pid" 2>/dev/null || true
}

# The pid of each target's background shell, in the same order as TARGETS.
TARGET_PIDS=()

# How each target stands, in the same order as TARGETS: running, passed or failed.
TARGET_STATUSES=()

# A directory for each run, so two runs at once keep separate logs.
mkdir -p "$PROJECT_DIR/tmp"
LOG_DIR="$(mktemp -d "$PROJECT_DIR/tmp/test-everything.XXXXXX")"

#
# Kills the targets still running and removes the logs. Runs on every exit, Ctrl+C included, so no
# target outlives this script.
#
stop_targets() {
    local index
    for index in "${!TARGET_PIDS[@]}"; do
        if [ "${TARGET_STATUSES[$index]}" = "running" ]; then
            kill_tree "${TARGET_PIDS[$index]}"
        fi
    done
    # Bash reports each killed job on stderr here. The results already list them as stopped.
    wait 2>/dev/null
    rm -rf "$LOG_DIR"
}
trap stop_targets EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

echo "Running at once: ${TARGETS[*]}"
for TARGET_NAME in "${TARGETS[@]}"; do
    run_and_capture "$TARGET_NAME" > "$LOG_DIR/$TARGET_NAME.log" 2>&1 < /dev/null &
    TARGET_PIDS+=("$!")
    TARGET_STATUSES+=("running")
done

#
# Looks at each target in turn until all have passed or one has failed. `wait -n` would do this
# directly, but it needs bash 4.3 and macOS ships 3.2.
#
FAILED_TARGET=""
RUNNING_COUNT=${#TARGETS[@]}
while [ "$RUNNING_COUNT" -gt 0 ] && [ -z "$FAILED_TARGET" ]; do
    sleep 0.2
    for INDEX in "${!TARGETS[@]}"; do
        if [ "${TARGET_STATUSES[$INDEX]}" != "running" ] || kill -0 "${TARGET_PIDS[$INDEX]}" 2>/dev/null; then
            continue
        fi
        RUNNING_COUNT=$((RUNNING_COUNT - 1))
        if wait "${TARGET_PIDS[$INDEX]}"; then
            TARGET_STATUSES[$INDEX]="passed"
            echo "PASS  ${TARGETS[$INDEX]}"
        else
            TARGET_STATUSES[$INDEX]="failed"
            FAILED_TARGET="${TARGETS[$INDEX]}"
            echo "FAIL  $FAILED_TARGET"
            break
        fi
    done
done

if [ -n "$FAILED_TARGET" ]; then
    for INDEX in "${!TARGETS[@]}"; do
        if [ "${TARGET_STATUSES[$INDEX]}" = "running" ]; then
            echo "STOP  ${TARGETS[$INDEX]} (stopped because $FAILED_TARGET failed)"
        fi
    done
    echo "" >&2
    echo "=== Output of $FAILED_TARGET ===" >&2
    cat "$LOG_DIR/$FAILED_TARGET.log" >&2
    exit 1
fi

echo "All targets passed."
