#!/usr/bin/env bash
#
# Helpers every what-changed smoke test sources. A test runs the real CLI as a real process, from
# a directory inside its own test directory, and checks the exit code, what the CLI printed and
# what it wrote. A failed check prints why, then the CLI's output, and fails the test.
#
# See what-changed.md.
#

if [ -z "${SMK_TEST_DIR:-}" ]; then
    echo "This is one of what-changed's smoke tests. Run it with: scripts/smoke-tests.sh <test name>" >&2
    exit 2
fi

set -euo pipefail

#
# Git stops looking for a repository when it reaches the test directory. Without this, a test
# directory inside a checkout would find that checkout: the tests that run outside a repository
# would read it, and a git command meant for a test's repository could reach it.
#
GIT_CEILING_DIRECTORIES="$(cd "$SMK_TEST_DIR" && pwd -P)"
export GIT_CEILING_DIRECTORIES

#
# The CLI under test, which setup.sh copied into the test runner directory.
#
WHAT_CHANGED="$SMK_RUN_DIR/bin/what-changed"
if [ "${OS:-}" = "Windows_NT" ]; then
    WHAT_CHANGED="$WHAT_CHANGED.exe"
fi

#
# A directory that is not a git repository, where the tests that need no repository run the CLI.
#
WORK_DIR="$SMK_TEST_DIR/work"
mkdir -p "$WORK_DIR"

#
# What the last run of the CLI printed, on stdout and stderr together.
#
OUTPUT_FILE="$SMK_TEST_DIR/cli-output.txt"
: > "$OUTPUT_FILE"

#
# The exit code of the last run of the CLI.
#
LAST_EXIT=0

#
# The test's git repository, which make_repo creates.
#
REPO_DIR="$SMK_TEST_DIR/repo"

#
# Prints why the test failed, then what the last run of the CLI printed, and exits 1.
#
fail() {
    echo "FAIL: $*" >&2
    echo "--- output of the last what-changed run:" >&2
    cat "$OUTPUT_FILE" >&2 || true
    exit 1
}

#
# Prints that a check passed, so the test's log reads as a list of what it checked.
#
pass() {
    echo "PASS: $*"
}

#
# Runs the CLI in directory $1 with the remaining arguments, recording its exit code and output.
# The output is printed as well, so the test's log shows every run.
#
run_cli_in() {
    local directory="$1"
    shift
    echo "\$ what-changed $*"
    set +e
    (cd "$directory" && "$WHAT_CHANGED" "$@") > "$OUTPUT_FILE" 2>&1
    LAST_EXIT=$?
    set -e
    cat "$OUTPUT_FILE"
}

#
# Runs the CLI in the work directory, which is not a git repository.
#
run_cli() {
    run_cli_in "$WORK_DIR" "$@"
}

#
# Runs the CLI in the test's repository.
#
run_repo_cli() {
    run_cli_in "$REPO_DIR" "$@"
}

#
# Checks the CLI exited with code $1.
#
expect_exit() {
    if [ "$LAST_EXIT" != "$1" ]; then
        fail "expected exit code $1, got $LAST_EXIT"
    fi
    pass "exit code $1"
}

#
# Checks the CLI exited with any code but 0.
#
expect_failed() {
    if [ "$LAST_EXIT" = "0" ]; then
        fail "expected a non-zero exit, got 0"
    fi
    pass "exited non-zero ($LAST_EXIT)"
}

#
# Checks the CLI's output contains the text $1. The `--` stops grep reading text that starts with
# a dash, such as an option name, as one of its own options.
#
expect_output_contains() {
    if ! grep -qF -- "$1" "$OUTPUT_FILE"; then
        fail "expected the output to mention \"$1\""
    fi
    pass "output mentions \"$1\""
}

#
# Checks the CLI's output does not contain the text $1.
#
expect_output_lacks() {
    if grep -qF -- "$1" "$OUTPUT_FILE"; then
        fail "expected the output not to mention \"$1\""
    fi
    pass "output does not mention \"$1\""
}

#
# Checks the CLI printed something.
#
expect_output_not_empty() {
    if [ ! -s "$OUTPUT_FILE" ]; then
        fail "expected some output, got none"
    fi
    pass "output is not empty"
}

#
# Checks the file $1 exists.
#
expect_file_exists() {
    if [ ! -f "$1" ]; then
        fail "expected $1 to exist"
    fi
    pass "$1 exists"
}

