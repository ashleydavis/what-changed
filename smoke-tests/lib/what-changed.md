# what-changed.sh

The helpers every what-changed smoke test sources. A test runs the CLI that `setup.sh` copied into the test runner directory, from a directory inside its own test directory, and checks the exit code, what the CLI printed and what it wrote. A failed check prints why, then the CLI's output, and fails the test.

Tests that need no repository run the CLI in a work directory that is not one. Tests that need a repository make one with `make_repo`, which holds the only git command in the tests that changes any state: a `git init` that cannot reach another repository. Read the banner above it before adding a git command to any test. The file sets `GIT_CEILING_DIRECTORIES` to the test's directory, so git never looks for a repository above it, wherever the test runner directory is.

Sourced outside a run of smk, the file prints how to run the tests and exits 2.
