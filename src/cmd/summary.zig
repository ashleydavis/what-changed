//
// The `summary` command: the changed files grouped under the targets they fall under.
//

const std = @import("std");
const wc = @import("what-changed");
const commander = @import("commander");
const main = @import("../main.zig");

const Command = commander.Command;
const ReportOptions = wc.run.ReportOptions;

//
// Prints each target with the changed files under it, then any changed file no target watches.
//
pub fn summaryCommand(allocator: std.mem.Allocator, io: std.Io, environ: ?*const std.process.Environ.Map, cwd: []const u8, file_lister: *const wc.list_files.FileLister, platform: []const u8, stdout: *std.Io.Writer, stderr: *std.Io.Writer, options: ReportOptions) !void {
    return wc.run.compareFileTree(allocator, io, environ, cwd, file_lister, platform, stdout, stderr, .{ .options = options, .mode = .summary });
}

//
// Builds the `summary` command. Returns it owned by the caller.
//
pub fn buildSummaryCommand(allocator: std.mem.Allocator) !*Command {
    const cmd = try Command.create(allocator, "summary");
    errdefer cmd.destroy(allocator);

    _ = cmd
        .description("Show the changed files grouped under the targets they fall under.")
        .option(allocator, "--config <path>", "The config file to read. Defaults to what-changed.yaml, .yml or .json in the working directory.", .{})
        .option(allocator, "--output <format>", "How to render the result: text, json or yaml.", .{ .default = .{ .string = "text" } })
        //
        // The action, which reads its options and hands them on.
        //
        // It reads the working directory and the platform itself, and its options and writers from the
        // command.
        //
        .action(struct {
            pub fn run(gpa: std.mem.Allocator, io: std.Io, command: *Command) anyerror!void {
                const stderr = command.output.err.?;

                const cwd = try wc.files.readWorkingDirectory(io, gpa, stderr);
                defer gpa.free(cwd);

                try summaryCommand(gpa, io, null, cwd, &wc.list_files.repo_file_lister, main.platformName(), command.output.out.?, stderr, .{
                    .config = if (command.get_option_value("config")) |value| value.string else null,
                    .output = command.get_option_value("output").?.string,
                });
            }
        }.run);
    return cmd;
}

test {
    //
    // The tests live in their own file so a change to them is never mistaken for a change
    // to the code. Nothing else imports that file, so naming it here is what runs it.
    //
    _ = @import("summary.test.zig");
}
