const std = @import("std");
const builtin = @import("builtin");
const wc = @import("what-changed");
const commander = @import("commander");
const assert = std.debug.assert;
const baseline_cmd = @import("cmd/baseline.zig");
const cache_cmd = @import("cmd/cache.zig");
const changes_cmd = @import("cmd/changes.zig");
const init_cmd = @import("cmd/init.zig");
const summary_cmd = @import("cmd/summary.zig");
const targets_cmd = @import("cmd/targets.zig");
const version_cmd = @import("cmd/version.zig");

//
// The entry point. It holds nothing but the command line definition and the wiring from the real
// process to the flow in lib/run.zig. `main` reads the process's arguments and writers and hands
// them to `__run`, so a test can run the command line without the process.
//
// Each command's action gathers what its flow needs from the world outside it (the working
// directory, the file lister, the platform, where output goes) and passes it in. That is the whole
// reason the flows can be tested without a git repository and without touching the process's own
// state.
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
// Builds the whole command line: the program, its options, and every subcommand. Returns it owned
// by the caller.
//
pub fn buildProgram(allocator: std.mem.Allocator) !*commander.Command {
    const program = try commander.Command.create(allocator, "what-changed");
    errdefer program.destroy(allocator);

    _ = program
        .description("Reports which files have changed since the recorded baseline, and which of the project's targets those changes fall under.")
        //
        // --config belongs to each subcommand, not here. Declaring it in both places makes the
        // parser resolve it to this one, where nothing reads it, and the value silently never
        // reaches the command that was asked for.
        //
        .help_option(allocator, .{ .flags = "--help", .description = "Print this text." })
        .version(allocator, wc.version.version, .{ .flags = "-v, --version", .description = "Print the version." })
        .add_help_text(allocator, .after, .{ .text = HELP_EXAMPLES })
        .enable_positional_options(true); // An option after a subcommand name belongs to that subcommand.

    //
    // First, because it is the first thing a new project runs: everything below it needs a config,
    // and this is what writes one. `add_command` takes ownership of each, even when it refuses one.
    //
    _ = program.add_command(allocator, try init_cmd.buildInitCommand(allocator), .{});
    _ = program.add_command(allocator, try summary_cmd.buildSummaryCommand(allocator), .{});
    _ = program.add_command(allocator, try changes_cmd.buildChangesCommand(allocator), .{});
    _ = program.add_command(allocator, try targets_cmd.buildTargetsCommand(allocator), .{});
    _ = program.add_command(allocator, try baseline_cmd.buildBaselineCommand(allocator), .{});
    _ = program.add_command(allocator, try cache_cmd.buildCacheCommand(allocator), .{});
    _ = program.add_command(allocator, try version_cmd.buildVersionCommand(allocator), .{});

    try program.check_definition();
    return program;
}

//
// Gives a command and every command under it the program's writers, and makes each one hand a
// stop for help, the version or a mistake on the command line back from `parse` rather than end
// the process, so `__run` decides every exit code in one place.
//
// Every command needs its own, because a subcommand made on its own and added with `add_command`
// keeps the settings it was made with.
//
pub fn configureCommands(command: *commander.Command, output: commander.OutputConfiguration) void {
    assert(output.out != null);
    assert(output.err != null);

    command.output = output;
    _ = command.exit_override(null);
    for (command.commands.items) |subcommand| {
        configureCommands(subcommand, output);
    }
}

pub fn main(init: std.process.Init) u8 {
    //
    // One arena for the whole run, freed when the process ends. The human approved its use.
    //
    // A run executes one command and exits, usually within a fraction of a second, so everything it
    // allocates is needed until the end and freeing it all at once is enough. The cost is that the
    // code below does not free everything it allocates, and the arena hides those leaks.
    //
    const allocator = init.arena.allocator();

    var stdout_file = std.Io.File.stdout().writer(init.io, &.{});
    const stdout = &stdout_file.interface;

    //
    // Unbuffered, so every message reaches the terminal as soon as it is written, even when the
    // run ends on an error straight after.
    //
    var stderr_file = std.Io.File.stderr().writer(init.io, &.{});

    const argv = init.minimal.args.toSlice(allocator) catch |err| {
        stderr_file.interface.print("Failed to read the command line: {s}\n", .{@errorName(err)}) catch {};
        return 1;
    };

    //
    // argv[0] is the program's own path, which nothing here reads.
    //
    const arguments = if (argv.len > 1) argv[1..] else &[_][:0]const u8{};

    const exit_code = __run(allocator, init.io, arguments, stdout, &stderr_file.interface) catch |err| blk: {
        //
        // A refusal has printed its message already. Running out of memory and a failed write have
        // not, because nothing could be said at the point they happened.
        //
        if (err == error.OutOfMemory) {
            stderr_file.interface.writeAll("what-changed ran out of memory.\n") catch {};
        }
        if (err == error.WriteFailed) {
            stderr_file.interface.writeAll("what-changed could not write its output.\n") catch {};
        }
        break :blk 1;
    };

    return exit_code;
}

//
// Builds the command line, runs whatever `arguments` (the command line without the program's own
// path) asked for, and returns the exit code.
//
pub fn __run(allocator: std.mem.Allocator, io: std.Io, arguments: []const [:0]const u8, stdout: *std.Io.Writer, stderr: *std.Io.Writer) !u8 {
    const program = try buildProgram(allocator);
    defer program.destroy(allocator);

    configureCommands(program, .{ .out = stdout, .err = stderr });

    //
    // With no subcommand there is nothing to do, so the usage text is what the user wants. Doing a
    // report instead would mean the one invocation someone tries first has a side effect they did
    // not ask for and cannot see coming.
    //
    if (arguments.len == 0) {
        try program.output_help(allocator, .{});
        return 0;
    }

    _ = program.parse(allocator, io, arguments, .{ .from = .user }) catch |err| switch (err) {
        //
        // The parse stopped for help, the version or a mistake on the command line, and has
        // printed what it had to say. The exit code is commander's: 0 for help and the version.
        //
        error.CommanderError => return program.exit_error.?.exit_code,

        //
        // An action failed, and has printed its own message, or could not print at all.
        //
        else => return err,
    };

    return 0;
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
