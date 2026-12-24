//
// The `changes` command: the changed files as a flat list, without sorting them into targets.
//

const std = @import("std");
const wc = @import("what-changed");
const main = @import("../main.zig");

const commander = @import("commander");

const Command = commander.Command;
const ReportOptions = wc.run.ReportOptions;

//
// Prints every file that differs from the baseline.
//
pub fn changesCommand(allocator: std.mem.Allocator, io: std.Io, environ: ?*const std.process.Environ.Map, cwd: []const u8, file_lister: *const wc.list_files.FileLister, platform: []const u8, stdout: *std.Io.Writer, stderr: *std.Io.Writer, options: ReportOptions) !void {
    return wc.run.compareFileTree(allocator, io, environ, cwd, file_lister, platform, stdout, stderr, .{ .options = options, .mode = .files });
}

//
// Builds the `changes` command. Returns it owned by the caller.
//
pub fn buildChangesCommand(allocator: std.mem.Allocator) !*Command {
    const command = try Command.create(allocator, "changes");
    errdefer command.destroy(allocator);

    _ = command
        .description("List the files that have changed since the baseline, as a flat list.")
        .option(allocator, "--config <path>", "The config file to read. Defaults to what-changed.yaml, .yml or .json in the working directory.", .{})
        .option(allocator, "--output <format>", "How to render the result: text, json or yaml.", .{ .default = .{ .string = "text" } })
        .action(action);
    return command;
}

fn action(gpa: std.mem.Allocator, io: std.Io, command: *Command) anyerror!void {
    const stderr = command.output.err.?;

    const cwd = try wc.files.readWorkingDirectory(io, gpa, stderr);
    defer gpa.free(cwd);

    try changesCommand(gpa, io, null, cwd, &wc.list_files.repo_file_lister, main.platformName(), command.output.out.?, stderr, .{
        .config = if (command.get_option_value("config")) |value| value.string else null,
        .output = command.get_option_value("output").?.string,
    });
}

test {
    //
    // The tests live in their own file so a change to them is never mistaken for a change
    // to the code. Nothing else imports that file, so naming it here is what runs it.
    //
    _ = @import("changes.test.zig");
}
