#!/usr/bin/env bash
#
# Captures running at the same time all succeed, and none of them is lost.
#
source "$SMK_SUITE_DIR/lib/what-changed.sh"

parallel_targets="p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 p12"

make_repo
printf '.what-changed/\n' > "$REPO_DIR/.gitignore"
mkdir -p "$REPO_DIR/src"
echo "original source" > "$REPO_DIR/src/a.ts"
{
    echo "targets:"
    for target in $parallel_targets; do
        echo "  - name: $target"
        echo "    paths:"
        echo "      - src"
    done
} > "$REPO_DIR/what-changed.yaml"

run_repo_cli baseline reset
expect_exit 0

#
# Each capture is a process of its own, started without waiting, so they overlap. Their exit codes
# come back through files, because a background subshell cannot return one. set +e inside the
# subshell lets a capture that fails record its exit code rather than end the subshell first.
#
parallel_dir="$SMK_TEST_DIR/parallel"
mkdir -p "$parallel_dir"
for target in $parallel_targets; do
    (
        set +e
        cd "$REPO_DIR"
        "$WHAT_CHANGED" baseline capture "$target" > "$parallel_dir/$target.log" 2>&1
        echo "$?" > "$parallel_dir/$target.exit"
    ) &
done
wait

failed_targets=""
for target in $parallel_targets; do
    if [ ! -f "$parallel_dir/$target.exit" ] || [ "$(cat "$parallel_dir/$target.exit")" != "0" ]; then
        failed_targets="$failed_targets $target"
    fi
done
if [ -n "$failed_targets" ]; then
    cat "$parallel_dir"/*.log > "$OUTPUT_FILE"
    fail "these captures exited non-zero:$failed_targets"
fi
pass "every concurrent capture exited 0"

run_repo_cli baseline show
expect_exit 0
expect_output_contains "12 target(s) captured:"
for target in $parallel_targets; do
    expect_output_contains "$target:"
done

run_repo_cli targets
expect_exit 0
for target in $parallel_targets; do
    expect_output_lacks "$target"
done
