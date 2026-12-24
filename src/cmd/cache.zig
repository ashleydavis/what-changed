const std = @import("std");
const wc = @import("what-changed");
const commander = @import("commander");

const Command = commander.Command;
const ReportOptions = wc.run.ReportOptions;

//
// The `cache` command and its subcommands.
//
// This is the file hash cache only: the per-file hashes kept so an unchanged file is never read
// twice. Nothing in it affects what the tool reports, so emptying it costs one slow run and nothing
// else. The baseline is a different thing entirely and lives elsewhere, under `what-changed
// baseline`.
//

//
// Resolves the cache directory the config points at.
//
pub fn resolveCacheDir(allocator: std.mem.Allocator, io: std.Io, cwd: []const u8, stderr: *std.Io.Writer, options: ReportOptions) ![]const u8 {
    const config_path = try wc.config.resolveConfigPath(io, allocator, options.config, cwd, stderr);
    const root_dir = wc.files.dirName(config_path);
    const config = try wc.config.loadConfig(io, allocator, config_path, stderr);
    return wc.files.resolvePath(allocator, root_dir, config.cache_dir);
}

//
// Empties the file hash cache, so the next report rehashes every file.
//
pub fn cacheResetCommand(allocator: std.mem.Allocator, io: std.Io, cwd: []const u8, stdout: *std.Io.Writer, stderr: *std.Io.Writer, options: ReportOptions) !void {
    const cache_dir = try resolveCacheDir(allocator, io, cwd, stderr, options);

    wc.cache_store.cacheReset(io, allocator, cache_dir) catch |err| {
        try stderr.print("Failed to reset the cache in \"{s}\": {s}\n", .{ cache_dir, wc.files.describeError(err) });
        return error.Failed;
    };

    try stdout.print("Cache reset. The next report will rehash every file. The baseline is untouched.\n", .{});
}

//
// Rehashes the current tree and stores the result, so the next report has nothing to read.
//
// This is only ever a speed-up. It records no baseline and changes nothing about what a later report
// will say has changed.
//
pub fn cacheCaptureCommand(allocator: std.mem.Allocator, io: std.Io, environ: ?*const std.process.Environ.Map, cwd: []const u8, file_lister: *const wc.list_files.FileLister, stdout: *std.Io.Writer, stderr: *std.Io.Writer, options: ReportOptions) !void {
    return wc.run.runCacheCapture(allocator, io, environ, cwd, file_lister, stdout, stderr, options);
}

//
// Says where the cache is kept and how much is in it.
//
pub fn cacheShowCommand(allocator: std.mem.Allocator, io: std.Io, cwd: []const u8, stdout: *std.Io.Writer, stderr: *std.Io.Writer, options: ReportOptions) !void {
    const cache_dir = try resolveCacheDir(allocator, io, cwd, stderr, options);
    var cache = try wc.cache_store.loadCache(io, allocator, cache_dir);
    const entry_count = cache.file_hashes.count();
    const format = try wc.output.parseOutputFormat(options.output, stderr);

    if (format != .text) {
        var object: wc.value.Object = .empty;
        try object.put(allocator, "cacheDir", wc.value.str(cache_dir));
        try object.put(allocator, "entryCount", wc.value.int(@intCast(entry_count)));
        try wc.output.printStructured(allocator, stdout, .{ .object = object }, format);
        return;
    }

    try stdout.print("Cache directory: {s}\n", .{cache_dir});
    try stdout.print("{d} file hash(es) cached.\n", .{entry_count});
    try stdout.writeAll("\n");
    try stdout.print("This is a file hash cache only. Resetting it changes nothing about what is reported.\n", .{});
}

//
// Builds the `cache` command. Returns it owned by the caller.
//
pub fn buildCacheCommand(allocator: std.mem.Allocator) !*Command {
    const cmd = try Command.create(allocator, "cache");
    errdefer cmd.destroy(allocator);

    _ = cmd.description("Manage the file hash cache. Nothing in it affects what is reported.");

    _ = cmd.command(allocator, "capture", .{})
        .alias(allocator, "update")
        .description("Refresh the cached hashes for the current tree, so the next report is fast.")
        .option(allocator, "--config <path>", "The config file to read. Defaults to what-changed.yaml, .yml or .json in the working directory.", .{})
        .action(struct {
            pub fn run(gpa: std.mem.Allocator, io: std.Io, command: *Command) anyerror!void {
                const stderr = command.output.err.?;

                const cwd = try wc.files.readWorkingDirectory(io, gpa, stderr);
                defer gpa.free(cwd);

                try cacheCaptureCommand(gpa, io, null, cwd, &wc.list_files.repo_file_lister, command.output.out.?, stderr, .{ .config = if (command.get_option_value("config")) |value| value.string else null });
            }
        }.run);

    _ = cmd.command(allocator, "reset", .{})
        .description("Empty the cache, so the next report rehashes every file. The baseline is untouched.")
        .option(allocator, "--config <path>", "The config file to read. Defaults to what-changed.yaml, .yml or .json in the working directory.", .{})
        .action(struct {
            pub fn run(gpa: std.mem.Allocator, io: std.Io, command: *Command) anyerror!void {
                const stderr = command.output.err.?;

                const cwd = try wc.files.readWorkingDirectory(io, gpa, stderr);
                defer gpa.free(cwd);

                try cacheResetCommand(gpa, io, cwd, command.output.out.?, stderr, .{ .config = if (command.get_option_value("config")) |value| value.string else null });
            }
        }.run);

    _ = cmd.command(allocator, "show", .{})
        .description("Show where the cache is kept and how much is in it.")
        .option(allocator, "--config <path>", "The config file to read. Defaults to what-changed.yaml, .yml or .json in the working directory.", .{})
        .option(allocator, "--output <format>", "How to render the result: text, json or yaml.", .{ .default = .{ .string = "text" } })
        .action(struct {
            pub fn run(gpa: std.mem.Allocator, io: std.Io, command: *Command) anyerror!void {
                const stderr = command.output.err.?;

                const cwd = try wc.files.readWorkingDirectory(io, gpa, stderr);
                defer gpa.free(cwd);

                try cacheShowCommand(gpa, io, cwd, command.output.out.?, stderr, .{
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
    _ = @import("cache.test.zig");
}
