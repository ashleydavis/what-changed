const std = @import("std");
const builtin = @import("builtin");
const wc = @import("what-changed");

const commander = wc.commander;
const baseline_cmd = @import("cmd/baseline.zig");
const cache_cmd = @import("cmd/cache.zig");
const changes_cmd = @import("cmd/changes.zig");
const init_cmd = @import("cmd/init.zig");
const summary_cmd = @import("cmd/summary.zig");
const targets_cmd = @import("cmd/targets.zig");
const version_cmd = @import("cmd/version.zig");

const Output = wc.output.Output;
const Context = wc.run.Context;

//
// The entry point. It holds nothing but the command line definition and the wiring from the real
// process to the flow in lib/run.zig, so there is nothing here that a test would want to reach.
//
// Everything the flows need from the world outside them (the working directory, the file lister, the
// platform, where output goes) is gathered here and passed in. That is the whole reason the rest of
// the tool can be tested without a git repository and without touching the process's own state.
//

//
// The extra text under the program's own help.
//
const HELP_EXAMPLES =
    \\
    \\Examples:
    \\  what-changed init                Write a starter config and ignore .what-changed/
    \\  what-changed summary             Show the changed files, grouped by target
    \\  what-changed changes             Show the changed files as a flat list
    \\  what-changed targets             Print the affected target names, one per line
    \\  what-changed targets list        Print every target that can run on this platform
    \\  what-changed baseline capture    Record the current tree as the baseline
    \\  what-changed baseline reset      Forget the baseline
    \\  what-changed baseline show       Show what is recorded
    \\  what-changed cache capture       Refresh the file hash cache
    \\  what-changed cache reset         Empty the file hash cache
    \\  what-changed cache show          Show what is cached
    \\  what-changed version             Print the version and which build this is
    \\
    \\Resources:
    \\  📖 https://github.com/ashleydavis/what-changed
;

//
// Builds the whole command line: the program, its options, and every subcommand.
//
pub fn buildProgram(context: *const Context) *commander.Command {
    const program = commander.program(context.allocator)
        .name("what-changed")
        .description("Reports which files have changed since the recorded baseline, and which of the project's targets those changes fall under.")
        //
        // --config belongs to each subcommand, not here. Declaring it in both places makes the
        // parser resolve it to this one, where nothing reads it, and the value silently never
        // reaches the command that was asked for.
        //
        .helpOption("--help", "Print this text.")
        .version(wc.version.version, "-v, --version", "Print the version.")
        .addHelpText("after", HELP_EXAMPLES)
        .enablePositionalOptions(); // An option after a subcommand name belongs to that subcommand.

    //
    // First, because it is the first thing a new project runs: everything below it needs a config,
    // and this is what writes one.
    //
    program.addCommand(init_cmd.buildInitCommand(context));
    program.addCommand(summary_cmd.buildSummaryCommand(context));
    program.addCommand(changes_cmd.buildChangesCommand(context));
    program.addCommand(targets_cmd.buildTargetsCommand(context));
    program.addCommand(baseline_cmd.baselineCommand(context));
    program.addCommand(cache_cmd.cacheCommand(context));
    program.addCommand(version_cmd.buildVersionCommand(context));

    return program;
}

pub fn main(init: std.process.Init) u8 {
    //
    // One arena for the whole run, freed on the way out.
    //
    // Every allocation this tool makes is needed until the run ends and none of it is needed after,
    // which is exactly the case an arena is for. It also means no function below has to think about
    // freeing anything, and no failure path can leak.
    //
    const allocator = init.arena.allocator();

    var stdout_file = std.Io.File.stdout().writer(init.io, &.{});
    var stdout = Output{ .writer = &stdout_file.interface };

    //
    // Unbuffered, so every message reaches the terminal as soon as it is written, even when the
    // run ends on an error straight after.
    //
    var stderr_file = std.Io.File.stderr().writer(init.io, &.{});

    const exit_code = run(init, allocator, &stdout, &stderr_file.interface) catch |err| blk: {
        //
        // A refusal has printed its message already. Running out of memory is the one failure
        // that has not, because nothing could be said at the point it happened.
        //
        if (err == error.OutOfMemory) {
            stderr_file.interface.writeAll("what-changed ran out of memory.\n") catch {};
        }
        break :blk 1;
    };

    //
    // A write that failed is noticed rather than ignored: output that never arrived is a failed run,
    // however well the work behind it went.
    //
    if (stdout.failed) {
        stderr_file.interface.writeAll("what-changed could not write its output.\n") catch {};
        return 1;
    }

    return exit_code;
}