#
# Checks the file $1 contains the text $2, which is not the same as the CLI printing it.
#
expect_file_contains() {
    if [ ! -f "$1" ] || ! grep -qF -- "$2" "$1"; then
        fail "expected $1 to contain \"$2\""
    fi
    pass "$1 contains \"$2\""
}

#
# Writes a valid YAML config into the work directory.
#
write_config() {
    cat > "$WORK_DIR/what-changed.yaml" <<'CONFIG'
targets:
  - name: alpha
    paths:
      - dir-a
CONFIG
}

####################################################################################################
#
# READ THIS BEFORE ADDING ANY GIT COMMAND TO THE TESTS.
#
# The `git init` marked below is the only git command in the tests that changes any state. There is
# no `git add`, no `git commit`, no `git config`, no `git checkout`, and none may ever be added. An
# earlier version of the tests ran `git init` and `git add -A` in a directory it believed was a
# throwaway, those commands landed on the real repository instead, and its branch pointer and index
# were overwritten with the test's fixture.
#
# None of the rest is needed, because the tool lists files with
# `git ls-files --cached --others --exclude-standard`. `--others` lists untracked files, so a
# repository with no commits and no staged files already gives the tool everything it reads. Files are
# made by plain writes and are never staged.
#
# Four things make the one command safe:
#
# 1. REPO_DIR is inside the test's own directory, which smk made for this test alone. `pwd -P`
#    resolves symlinks first, so the check in 4 cannot fail on macOS, where the temporary directory
#    is under a symlinked /var.
# 2. GIT_CEILING_DIRECTORIES, set above, stops git searching above the test directory.
# 3. `git init` runs with GIT_DIR and GIT_WORK_TREE both set. With both set, git uses exactly those
#    paths and does not search upward for an enclosing repository at all.
# 4. make_repo then asks git where the repository is and fails the test unless the answer is
#    REPO_DIR.
#
# Everything after that runs the CLI, which only ever calls `git ls-files`: read-only.
#
####################################################################################################

#
# Makes the test's repository at REPO_DIR, empty, with no commits.
#
make_repo() {
    mkdir -p "$REPO_DIR"
    REPO_DIR="$(cd "$REPO_DIR" && pwd -P)"

    # vvv THE ONLY STATE-CHANGING GIT COMMAND IN THE TESTS vvv
    GIT_DIR="$REPO_DIR/.git" GIT_WORK_TREE="$REPO_DIR" git init --quiet
    # ^^^ THE ONLY STATE-CHANGING GIT COMMAND IN THE TESTS ^^^

    local actual_toplevel
    actual_toplevel="$(cd "$REPO_DIR" && git rev-parse --show-toplevel)"

    #
    # On Windows git answers with a Windows path (C:/Users/...) while pwd gives the POSIX form
    # (/c/Users/...). cygpath, which ships with Git for Windows, converts git's answer so the two
    # compare. It does not exist elsewhere, so this is skipped there.
    #
    if command -v cygpath > /dev/null 2>&1; then
        actual_toplevel="$(cygpath -u "$actual_toplevel")"
    fi

    if [ "$actual_toplevel" != "$REPO_DIR" ]; then
        echo "ABORTING: expected the repository at $REPO_DIR but git reports $actual_toplevel." >&2
        echo "Refusing to run any check rather than risk touching a real repository." >&2
        exit 1
    fi
}

#
# Makes the test's repository with two targets, unit watching src and documentation watching
# documentation, a source file, a document and a markdown file the config ignores. The .gitignore
# keeps the tool's cache out of the file listing, as the README tells users to; without it every run
# would see its own last run as a change.
#
make_two_target_repo() {
    make_repo

    cat > "$REPO_DIR/what-changed.yaml" <<'CONFIG'
ignore:
  - .md

targets:
  - name: unit
    paths:
      - src

  - name: documentation
    paths:
      - documentation
CONFIG

    printf '.what-changed/\n' > "$REPO_DIR/.gitignore"

    mkdir -p "$REPO_DIR/src" "$REPO_DIR/documentation"
    echo "original source" > "$REPO_DIR/src/a.ts"
    echo "original docs" > "$REPO_DIR/documentation/guide.txt"
    echo "notes" > "$REPO_DIR/src/notes.md"
}

#
# Makes the two target repository and captures its baseline, so the test starts with no
# changes.
#
make_captured_repo() {
    make_two_target_repo
    run_repo_cli baseline capture
    expect_exit 0
}
