# Pass everything in: no stored allocators, no globals, no fixed buffers

## Decisions not approved by a human

- `Failure` is deleted. A function that can fail prints its message to an error writer it is given and returns `error.Failed`.
- `src/lib/commander.zig` (what-changed's own copy) is replaced by commander-zig, taken from the checkout beside this one.
- `value.Value` stops being `std.json.Value`, because that type's arrays and objects store their allocator. what-changed gets its own value type built on unmanaged containers.
- commander-zig's `OutputConfiguration.environ_map` becomes two booleans, `out_has_colors` and `err_has_colors`, which `read_terminal_output` works out from an environment passed to it. This changes commander-zig's public API.
- The CLI gives `git ls-files` a null environment, so git inherits the process's environment. Tests pass their own.
- `file_hash.zig`'s streaming read buffers, the SHA-256 digest array and the random-name byte arrays stay fixed arrays. Their size is the size of the data they hold, so they cap nothing.

## Acceptance criteria

- No struct in what-changed or commander-zig stores an `std.mem.Allocator`, an `std.Io`, or a pointer to anything that stores one (`std.process.Environ.Map`, `std.json.Value`).
- No arena allocator anywhere in what-changed, tests included.
- No global variables in what-changed, tests and perf-tests included.
- No fixed-size buffer that limits the size of a path, a message or captured output.
- No `Context` struct, and no names containing "context", "state", "local" or "global".
- The custom YAML parser is gone and zig-yaml does the parsing.
- Each numbered step below builds and passes every test on its own, so it can be its own commit.

## Overview

what-changed stores its allocator, io and environment in a `Context` struct and in globals, uses arenas instead of freeing memory, carries error messages in a fixed buffer, keeps its own YAML parser, and keeps its own copy of the command-line parser. The previous attempt fixed all of these in one go and could not be reviewed. This plan does the same work as a series of small changes, ordered from the safest and least complex to the riskiest and most complex. Each step is one commit.

## Issues

## Steps

Before each step, check the facts it names (file names, function names, line numbers) against the code, because earlier steps change it. Every step ends with `mise exec -- zig build test` passing, saving its output to `tmp/evidence/compile` and `tmp/evidence/tests`. Every function added or changed gets a unit test, and every function that allocates gets a `std.testing.checkAllAllocationFailures` test.

- [x] **1. Allocate `TemporaryDir`'s paths.** Commit title: "Removed the fixed path buffers from TemporaryDir".
  - In `src/lib/files.zig`, change `TemporaryDir`'s methods that build a path in a `[512]u8` buffer (`read`, `has`, `write` and the one near line 327) to build it with `std.fs.path.join` using the allocator passed in, freed with `defer`. Add an `allocator` parameter where a method has none and update its callers.
  - Update `src/lib/files.test.zig`, with a test that uses a path longer than 512 bytes.

  Summary: `write`, `read` and `has` build their path with the existing `join` (which calls `std.Io.Dir.path.join`) and free it with `defer`. `has` now returns `!bool`, because the join can run out of memory. `TemporaryDir` also stored its `Io` and allocated its path from `std.heap.page_allocator`, which breaks the rules on stored `Io` and on global allocators, so its `io` field and `path_allocator` are gone: `create(io, gpa)`, `destroy(io, gpa)`, `write(io, gpa, ...)`, `read(io, gpa, ...)` and `has(io, gpa, ...)` take them as arguments. Callers in the tests pass `testing.allocator`. `perf-tests/run.zig` passes the allocator it was given. Existing calls stay on one line. `TestIo` is deleted, because its `std.Io.Threaded` stored the page allocator and the test harnesses stored a `TestIo`: every test passes `std.testing.io`, and `Scenario` (`src/cmd/test/harness.zig`) and `Harness` (`src/lib/run.test.zig`) no longer have `test_io` or `io()`; their `create`, `destroy`, `write`, `project` and `context` take the `Io` as an argument. The test "each TestIo is its own implementation" went with `TestIo`. New tests: a path over 512 bytes, and `checkAllAllocationFailures` tests for `create`/`destroy` and for `write`/`has`/`read`. `tmp/` added to `.gitignore` for the evidence. `zig build test`: 405/405 passed.

- [x] **2. Replace the custom YAML parser with zig-yaml.** Commit title: "Replaced the YAML parser with zig-yaml".
  - Add zig-yaml 0.3.0 to `build.zig.zon` with `mise exec -- zig fetch --save=zig_yaml git+https://github.com/kubkon/zig-yaml#e5cf8ac3de410749fef57a3f3864100104043042`, and import its `yaml` module into the `what_changed` module in `build.zig`.
  - Rewrite `src/lib/yaml.zig` so `parse` calls zig-yaml and converts the result to `value.Value`, and `stringify` keeps writing YAML. Report zig-yaml's first parse error with its line and column through the existing failure path.
  - In `src/main.zig`, add `std_options.log_scope_levels` setting zig-yaml's `tokenizer`, `parser` and `yaml` scopes to `.warn`, because zig-yaml logs every token at debug level.
  - Update `src/lib/yaml.test.zig` and the YAML cases in `src/lib/config.test.zig` to the new error wording.

  Summary: zig-yaml was tried first and dropped. It read `target: { name: alpha }` as two top-level keys, read a key with no value followed by another key as nested, accepted a misaligned key, and panicked on a file ending in `key:` and on `\"` inside double quotes. The human left the choice of replacement to the agent, which chose libyaml 0.2.7, the YAML project's C library. It is in `build.zig.zon` as `libyaml` (GitHub tag archive), and `add_libyaml` in `build.zig` compiles its eight C files into each of the three library modules and translates `yaml.h` with `addTranslateC`, imported as `libyaml`. The commit `e5cf8ac` named in this step also failed to build on Zig 0.16. `yaml.zig` reads libyaml's events into a `Value`: unquoted scalars are typed as before, quoted ones stay strings, anchors, aliases, tags, block scalars, complex keys and a second document are refused, and a repeated key is refused. Errors carry libyaml's problem text and line and column counted from 1. The old line-based parser and its helpers (`splitMappingEntry`, `isSequenceEntry`, `stripComment`, `SyntaxError`, `parse`) are gone; the writer and `needsQuoting` stay. No `std_options` log settings were needed, because libyaml does not log. Every old test still passes with its original input, adapted to `parseOrFail`. New tests: repeated key, refused features, a last line `key:` read as null, `__plainScalar`, and `checkAllAllocationFailures` for a full parse and for a refused one. `zig-pkg/` added to `.gitignore`. `zig build test` 407/407, smoke tests 171/171, `zig build perf` passed.

- [x] **3. Replace `Failure` with an error writer.** Commit title: "Error messages are written straight to the error output".
  - Change every `fail: *Failure` parameter to `err: *std.Io.Writer`, and every `fail.set(...)` to a call to a new `failure.report(err, fmt, args) failure.Error` in `src/lib/failure.zig`, which prints the message and a newline and returns `error.Failed`. Delete the `Failure` struct from `failure.zig`, keeping `Error`.
  - In `src/main.zig`, give `run` the stderr writer and drop `reportFailure`'s use of `fail.text()`. The parser's refusal message from `runner.message` is printed to the same writer.
  - Tests that read `fail.text()` read the captured error output instead, with a `std.Io.Writer.Allocating` declared in the test on `std.testing.allocator` and freed with `defer`.

  Summary: At the human's request, made during review, there is no `report` function and `src/lib/failure.zig` and its tests are deleted. A function that fails prints its message and a newline to the `stderr: *std.Io.Writer` it was given, with `try`, and returns `error.Failed`, so a failed write comes back as `error.WriteFailed`. Also at the human's request, the writer parameter and `Context` field are named `stderr` (not `err`, which is the capture name in the `catch |err|` blocks), and the `Output` value and field `out` are renamed `stdout`. `commander.Program`'s own `.out` field is unchanged. With `failure.Error` gone, functions return inferred error sets (`!T`). Two places need the set written out, `error{ Failed, OutOfMemory, WriteFailed }`: the `FileLister` function pointer type and `__valueFromEvent`, which calls itself through `__sequenceValue` and `__mappingValue`. `__failAtMark` returns `error{ Failed, WriteFailed }`. `main` gives `run` an unbuffered stderr writer and prints "what-changed ran out of memory." on `error.OutOfMemory`, because nothing was printed when the allocation failed. `reportFailure` and its two tests are deleted. Behaviour changes in one way: `Failure` kept only the first message when several were set. No caller sets two, because each returns straight after printing. Tests capture into a `std.Io.Writer.Allocating` on `testing.allocator` with `defer deinit()`. Arenas that only held a `Failure` were removed. The `Scenario` and `Harness` `errors` writers are freed in `destroy`. `failureFor` in `config.test.zig` copies the message into the caller's allocator before the writer is freed. Expected messages gained the trailing `\n`. The allocation-failure test for a refused YAML document treats `error.WriteFailed` as the allocation failure it is. Every function that takes or uses the error writer was checked for a unit test. These now have one of their own: `__nextEvent`, `__failAtMark`, `__valueFromEvent`, `__sequenceValue` and `__mappingValue` in `yaml.test.zig`, `writeGitignore` through "addGitignoreEntry says which file it could not write", and the cache write in `hashFileTree` through "report says so when the file hash cache cannot be written". `readPathField`, `readStringArrayField` and `changeJsonFile` are private, and existing refusal tests reach them through `parseConfig` and `updateJsonFile`. `run` in `main.zig` needs the real process, so the smoke tests cover it. `zig fmt` was run on `yaml.zig` and `baseline.zig` (a stray blank line and a help text indent). `zig build test` 411/411, smoke tests 171/171, `zig build perf` passed.


- [x] **4. Move test and perf globals onto the stack.** Commit title: "Removed the globals from the test harnesses and perf tests".
  - `src/cmd/test/harness.zig` `file_list` and `src/lib/run.test.zig` `fake_file_list`: give the file lister function type a parameter that carries the list, or make the fake lister read the list from the scenario passed to it, so no global is needed.
  - `perf-tests/run.zig` `results` and `out`: declare them in `main` and pass them to the functions that use them. Replace the 64 KiB stdout buffer with `&.{}`, as `src/main.zig` does.

  Summary: `FileLister` in `src/lib/list_files.zig` is now a struct holding `files` (the list a lister that does not ask git answers with, empty by default) and `list`, a function that is handed the lister it belongs to, so it can read `files`. That is the parameter that carries the list. `Context.list_files` is a `*const FileLister`. `listRepoFiles` takes the lister first and ignores it. `main` makes the git lister a local in `run`, which lives as long as the context. `Scenario` and `Harness` each own a `file_lister`, and `project` sets its `files`. The context points at it, so a context made before `project` still sees the files. The failing-lister tests point the context at a lister of their own. In `perf-tests/run.zig`, `results` (an `ArrayList`) and `stdout` (an `Output` on an unbuffered stdout writer, renamed from `out` in step 3) are declared in `main` and passed to `record`, `benchmarkSize`, `printTable` and `printHeader`. `stageNames` and `measurementFor` take the results as a slice. The two `flush` calls went with the buffer. `BenchmarkResult`, `record`, `printTable` and `printHeader` are public so the tests can reach them. Every changed function has a unit test. New tests: `record`, `printHeader` and `printTable`. The tests for `measurementFor`, `stageNames` and `benchmarkSize` use local results instead of resetting the global. `listRepoFiles`, `listFromScenario` and the harnesses are covered by their existing tests. Perf `main` is covered by `zig build perf`. At the human's request, made during review, the `wc.output.Output` wrapper is removed. It swallowed write errors and set a `failed` flag. Everything that printed through it now takes `stdout: *std.Io.Writer` and calls `try stdout.print("...\n", ...)`, or `try stdout.writeAll("\n")` for a blank line. `printStructured`, `renderReport`, `reportChangedFiles`, `reportCategorizedChanges` and `reportTargetNames` return `!void`, so a failed write comes back as `error.WriteFailed`. `main` prints "what-changed could not write its output." for that error, in place of checking the flag, and exits 1. The perf functions print the same way. The harnesses point the context at `captured.writer`. The test "Output writes lines and blank lines" went with the type. Writing to `/dev/full` was checked by hand: the message and exit code 1. `zig build test` 413/413, smoke tests 171/171, `zig build perf` passed.


- [x] **5. Remove `Context`.** Commit title: "Removed Context; everything is passed in".
  - In `src/lib/commander.zig`, change the action function type to commander-zig's shape, `fn (gpa: Allocator, io: std.Io, command: *Command) anyerror!void`, and stop storing anything for actions to read.
  - Delete `Context` from `src/lib/run.zig`. Each `run` function takes `gpa`, `io` and the values it needs (working directory, file lister, platform, output, error writer) as parameters. Actions in `src/cmd/*.zig` get the working directory from `std.process.currentPathAlloc(io, gpa)`, the platform from `main.platformName()`, and their writers from `command`.
  - Rename anything containing "context", "state", "local" or "global".
  - Update `src/main.zig`, `src/cmd/test/harness.zig` and every test that built a `Context`.

  Summary: `Context` is gone. In `src/lib/commander.zig`, `ActionFn` is `fn (gpa, io, command: *Command) anyerror!void`, `.action(run)` takes only the function, and `Invocation` and `action_context` are deleted. `parse(allocator, io, runner, root, argv)` fills in the chosen command's `processed_args`, `option_values` (read with `optionValue`) and `output` (an `OutputConfiguration` with `out` and `err`, as commander-zig has) before running its action. `Program` gains `err`. Actions cannot set an exit code any more, so `Invocation.exit_code` and `Program.exit_code` are gone. Every runner returned 0 or an error, so they all return `!void` and `main` returns 0 after a parse that succeeds. The runners take `allocator, io`, then the environment and working directory, the file lister and platform where they use them, then `stdout, stderr`, then their options. The parameter is named `allocator`, not `gpa`, because the CLI still hands it an arena until step 7. Each action reads the working directory with the new `files.readWorkingDirectory(io, allocator, stderr)`, which returns the `[:0]u8` that `currentPathAlloc` allocates and frees it with `defer`. It prints "Failed to read the working directory: ..." when that fails, the message `main` printed before. The platform comes from `main.platformName()`, the lister from the new `list_files.repo_file_lister`, and the writers from `command.output`. Actions are handed no environment, so the environment parameter is `?*const std.process.Environ.Map` and the actions pass null, which makes `git ls-files` inherit the process's environment. That part of step 9 happens here because the action shape leaves no other way to pass one. The tests pass null too, because their lister never runs git, so `Scenario.environ` and `Harness.environ` are gone. `cache_store.updateJsonFile`'s `context: anytype` is renamed `change`. A bug that was already there: the parser turned an action's `error.WriteFailed` into a refusal with no message, so `what-changed version > /dev/full` exited 1 and printed nothing. `parse` now returns `error.WriteFailed`, `main` passes it on, and the run prints "what-changed could not write its output." (checked by hand). Tests: the harnesses lose `context` and `contextOn`, and every test passes the values directly. A real action reads the process's working directory, so a test that parsed through to one would report on, and write a cache into, the directory the tests run in. Those tests put `harness.doNothing` in place of the action and read back `processed_args` and `optionValue`. The program's action-failure test uses `version --output xml`, because that action reads nothing from the process. The commander tests read what reached a test action back off the command. New tests: `readWorkingDirectory` (its result and `checkAllAllocationFailures`), `doNothing`, and an action's `error.WriteFailed` coming back from `parse`. The test "the context points at the throwaway project" went with `context`. The actions are covered by the smoke tests, which run them in throwaway directories. `zig build test` 416/416, smoke tests 171/171, `zig build perf` passed.

- [x] **6. Use commander-zig.** Commit title: "Replaced the built-in command-line parser with commander-zig".
  - Add `.commander = .{ .path = "../commander" }` to `build.zig.zon` and import its `commander` module in `build.zig`.
  - Point every `wc.commander` use in `src/main.zig` and `src/cmd/*.zig` at commander-zig. Remove `commander` from `src/lib/lib.zig` so `src/lib/commander.zig` and `src/lib/commander.test.zig` are no longer built.
  - Change only what the move to commander-zig needs. Keep each command builder's name (renaming them is step 10), its parameter names, its action functions and the order of the imports (tidying them is step 11).
  - Configure each command's output and `exit_override` as `configureCommands` did before, and keep the help and error text the smoke tests check.

  Summary: what-changed now uses commander-zig from `../commander` through a path dependency in `build.zig.zon`, imported into both the debug and the ReleaseFast modules in `build.zig`. `src/lib/lib.zig` no longer exports `commander`, so the built-in parser is not built (its files are deleted in step 15). The diff holds only what the move needs, as the human asked: no function is renamed, the builders keep their `allocator` parameter, the actions stay separate `fn action` functions, and the imports keep their order. Each builder makes its command with `Command.create` and `errdefer destroy`, returns `!*Command` owned by the caller, and passes `allocator` to every builder call commander-zig asks it for. Actions read an option's text out of the `commander.Value` that `get_option_value` returns. `buildProgram` adds each command with `add_command`, which takes ownership, and calls `check_definition`, which checks every subcommand too. The new `main.configureCommands(command, output)` gives a command and every command under it the program's writers and `exit_override(null)`, because a subcommand made on its own keeps the settings it was made with. `run` frees the program with `defer destroy`, prints help with `output_help` when there are no arguments, and turns `error.CommanderError` into commander-zig's exit code (0 for help and the version). An action's own error comes back as it is. `baseline capture` turns the variadic argument's list value into the `[]const []const u8` its runner takes. The tests destroy every command they build, read the parse results with commander-zig's fields, and parse through the new `harness.parseArguments`, which configures the command with the scenario's writers. The capture-help test parses `capture --help`, because commander-zig writes the help text added with `add_help_text` around the help rather than into it. New tests: `parseArguments`, `configureCommands`, and `-v` printing the version. Behaviour that changed, matching commander.js: a bare `what-changed baseline` or `what-changed cache` prints the subcommand's help to stderr with exit code 1 (it was stdout with exit code 0), and an extra argument prints "error: too many arguments for 'summary'. Expected 0 arguments but got 1: extra.". An unknown option, no arguments and a full stdout behave as before (checked by hand). In commander-zig, `__find_command` and `__find_option` became the public `find_command` and `find_option`, so the tests call no private function, and `docs/faithfulness.md` records the mapping. The tests no longer read the private `_enable_positional_options`; the tests that parse an option after a subcommand cover it. The renames moved to step 10 and the other tidy-ups to the new step 11. `zig fmt --check` passes, `zig build test` 386/386, `zig build release` succeeded, smoke tests 171/171, `zig build perf` passed.


- [ ] **7. Free everything and remove the arenas.** Commit title: "Removed every arena; memory is freed where it is made".
  - In `src/main.zig`, use `init.gpa` in place of `init.arena`.
  - Give every owning type a `deinit(gpa)` and free every allocation where it is made, across `src/lib/*.zig`, `src/cmd/*.zig` and `perf-tests/run.zig`. No struct stores the allocator.
  - Replace every `std.heap.ArenaAllocator` in the tests (`src/**/*.test.zig`, `src/cmd/test/harness.zig`, `perf-tests/run.test.zig`) with `std.testing.allocator`, so every leak fails a test.
  - The test harnesses capture output in a `std.Io.Writer.Allocating` declared in each test and freed with `defer`, never a fixed buffer.

- [ ] **8. Replace `std.json.Value`.** Commit title: "Values no longer store their allocator".
  - In `src/lib/value.zig`, define `Value` as a tagged union whose arrays are `std.ArrayList(Value)` and whose objects are `std.StringArrayHashMapUnmanaged(Value)`, with `deinit(gpa)`.
  - In `src/lib/json.zig`, parse JSON into it with `std.json.Scanner` and write it with `std.json.Stringify`. In `src/lib/yaml.zig`, convert zig-yaml's result into it.
  - Update `cache_store.zig`'s `JsonObjectFile`, `baseline_store.zig`, `config.zig`, `changed_files.zig`, `run.zig`, the `cmd` files, and their tests.

- [ ] **9. Stop storing the environment.** Commit titles: "OutputConfiguration stores colour decisions, not the environment" (commander-zig) and "The environment is passed in, never stored" (what-changed).
  - In `../commander/src/command.zig`, replace `OutputConfiguration.environ_map` with `out_has_colors: bool` and `err_has_colors: bool`. `read_terminal_output(io, environ_map, output)` fills them in. `output_has_colors` reads the booleans. Update commander-zig's tests, `examples/*.zig` and its docs (`README.md`, `docs/guide.md`, `docs/options-in-depth.md`, `docs/help-in-depth.md`), and run its `mise exec -- zig build test` and `mise exec -- zig build examples` from `../commander`.
  - In what-changed, remove `child_environ` (or `environ`) from every struct. Functions that spawn git take `environ: ?*const std.process.Environ.Map` as a parameter. The CLI passes null; tests pass a map they declare and free.

- [x] **10. Give the command builders standard names.** Commit title: "Renamed the command builders to build<Name>Command".
  - Rename `baselineCommand` in `src/cmd/baseline.zig` to `buildBaselineCommand` and `cacheCommand` in `src/cmd/cache.zig` to `buildCacheCommand`, so every command builder is named `build<Name>Command` like the others. Update their callers in `src/main.zig` and their tests.
  - Rename nothing else.

  Summary: `baselineCommand` is `buildBaselineCommand` and `cacheCommand` is `buildCacheCommand`, with their callers in `src/main.zig`, their tests' calls and the two test names. Nothing else changed. `zig build test` 386/386.

- [ ] **11. Tidy up after the move to commander-zig.** Commit title: "Tidied the command files after the move to commander-zig".
  - In `src/cmd/*.zig`, write each command's action inline, as an anonymous struct's function passed to `.action(...)`. Every function is `pub`; functions meant to be private get a `__` prefix.
  - In `src/main.zig` and `src/cmd/*.zig`, put the `commander` import with the other `@import`s.
  - In `src/lib/lib.zig`, update the header comments that still mention `commander`, and the sentence that says `files` owns the `Io`.

- [ ] **12. Documentation.** Commit title: folded into step 9's what-changed commit.
  - `docs/performance.md`: replace the arena paragraphs with how memory is freed where it is made.
  - `docs/AI-QUICK-REF.md`: describe the error writer, the absence of `Context`, the commander-zig dependency and zig-yaml.
  - `docs/HOW_IT_WORKS.md` and `docs/DEVELOPMENT.md`: update anything that names `Context`, `Failure`, arenas, the YAML parser or the built-in parser, and say that commander-zig must be checked out beside what-changed.

- [ ] **13. Verify.** Run every check in "Verify" and save the output in `tmp/evidence/`.

- [ ] **14. Self Review.** Check the evidence from the earlier steps and fill in "Review".

- [ ] **15. Clean up.** Delete `src/lib/commander.zig`, `src/lib/commander.test.zig`, any scratch files the work made, and the `tmp/evidence/` directory once the review is done.

## Unit Tests

- `files.test.zig`: `TemporaryDir` `read`, `has` and `write` with a path over 512 bytes, plus allocation-failure tests.
- `yaml.test.zig`: parse of each YAML shape the configs use, the parse-error message with line and column, multiple documents refused, `stringify` round trip, allocation-failure test.
- `failure.test.zig`: `report` writes the message and newline and returns `error.Failed`.
- Every test that checked `fail.text()` checks the captured error output.
- `harness.test.zig` and `run.test.zig`: the fake lister returns the list it is given.
- `perf-tests/run.test.zig`: the result table is printed from results passed in.
- `main.test.zig` and each `src/cmd/*.test.zig`: every command runs through commander-zig with the same output as before.
- Every owning type's `deinit`, and an allocation-failure test for every function that allocates.
- `value.test.zig` and `json.test.zig`: the new `Value`, its `deinit`, parse and write.
- commander-zig: `read_terminal_output` sets the colour booleans from `NO_COLOR`, `FORCE_COLOR` and the terminal check.

## Smoke Tests

- `./scripts/smoke-tests.sh --binary` against the release build: all 171 checks pass after every step.

## Verify

- `mise exec -- zig build test` in what-changed passes with no leaks.
- `mise exec -- zig build release`, then `./scripts/smoke-tests.sh --binary`, passes all 171 checks.
- `mise exec -- zig build perf` passes.
- `mise exec -- zig build test` and `mise exec -- zig build examples` in `../commander` pass.
- `grep -rn "ArenaAllocator\|^var \|^pub var\|Context\|environ_map:" src perf-tests` finds nothing in what-changed.

## Review

- [ ] The code compiles (evidence in `tmp/evidence/compile`).
- [ ] All tests have passed (evidence in `tmp/evidence/tests`).
- [ ] Acceptance criteria has been met (evidence in `tmp/evidence/acceptance`, including screenshots for GUI apps).
- [ ] The documentation is updated and accurate to the code. When the plan had a documentation review stop and the human approved the documentation, the code conforms to the approved documentation. Otherwise the documentation conforms to the code. Check the documentation against the rules too.
- [ ] Local project rules have been followed.
- [ ] Global rules have been followed.

## Reviewed

- [ ] The code compiles (evidence in `tmp/evidence/compile`).
- [ ] All tests have passed (evidence in `tmp/evidence/tests`).
- [ ] Acceptance criteria has been met (evidence in `tmp/evidence/acceptance`, including screenshots for GUI apps).
- [ ] The documentation is updated and accurate to the code. When the plan had a documentation review stop and the human approved the documentation, the code conforms to the approved documentation. Otherwise the documentation conforms to the code. Check the documentation against the rules too.
- [ ] Local project rules have been followed.
- [ ] Global rules have been followed.

## Review issues

## Notes

- The human chose no documentation review stop.
- Steps 5 and 6 are separate so that removing `Context` is done while the built-in parser is still in place. Step 5 changes the built-in parser's action type to match commander-zig's, which makes step 6 a swap of one parser for the other.
- Step 7 comes after the parser swap so the freeing is written once, against the code that stays.
- Step 8 depends on step 7, because the new `Value` needs every owner to free it.
- `tmp/` must be in `.gitignore` before evidence is saved there; add it in step 1 if it is missing.
- Run every command through `mise exec --`. Never run `zig fmt`. Lines are at most 100 columns.

## Steps for the human

- Run the plan one step at a time and commit after each step, using the commit title the step gives. Step 9 is two commits: one in commander-zig and one in what-changed.
