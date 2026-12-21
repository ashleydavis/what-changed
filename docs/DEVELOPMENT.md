# Development

How to build `what-changed` from source and run its tests. For what the tool does and how to use it, see the [README](../README.md). For the ideas behind it, see [HOW_IT_WORKS.md](HOW_IT_WORKS.md).

## Build it from source

Needs [mise](https://mise.jdx.dev/), which fetches the Zig version set in [`mise.toml`](../mise.toml).

```bash
git clone https://github.com/ashleydavis/what-changed.git
cd what-changed
mise install           # installs the pinned Zig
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
./scripts/smoke-tests.sh --binary     # checks against the real CLI process
./scripts/test-everything.sh          # runs only what changed, then moves the baseline
```

[`scripts/smoke-tests.sh`](../scripts/smoke-tests.sh) drives the compiled executable rather than the source, which is why it is run with `--binary`: what ships gets tested rather than trusted.

It picks the binary for the machine it runs on. To drive a different build, set `SMOKE_BINARY` to its path relative to the repository root:

| Variable | Value | Why it is set |
| --- | --- | --- |
| `SMOKE_BINARY` | A path such as `bin/arm64/win/what-changed.exe` | Names the build to test. CI sets it for every platform, because the script cannot tell Windows on ARM from Windows on x64. |

## Performance

[performance.md](performance.md) records what a run costs and the budgets `zig build perf` enforces.
