//
// The `targets` command: the names of the targets affected by the current changes, and `targets
// list`, the names of every target that could run here at all.
//

const std = @import("std");
const wc = @import("what-changed");
const main = @import("../main.zig");

const commander = wc.commander;

const Command = commander.Command;
const ReportOptions = wc.run.ReportOptions;

//
// Prints one affected target name per line, and nothing else, so a script can read the list without
// picking it out of prose.
//
pub fn targetsCommand(allocator: std.mem.Allocator, io: std.Io, environ: ?*const std.process.Environ.Map, cwd: []const u8, file_lister: *const wc.list_files.FileLister, platform: []const u8, stdout: *std.Io.Writer, stderr: *std.Io.Writer, options: ReportOptions) !void {
    return wc.run.compareFileTree(allocator, io, environ, cwd, file_lister, platform, stdout, stderr, .{ .options = options, .mode = .targets });
}

//
// Prints every target the config declares that can run on this platform, whatever has changed.
//
// This is the list a script wants when it is running everything rather than only what changed.
// Taking it from here rather than keeping its own copy is what stops that path from asking for a
// target the machine has no toolchain for.
//
pub fn targetsListCommand(allocator: std.mem.Allocator, io: std.Io, cwd: []const u8, platform: []const u8, stdout: *std.Io.Writer, stderr: *std.Io.Writer, options: ReportOptions) !void {
    return wc.run.listTargets(allocator, io, cwd, platform, stdout, stderr, options);
}

//
// Builds the `targets` command and its `list` subcommand.
//
pub fn buildTargetsCommand(allocator: std.mem.Allocator) *Command {
    const cmd = Command.init(allocator, "targets")
        .description("Print the names of the targets affected by the current changes, one per line. Targets that cannot run on this platform are never named.")
        .option("--config <path>", "The config file to read. Defaults to what-changed.yaml, .yml or .json in the working directory.", null)
        .option("--output <format>", "How to render the result: text, json or yaml.", "text")
        .action(action);

    //
    // This command has both its own options and a subcommand declaring the same option names.
    // Without positional options "--output" after "list" resolves to this command's copy, where the
    // subcommand never sees it: the flag is accepted, silently ignored, and the default used
    // instead. The same mistake as the --config one smoke scenario 3b guards against.
    //
    _ = cmd.enablePositionalOptions();

    _ = cmd.command("list")
        .description("Print every target that can run on this platform, one per line, regardless of what changed.")
        .option("--config <path>", "The config file to read. Defaults to what-changed.yaml, .yml or .json in the working directory.", null)
        .option("--output <format>", "How to render the result: text, json or yaml.", "text")
        .action(listAction);

    return cmd;
}

fn action(gpa: std.mem.Allocator, io: std.Io, command: *Command) anyerror!void {
    const stderr = command.output.err.?;

    const cwd = try wc.files.readWorkingDirectory(io, gpa, stderr);
    defer gpa.free(cwd);

    try targetsCommand(gpa, io, null, cwd, &wc.list_files.repo_file_lister, main.platformName(), command.output.out.?, stderr, .{
        .config = command.optionValue("config"),
        .output = command.optionValue("output"),
    });
}

fn listAction(gpa: std.mem.Allocator, io: std.Io, command: *Command) anyerror!void {
    const stderr = command.output.err.?;

    const cwd = try wc.files.readWorkingDirectory(io, gpa, stderr);
    defer gpa.free(cwd);

    try targetsListCommand(gpa, io, cwd, main.platformName(), command.output.out.?, stderr, .{
        .config = command.optionValue("config"),
        .output = command.optionValue("output"),
    });
}

test {
    //
    // The tests live in their own file so a change to them is never mistaken for a change
    // to the code. Nothing else imports that file, so naming it here is what runs it.
    //
    _ = @import("targets.test.zig");
}
