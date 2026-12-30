#!/usr/bin/env bash

# Runs only the test targets whose watched paths have changed, all at once, and stops the moment one
# of them fails.
#
# what-changed decides, this runs. The two jobs are deliberately separate: what-changed reports and
# records, it never spawns anything, so there is exactly one place (this file) that knows how to turn
# a target name into a command.
#
# The flow:
#   1. Ask what-changed which targets have changes, via `targets`, which prints one name per line.
#   2. Start all of those at the same time, each writing its output to a log file of its own.
#   3. Record each target's baseline, but only as that target passes.
#
# Step 3 is the part that matters. Recording after a failure would mark a broken tree as tested, and
# the next run would report nothing to do.
#
# When a target fails, the targets still running are killed, because one failure is enough to refuse
# a commit. The failed target's output is printed in full.
#
# Options:
#   --force     Run every target regardless of what changed.
#   --plan      Print which targets would run, and run nothing.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_DIR"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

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
            echo "Unknown option \"$ARGUMENT\". Known options: --force, --plan."
            exit 1
            ;;
    esac
done

# Goes through mise when it is available, so the pinned Zig version is used rather than whatever
# happens to be first on PATH.
zig_run() {
    if command -v mise >/dev/null 2>&1; then
        mise exec -- zig "$@"
    else
        zig "$@"
    fi
}

# The binary the smoke tests drive and this script asks. Rebuilt from the working tree every time,
# so this always reflects the code in front of you rather than whatever was last built. That matters
# most here: this script is how the project tests itself.
BINARY="$PROJECT_DIR/bin/x64/linux/what-changed"
case "$(uname -s)" in
    Darwin)
        if [ "$(uname -m)" = "arm64" ]; then
            BINARY="$PROJECT_DIR/bin/arm64/mac/what-changed"
        else
            BINARY="$PROJECT_DIR/bin/x64/mac/what-changed"
        fi
        ;;
esac

echo -e "${BLUE}=== Building what-changed ===${NC}"
zig_run build release

what_changed() {
    "$BINARY" "$@"
}

# Runs one named target.
run_target() {
    local name="$1"
    case "$name" in
        compile)
            zig_run build
            ;;
        test)
            zig_run build test
            ;;
        smoke)
            ./scripts/smoke-tests.sh
            ;;
        perf)
            zig_run build perf
            ;;
        *)
            echo -e "${RED}Target \"$name\" is in what-changed.yaml but this script does not know how to run it.${NC}"
            echo -e "${RED}Add it to the case statement in scripts/test-everything.sh.${NC}"
            return 1
            ;;
    esac
}

if [ "$FORCE" = true ]; then
    # "targets list" is every target the config declares that can run on this machine. Asking rather
    # than keeping a list here is what stops --force from running a target whose toolchain this
    # platform does not have.
    #
    # Asked in an assignment of its own, so a failure stops the script. Inside the here-string it
    # would go unseen and leave the list empty.
    #
    LISTED_TARGETS="$(what_changed targets list)"
    TARGETS=()
    while IFS= read -r LINE; do
        if [ -n "$LINE" ]; then
            TARGETS+=("$LINE")
        fi
    done <<< "$LISTED_TARGETS"
    echo -e "${YELLOW}--force given, running every target that can run here.${NC}"
else
    # read -r with a here-string keeps this to one subshell and no temporary file. An empty list
    # leaves TARGETS empty, which is the "nothing changed" case. The targets are asked for in an
    # assignment of their own, so a failure stops the script rather than reading as that case.
    CHANGED_TARGETS="$(what_changed targets)"
    TARGETS=()
    while IFS= read -r LINE; do
        if [ -n "$LINE" ]; then
            TARGETS+=("$LINE")
        fi
    done <<< "$CHANGED_TARGETS"
fi

if [ ${#TARGETS[@]} -eq 0 ]; then
    echo -e "${GREEN}Nothing to run: nothing has changed since the last baseline.${NC}"
    echo "Use --force to run everything anyway."
    exit 0
fi

echo -e "${YELLOW}Targets to run: ${TARGETS[*]}${NC}"

if [ "$PLAN_ONLY" = true ]; then
    echo "--plan given, running nothing."
    exit 0
fi

#
# Runs the target named by the first argument and records its baseline when it passes, so a target
# is only ever marked as tested by a run that passed it.
#
# Names the target in the capture because a bare `baseline capture` records every target in the
# config, including the ones this run never touched.
#
run_and_capture() {
    run_target "$1" && what_changed baseline capture "$1"
}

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
    # Bash reports each killed job on stderr here. The summary already lists them as stopped.
    wait 2>/dev/null
    rm -rf "$LOG_DIR"
}

# A directory for each run, so two runs at once keep separate logs.
mkdir -p "$PROJECT_DIR/tmp"
LOG_DIR="$(mktemp -d "$PROJECT_DIR/tmp/test-everything.XXXXXX")"
trap stop_targets EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

for TARGET_NAME in "${TARGETS[@]}"; do
    run_and_capture "$TARGET_NAME" > "$LOG_DIR/$TARGET_NAME.log" 2>&1 < /dev/null &
    TARGET_PIDS+=("$!")
    TARGET_STATUSES+=("running")
done

#
# Checks each target in turn until all have passed or one has failed. `wait -n` would do this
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
            echo -e "${GREEN}PASS${NC}  ${TARGETS[$INDEX]}"
        else
            TARGET_STATUSES[$INDEX]="failed"
            FAILED_TARGET="${TARGETS[$INDEX]}"
            echo -e "${RED}FAIL${NC}  $FAILED_TARGET"
            break
        fi
    done
done

if [ -n "$FAILED_TARGET" ]; then
    for INDEX in "${!TARGETS[@]}"; do
        if [ "${TARGET_STATUSES[$INDEX]}" = "running" ]; then
            echo -e "${YELLOW}STOP${NC}  ${TARGETS[$INDEX]} (stopped because $FAILED_TARGET failed)"
        fi
    done
    echo "" >&2
    echo -e "${RED}=== Output of $FAILED_TARGET ===${NC}" >&2
    cat "$LOG_DIR/$FAILED_TARGET.log" >&2
    exit 1
fi

echo ""
echo -e "${GREEN}All targets passed: ${TARGETS[*]}${NC}"
