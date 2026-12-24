const std = @import("std");
const wc = @import("what-changed");
const commander = @import("commander");

const Command = commander.Command;

//
// The `version` command: which build this is.
//

//
// Says which build this is, and where it came from when CI built it.
//
// A released build has its commit hash and build date written into lib/version.zig by the workflow.
// A build from source reports "dev" for all of it, which is the answer that is actually true: there
// is no tag or commit that produced it.
//
pub fn versionCommand(allocator: std.mem.Allocator, stdout: *std.Io.Writer, stderr: *std.Io.Writer, output: ?[]const u8) !void {
    const format = try wc.output.parseOutputFormat(output, stderr);
    const is_built = !std.mem.eql(u8, wc.version.build_metadata.commit_hash, "dev");

    if (format != .text) {
        var object: wc.value.Object = .empty;
        try object.put(allocator, "version", wc.value.str(wc.version.version));
        try object.put(allocator, "commitHash", wc.value.str(wc.version.build_metadata.commit_hash));
        try object.put(allocator, "buildDate", wc.value.str(wc.version.build_metadata.build_date));
        try object.put(allocator, "isPreRelease", wc.value.boolean(wc.version.build_metadata.is_pre_release));
        try wc.output.printStructured(allocator, stdout, .{ .object = object }, format);
        return;
    }

    try stdout.print("what-changed {s}\n", .{wc.version.version});

    if (is_built) {
        const commit = wc.version.build_metadata.commit_hash;
        try stdout.print("Commit: {s}\n", .{commit[0..@min(8, commit.len)]});
        if (!std.mem.eql(u8, wc.version.build_metadata.build_date, "development")) {
            try stdout.print("Built: {s}\n", .{wc.version.build_metadata.build_date});
        }
        if (wc.version.build_metadata.is_pre_release) {
            try stdout.print("Type: pre-release build\n", .{});
        }
    } else {
        try stdout.print("Built from source, not from a release.\n", .{});
    }
}

//
// Builds the `version` command. Returns it owned by the caller.
//
pub fn buildVersionCommand(allocator: std.mem.Allocator) !*Command {
    const cmd = try Command.create(allocator, "version");
    errdefer cmd.destroy(allocator);

    _ = cmd
        .description("Print the version and which build this is.")
        .option(allocator, "--output <format>", "How to render the result: text, json or yaml.", .{ .default = .{ .string = "text" } })
        .action(struct {
            pub fn run(gpa: std.mem.Allocator, io: std.Io, command: *Command) anyerror!void {
                _ = io;
                try versionCommand(gpa, command.output.out.?, command.output.err.?, command.get_option_value("output").?.string);
            }
        }.run);
    return cmd;
}

test {
    //
    // The tests live in their own file so a change to them is never mistaken for a change
    // to the code. Nothing else imports that file, so naming it here is what runs it.
    //
    _ = @import("version.test.zig");
}
