# setup.sh

Copies the what-changed build under test into the test runner directory, where every test runs it from. The build is the one `zig build release` makes for this machine, or the one `SMOKE_BINARY` names, as a path relative to the repository root. CI sets `SMOKE_BINARY`, because on Windows the script cannot tell an ARM machine from an x64 one. When the build is missing, setup fails, no test runs, and the error says to build it with `zig build release`.
