const std = @import("std");
const wc = @import("what-changed");
const commander = @import("commander");

const Command = commander.Command;
const ReportOptions = wc.run.ReportOptions;

//
// The `baseline` command and its subcommands.
//
// The baseline is the reference point every report is measured against. It is deliberately not part
// of the file hash cache: losing the cache costs a slow run, losing this changes the answer.
//

//
// Resolves the baseline file the config points at.
//
pub fn resolveBaselinePath(allocator: std.mem.Allocator, io: std.Io, cwd: []const u8, stderr: *std.Io.Writer, options: ReportOptions) ![]const u8 {
    const config_path = try wc.config.resolveConfigPath(io, allocator, options.config, cwd, stderr);
    const root_dir = wc.files.dirName(config_path);
    const config = try wc.config.loadConfig(io, allocator, config_path, stderr);
    return wc.files.resolvePath(allocator, root_dir, config.baseline_path);
}

//
// Records what the named targets currently watch as their baseline. With no names, every target.
//
pub fn baselineSetCommand(allocator: std.mem.Allocator, io: std.Io, environ: ?*const std.process.Environ.Map, cwd: []const u8, file_lister: *const wc.list_files.FileLister, stdout: *std.Io.Writer, stderr: *std.Io.Writer, options: ReportOptions, target_names: []const []const u8) !void {
    return wc.run.runBaseline(allocator, io, environ, cwd, file_lister, stdout, stderr, options, target_names);
}

//
// Forgets the baseline, so the next report treats every file as new.
//
pub fn baselineResetCommand(allocator: std.mem.Allocator, io: std.Io, cwd: []const u8, stdout: *std.Io.Writer, stderr: *std.Io.Writer, options: ReportOptions) !void {
    const baseline_path = try resolveBaselinePath(allocator, io, cwd, stderr, options);

    wc.baseline_store.baselineReset(io, allocator, baseline_path) catch |err| {
        try stderr.print("Failed to reset the baseline at \"{s}\": {s}\n", .{ baseline_path, wc.files.describeError(err) });
        return error.Failed;
    };

    try stdout.print("Baseline reset. The next report will treat every file as new.\n", .{});
}

//
// Says where the baseline is kept and how much is in it.
//
pub fn baselineShowCommand(allocator: std.mem.Allocator, io: std.Io, cwd: []const u8, stdout: *std.Io.Writer, stderr: *std.Io.Writer, options: ReportOptions) !void {
    const baseline_path = try resolveBaselinePath(allocator, io, cwd, stderr, options);
    const loaded = try wc.baseline_store.loadBaseline(io, allocator, baseline_path);
    var baseline = loaded.baseline;
    const format = try wc.output.parseOutputFormat(options.output, stderr);

    const target_names = try allocator.dupe([]const u8, baseline.targets.keys());
    std.mem.sort([]const u8, target_names, {}, wc.file_hashes.lessThanPath);

    if (format != .text) {
        var targets = wc.value.newArray(allocator);
        for (target_names) |name| {
            var entry: wc.value.Object = .empty;
            try entry.put(allocator, "name", wc.value.str(name));
            try entry.put(allocator, "fileCount", wc.value.int(@intCast(baseline.targets.get(name).?.count())));
            try targets.append(.{ .object = entry });
        }

        var object: wc.value.Object = .empty;
        try object.put(allocator, "baselinePath", wc.value.str(baseline_path));
        try object.put(allocator, "status", wc.value.str(loaded.source.statusText()));
        try object.put(allocator, "targets", .{ .array = targets });
        try wc.output.printStructured(allocator, stdout, .{ .object = object }, format);
        return;
    }

    try stdout.print("Baseline file: {s}\n", .{baseline_path});

    //
    // Said before anything about targets, because it explains why there are none to report. Without
    // it a file that is sitting right there and cannot be used reads exactly like one that was never
    // written, which is the one thing this command exists to tell apart.
    //
    if (__describeUnusable(loaded.source)) |problem| {
        try stdout.print("{s} Everything counts as changed until it is fixed or reset.\n", .{problem});
        return;
    }

    if (target_names.len == 0) {
        try stdout.print("No target has been captured yet, so everything counts as changed.\n", .{});
        return;
    }

    //
    // One line per target rather than one per file. The file lists are per target and overlap
    // heavily, so printing them all would be thousands of lines saying the same thing repeatedly.
    //
    try stdout.print("{d} target(s) captured:\n", .{target_names.len});
    for (target_names) |name| {
        try stdout.print("  {s}: {d} file(s)\n", .{ name, baseline.targets.get(name).?.count() });
    }
}

