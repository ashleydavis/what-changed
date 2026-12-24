const std = @import("std");
const commander = @import("commander");
const wc = @import("what-changed");
const main = @import("../../main.zig");

//
// What the command tests are driven with: a throwaway project on disk, a file list the test chose,
// and somewhere to collect what was printed.
//
// The commands take all of this as arguments rather than reading the process, which is what lets a
// test run a real command end to end without a git repository, without touching the working
// directory, and without capturing the process's output.
//

//
// Answers with the files the scenario last wrote, in place of asking git.
// Public only so the tests in harness.test.zig can reach it. Nothing else calls it.
//
//
pub fn listFromScenario(lister: *const wc.list_files.FileLister, io: std.Io, environ: ?*const std.process.Environ.Map, allocator: std.mem.Allocator, root_dir: []const u8, stderr: *std.Io.Writer) ![][]const u8 {
    _ = io;
    _ = environ;
    _ = root_dir;
    // Named because this stands in for `wc.list_files.listRepoFiles`, whose signature it has to
    // match to be assigned to the same function pointer. Nothing here can fail, so nothing records
    // a reason.
    _ = stderr;
    return allocator.dupe([]const u8, lister.files);
}

//
// An action that does nothing, put in place of a command's real one so a test can parse through to
// the command and read back what the parse gave it.
//
pub fn doNothing(gpa: std.mem.Allocator, io: std.Io, command: *commander.Command) anyerror!void {
    _ = gpa;
    _ = io;
    _ = command;
}

//
// Gives a command and every command under it the scenario's writers, then parses the user's
// arguments with it, as `main` does. A stop for help, the version or a mistake on the command line
// comes back as `error.CommanderError`.
//
pub fn parseArguments(scenario: *Scenario, io: std.Io, command: *commander.Command, arguments: []const [:0]const u8) !void {
    main.configureCommands(command, .{ .out = &scenario.captured.writer, .err = &scenario.errors.writer });
    _ = try command.parse(scenario.allocator(), io, arguments, .{ .from = .user });
}

//
// One test's project, output and failure, all torn down together.
//
pub const Scenario = struct {
    arena: std.heap.ArenaAllocator,
    temporary: wc.files.TemporaryDir,
    captured: std.Io.Writer.Allocating,
    errors: std.Io.Writer.Allocating,

    //
    // Answers with the files `project` wrote.
    //
    file_lister: wc.list_files.FileLister,

    //
    // Makes an empty project in a throwaway directory.
    //
    pub fn create(io: std.Io) !*Scenario {
        const scenario = try std.testing.allocator.create(Scenario);
        scenario.* = .{
            .arena = std.heap.ArenaAllocator.init(std.testing.allocator),
            .temporary = undefined,
            .captured = undefined,
            .errors = undefined,
            .file_lister = .{ .list = listFromScenario },
        };
        scenario.temporary = try wc.files.TemporaryDir.create(io, std.testing.allocator);
        scenario.captured = std.Io.Writer.Allocating.init(scenario.arena.allocator());
        scenario.errors = .init(std.testing.allocator);
        return scenario;
    }

    //
    // Removes the project and everything allocated for it.
    //
    pub fn destroy(self: *Scenario, io: std.Io) void {
        self.temporary.destroy(io, std.testing.allocator);
        self.errors.deinit();
        self.arena.deinit();
        std.testing.allocator.destroy(self);
    }

    //
    // Where this scenario's memory comes from.
    //
    pub fn allocator(self: *Scenario) std.mem.Allocator {
        return self.arena.allocator();
    }

    //
    // Writes one file into the project, without adding it to the file list.
    //
    pub fn write(self: *Scenario, io: std.Io, sub_path: []const u8, contents: []const u8) !void {
        try self.temporary.write(io, std.testing.allocator, sub_path, contents);
    }

    //
    // Writes a config and the files it describes, and points the lister at them.
    //
    pub fn project(self: *Scenario, io: std.Io, config_text: []const u8, tree: []const struct { []const u8, []const u8 }) !void {
        try self.temporary.write(io, std.testing.allocator, "what-changed.yaml", config_text);

        var paths: std.ArrayList([]const u8) = .empty;
        for (tree) |entry| {
            try self.temporary.write(io, std.testing.allocator, entry[0], entry[1]);
            try paths.append(self.allocator(), entry[0]);
        }
        self.file_lister.files = try paths.toOwnedSlice(self.allocator());
    }

    //
    // What has been printed so far.
    //
    pub fn printed(self: *Scenario) []const u8 {
        return self.captured.written();
    }

    //
    // Forgets what has been printed, so one test can check several commands in turn.
    //
    pub fn clear(self: *Scenario) void {
        self.captured.clearRetainingCapacity();
    }
};

test {
    //
    // The tests live in their own file so a change to them is never mistaken for a change
    // to the code. Nothing else imports that file, so naming it here is what runs it.
    //
    _ = @import("harness.test.zig");
}
