# test-everything.sh

Runs the test targets whose watched files have changed, all at once, and stops as soon as one fails. The Git pre-commit hook runs it, so the time it takes is added to each commit.

## Usage

```bash
./scripts/test-everything.sh [--force] [--plan]
```

| Argument | Required | What it does |
| --- | --- | --- |
| `--force` | No | Runs every target that can run on this machine, changed or not. |
| `--plan` | No | Prints the targets that would run, then exits. |

For example, to see what a commit would run:

```bash
./scripts/test-everything.sh --plan
```

The `smoke` target needs `smk` on the `PATH`. `mise install` installs it.

## How it works

1. It builds the release binary from the working tree, so the project tests itself with its own code.
2. It gets the changed targets from `what-changed targets`.
3. It starts all of them at the same time. Each one writes to its own log in a temporary directory under `tmp/`.
4. It records a target's baseline when that target passes.
5. When a target fails, it kills the targets still running, prints the failed target's log and exits with code 1. The stopped targets keep their earlier baselines, so the next run includes them.
