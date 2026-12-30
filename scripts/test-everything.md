# test-everything.sh

Runs the test targets whose watched files have changed since they last passed, all at once, and stops as soon as one fails. The Git pre-commit hook runs it before each commit.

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

It needs `zig`, `smk` and `what-changed`. `mise install` installs all three.

## How it works

1. It gets the changed targets from `what-changed targets`. [`what-changed.yaml`](../what-changed.yaml) lists the files each target watches.
2. It starts all of them at the same time. Each one writes to its own log in a temporary directory under `tmp/`.
3. It records a target's baseline when that target passes.
4. When a target fails, it kills the targets still running, prints the failed target's log and exits with code 1. The stopped targets keep their earlier baselines, so the next run includes them.

The `what-changed` it runs is the release locked in [`mise.toml`](../mise.toml), not a build of the working tree. A bug being written into the tool then cannot skip the tests that would catch it.
