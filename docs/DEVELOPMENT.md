# Development

How to build `what-changed` from source and run its tests. For what the tool does and how to use it, see the [README](../README.md). For the ideas behind it, see [HOW_IT_WORKS.md](HOW_IT_WORKS.md).

## Build it from source

Needs [mise](https://mise.jdx.dev/), which fetches the Zig version set in [`mise.toml`](../mise.toml).

```bash
git clone https://github.com/ashleydavis/what-changed.git
cd what-changed
mise install           # installs Zig, smk and what-changed
zig build release      # bin/x64/linux/what-changed
```

`zig build` on its own puts an unoptimised binary at `zig-out/bin/what-changed`.

## Cross-compiling

Zig cross-compiles without a toolchain per target:

```bash
zig build release -Dtarget=x86_64-linux     # > bin/x64/linux/what-changed
zig build release -Dtarget=aarch64-linux    # > bin/arm64/linux/what-changed
zig build release -Dtarget=x86_64-windows   # > bin/x64/win/what-changed.exe
zig build release -Dtarget=aarch64-windows  # > bin/arm64/win/what-changed.exe
zig build release -Dtarget=x86_64-macos     # > bin/x64/mac/what-changed
zig build release -Dtarget=aarch64-macos    # > bin/arm64/mac/what-changed
```

Those are what a release publishes, and the release workflow builds every one of them from a single Linux runner.

## Tests

The tests run against real temporary directories, real files and real hashing. Every function in the project has unit tests.

```bash
zig build test                        # every unit test, in both modules
zig build                             # compiles the CLI (unoptimised)
zig build release                     # the optimised binary the smoke tests drive
zig build perf                        # benchmarks, fails if a stage blows its budget
./scripts/smoke-tests.sh              # checks against the real CLI process, with smk
./scripts/test-everything.sh          # runs only what changed, all at once, and stops at the first failure
```

## Pre-commit hook

[`.githooks/pre-commit`](../.githooks/pre-commit) runs `test-everything.sh` and refuses the commit when it fails. Turn it on once per clone:

```bash
./scripts/install-hooks.sh
```

## Smoke tests

The smoke tests in [`smoke-tests/`](../smoke-tests) run the release build as a real process and check its exit codes, its output and the files it writes. They run with `smk`, from [smoker](https://github.com/ashleydavis/smoker), which runs each test in a directory of its own and several tests at once. `mise install` installs `smk` from the version in [`mise.toml`](../mise.toml). [`scripts/smoke-tests.sh`](../scripts/smoke-tests.sh) runs the tests with the `smk` on the `PATH`, or the one `SMK` names, and passes its arguments to `smk`:

```bash
zig build release
./scripts/smoke-tests.sh                   # every test
./scripts/smoke-tests.sh platforms init    # the tests named
```

The tests drive the release build rather than a debug one, so what ships is tested rather than trusted. `setup.sh` picks the build for the machine it runs on. Two environment variables change what runs:

| Variable | Value | Why it is set |
| --- | --- | --- |
| `SMK` | The path to `smk` | Names the `smk` to run the tests with, when it is not on the `PATH`. |
| `SMOKE_BINARY` | A path such as `bin/arm64/win/what-changed.exe` | Names the build to test. CI sets it for every platform, because the tests cannot tell Windows on ARM from Windows on x64. |

Test runner directories go in `tmp/smoke-runs/`, and smk keeps the directory of a test that fails there, with its log, for you to look at. Each test's `test.md` says what it checks and why.

## Performance

[performance.md](performance.md) records what a run costs and the budgets `zig build perf` enforces.