//
// Says what is wrong with a baseline file that is there and cannot be used, or null when there is
// nothing wrong with it.
//
// A file that is absent is not a problem: it is a project that has not captured anything yet, which
// the caller has its own sentence for.
//
pub fn __describeUnusable(source: wc.cache_store.JsonObjectFile) ?[]const u8 {
    return switch (source) {
        .object, .absent => null,
        .unreadable => "The file is there and could not be read.",
        .not_json => "The file is there and is not valid JSON.",
        .not_an_object => "The file is there and does not hold a JSON object.",
    };
}

//
// Builds the `baseline` command. Returns it owned by the caller.
//
pub fn buildBaselineCommand(allocator: std.mem.Allocator) !*Command {
    const cmd = try Command.create(allocator, "baseline");
    errdefer cmd.destroy(allocator);

    _ = cmd.description("Manage the recorded baseline that changes are measured against.");

    _ = cmd.command(allocator, "capture", .{})
        .alias(allocator, "update")
        .alias(allocator, "set")
        .description("Record what the named targets watch as their baseline. With no names, every target.")
        .argument(allocator, "[target names...]", "The targets to capture. With none, every target in the config is captured.", .{})
        .option(allocator, "--config <path>", "The config file to read. Defaults to what-changed.yaml, .yml or .json in the working directory.", .{})
        .add_help_text(allocator, .after, .{ .text =
            \\
            \\Capture one target only after that target has actually passed. Capturing a target says "this suite
            \\passed against these files", so capturing one that did not run marks it as up to date when it is not.
        })
        .action(struct {
            pub fn run(gpa: std.mem.Allocator, io: std.Io, command: *Command) anyerror!void {
                const stderr = command.output.err.?;

                const cwd = try wc.files.readWorkingDirectory(io, gpa, stderr);
                defer gpa.free(cwd);

                //
                // The names arrive as one list value. The runner takes them as text, borrowed from the list.
                //
                const name_values = command.processed_args.items[0].?.list;
                const target_names = try gpa.alloc([]const u8, name_values.len);
                defer gpa.free(target_names);
                for (name_values, target_names) |name_value, *target_name| {
                    target_name.* = name_value.string;
                }

                try baselineSetCommand(gpa, io, null, cwd, &wc.list_files.repo_file_lister, command.output.out.?, stderr, .{ .config = if (command.get_option_value("config")) |value| value.string else null }, target_names);
            }
        }.run);

    _ = cmd.command(allocator, "reset", .{})
        .description("Forget the baseline, so the next report treats every file as new.")
        .option(allocator, "--config <path>", "The config file to read. Defaults to what-changed.yaml, .yml or .json in the working directory.", .{})
        .action(struct {
            pub fn run(gpa: std.mem.Allocator, io: std.Io, command: *Command) anyerror!void {
                const stderr = command.output.err.?;

                const cwd = try wc.files.readWorkingDirectory(io, gpa, stderr);
                defer gpa.free(cwd);

                try baselineResetCommand(gpa, io, cwd, command.output.out.?, stderr, .{ .config = if (command.get_option_value("config")) |value| value.string else null });
            }
        }.run);

    _ = cmd.command(allocator, "show", .{})
        .description("Show where the baseline is kept and what is recorded in it.")
        .option(allocator, "--config <path>", "The config file to read. Defaults to what-changed.yaml, .yml or .json in the working directory.", .{})
        .option(allocator, "--output <format>", "How to render the result: text, json or yaml.", .{ .default = .{ .string = "text" } })
        .action(struct {
            pub fn run(gpa: std.mem.Allocator, io: std.Io, command: *Command) anyerror!void {
                const stderr = command.output.err.?;

                const cwd = try wc.files.readWorkingDirectory(io, gpa, stderr);
                defer gpa.free(cwd);

                try baselineShowCommand(gpa, io, cwd, command.output.out.?, stderr, .{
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
    _ = @import("baseline.test.zig");
}