//
// Builds the command line and runs whatever it asked for.
//
fn run(init: std.process.Init, allocator: std.mem.Allocator, stdout: *Output, stderr: *std.Io.Writer) !u8 {
    const argv = init.minimal.args.toSlice(allocator) catch |err| {
        try stderr.print("Failed to read the command line: {s}\n", .{@errorName(err)});
        return error.Failed;
    };

    //
    // argv[0] is the program's own path, which nothing here reads.
    //
    const arguments = if (argv.len > 1) argv[1..] else &[_][:0]const u8{};

    var widened: std.ArrayList([]const u8) = .empty;
    for (arguments) |argument| {
        try widened.append(allocator, argument);
    }

    const cwd = std.process.currentPathAlloc(init.io, allocator) catch |err| {
        try stderr.print("Failed to read the working directory: {s}\n", .{wc.files.describeError(err)});
        return error.Failed;
    };

    const context = try allocator.create(Context);
    context.* = .{
        .allocator = allocator,
        //
        // The one the runtime handed the process, so every filesystem call the run makes goes
        // through a single implementation rather than one each part stood up for itself.
        //
        .io = init.io,
        //
        // The process's own environment, passed down rather than left for `git ls-files` to inherit,
        // so what the tool reports on is decided by something the run was handed.
        //
        .environ = init.environ_map,
        .cwd = cwd,
        .list_files = wc.list_files.listRepoFiles,
        .platform = platformName(),
        .stdout = stdout,
        .stderr = stderr,
    };

    const program = buildProgram(context);

    //
    // With no subcommand there is nothing to do, so the usage text is what the user wants. Doing a
    // report instead would mean the one invocation someone tries first has a side effect they did
    // not ask for and cannot see coming.
    //
    if (widened.items.len == 0) {
        try commander.writeHelp(stdout.writer, program, allocator);
        return 0;
    }

    var runner = commander.Program{ .out = stdout.writer };
    commander.parse(&runner, program, widened.items) catch |err| switch (err) {
        //
        // Help and the version printed successfully, which is not a failure.
        //
        error.Displayed => return 0,

        //
        // Either the command line was wrong, in which case the parser left the message, or an action
        // failed, in which case it left one of its own.
        //
        error.Refused => {
            if (runner.message) |message| {
                try stderr.print("{s}\n", .{message});
            }
            return error.Failed;
        },

        error.OutOfMemory => return error.OutOfMemory,
    };

    return runner.exit_code;
}

//
// What this platform is called in a config's "platforms" list.
//
// The names are Node's, from `process.platform`, rather than Zig's own, because that is what the
// config files in the wild were written against. Changing them would silently stop every target
// with a `platforms` list from matching.
//
pub fn platformName() []const u8 {
    return switch (builtin.os.tag) {
        .linux => "linux",
        .macos => "darwin",
        .windows => "win32",
        .freebsd => "freebsd",
        .openbsd => "openbsd",
        .netbsd => "netbsd",
        .dragonfly => "dragonfly",
        .illumos => "sunos",
        else => @tagName(builtin.os.tag),
    };
}

test {
    //
    // The tests live in their own file so a change to them is never mistaken for a change
    // to the code. Nothing else imports that file, so naming it here is what runs it.
    //
    _ = @import("main.test.zig");
}
