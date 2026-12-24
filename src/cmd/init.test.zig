const std = @import("std");
const init = @import("init.zig");
const testing = std.testing;
const harness = @import("test/harness.zig");
const wc = @import("what-changed");

test "writeStarterConfig writes a config when the project has none" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const step = try init.writeStarterConfig(testing.io, allocator, scenario.temporary.path, &scenario.errors.writer);
    try testing.expectEqual(init.InitStep.created, step);

    const written = try scenario.temporary.read(testing.io, allocator, init.STARTER_CONFIG_NAME);
    try testing.expectEqualStrings(init.STARTER_CONFIG, written);
}

test "writeStarterConfig leaves an existing config exactly as it was" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const original = "targets:\n  - name: tuned\n    paths:\n      - lib\n";
    try scenario.write(testing.io, "what-changed.yaml", original);

    const step = try init.writeStarterConfig(testing.io, allocator, scenario.temporary.path, &scenario.errors.writer);
    try testing.expectEqual(init.InitStep.already_present, step);

    //
    // Byte for byte, because a config someone has tuned is not recoverable once it has been written
    // over, and "did not overwrite" is the whole safety of this step.
    //
    try testing.expectEqualStrings(original, try scenario.temporary.read(testing.io, allocator, "what-changed.yaml"));
}

test "writeStarterConfig counts every name the tool looks for as a config" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    //
    // A project with a .yml or .json config is set up. Writing a .yaml beside it would take
    // precedence over the config that project has been using, which is a silent change of answer.
    //
    for ([_][]const u8{ "what-changed.yml", "what-changed.json" }) |name| {
        var scenario = try harness.Scenario.create(testing.io);
        defer scenario.destroy(testing.io);

        try scenario.write(testing.io, name, "targets:\n  - name: tuned\n    paths:\n      - lib\n");

        const step = try init.writeStarterConfig(testing.io, allocator, scenario.temporary.path, &scenario.errors.writer);
        try testing.expectEqual(init.InitStep.already_present, step);
        try testing.expect(!try scenario.temporary.has(testing.io, testing.allocator, "what-changed.yaml"));
    }
}

test "the config writeStarterConfig writes loads and holds the targets it names" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    //
    // What stops the template drifting into something the parser rejects: a starter config that
    // does not load makes the tool unusable for exactly the people who have never used it.
    //
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    _ = try init.writeStarterConfig(testing.io, allocator, scenario.temporary.path, &scenario.errors.writer);

    const config_path = try scenario.temporary.join(allocator, init.STARTER_CONFIG_NAME);
    const config = try wc.config.loadConfig(testing.io, allocator, config_path, &scenario.errors.writer);

    try testing.expectEqual(@as(usize, 2), config.targets.len);
    try testing.expectEqualStrings("compile", config.targets[0].name);
    try testing.expectEqualStrings("test", config.targets[1].name);
}

test "addGitignoreEntry writes a .gitignore when there is none" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const step = try init.addGitignoreEntry(testing.io, allocator, scenario.temporary.path, &scenario.errors.writer);
    try testing.expectEqual(init.InitStep.created, step);

    try testing.expectEqualStrings(".what-changed/\n", try scenario.temporary.read(testing.io, allocator, ".gitignore"));
}

test "addGitignoreEntry appends to a .gitignore that does not ignore it yet" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.write(testing.io, ".gitignore", "node_modules/\ndist/\n");

    const step = try init.addGitignoreEntry(testing.io, allocator, scenario.temporary.path, &scenario.errors.writer);
    try testing.expectEqual(init.InitStep.created, step);

    try testing.expectEqualStrings(
        "node_modules/\ndist/\n.what-changed/\n",
        try scenario.temporary.read(testing.io, allocator, ".gitignore"),
    );
}

test "addGitignoreEntry starts a new line when the file does not end in one" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    //
    // Without this the entry lands on the end of somebody else's line, which silently changes what
    // that line ignores and leaves .what-changed/ ignored by nothing.
    //
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.write(testing.io, ".gitignore", "dist/");

    _ = try init.addGitignoreEntry(testing.io, allocator, scenario.temporary.path, &scenario.errors.writer);

    try testing.expectEqualStrings("dist/\n.what-changed/\n", try scenario.temporary.read(testing.io, allocator, ".gitignore"));
}

test "addGitignoreEntry leaves a file that already ignores it exactly as it was" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const original = "node_modules/\n.what-changed/\ndist/\n";
    try scenario.write(testing.io, ".gitignore", original);

    const step = try init.addGitignoreEntry(testing.io, allocator, scenario.temporary.path, &scenario.errors.writer);
    try testing.expectEqual(init.InitStep.already_present, step);
    try testing.expectEqualStrings(original, try scenario.temporary.read(testing.io, allocator, ".gitignore"));
}

test "addGitignoreEntry recognises the entry however it is written" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    //
    // Git honours the name with and without the trailing slash, and ignores the whitespace around
    // it. Not recognising a spelling git honours would add a second line saying the same thing.
    //
    for ([_][]const u8{ ".what-changed\n", "  .what-changed/  \n", "\t.what-changed/\r\n" }) |contents| {
        var scenario = try harness.Scenario.create(testing.io);
        defer scenario.destroy(testing.io);

        try scenario.write(testing.io, ".gitignore", contents);

        const step = try init.addGitignoreEntry(testing.io, allocator, scenario.temporary.path, &scenario.errors.writer);
        try testing.expectEqual(init.InitStep.already_present, step);
        try testing.expectEqualStrings(contents, try scenario.temporary.read(testing.io, allocator, ".gitignore"));
    }
}

test "addGitignoreEntry says which file it could not write" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    //
    // A project directory that is not there: the read finds no .gitignore, so the entry is written,
    // and that write is the one that fails.
    //
    const missing = try scenario.temporary.join(allocator, "missing");
    try testing.expectError(error.Failed, init.addGitignoreEntry(testing.io, allocator, missing, &scenario.errors.writer));
    try testing.expect(std.mem.startsWith(u8, scenario.errors.written(), "Failed to write \""));
    try testing.expect(std.mem.endsWith(u8, scenario.errors.written(), "\n"));
}

test "__writeGitignore writes the contents it is given" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const gitignore_path = try scenario.temporary.join(allocator, ".gitignore");
    try init.__writeGitignore(testing.io, allocator, gitignore_path, "node_modules/\n", &scenario.errors.writer);
    try testing.expectEqualStrings("node_modules/\n", try scenario.temporary.read(testing.io, allocator, ".gitignore"));
    try testing.expectEqualStrings("", scenario.errors.written());
}

test "__writeGitignore names the file it could not write" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const gitignore_path = try scenario.temporary.join(allocator, "missing/.gitignore");
    try testing.expectError(error.Failed, init.__writeGitignore(testing.io, allocator, gitignore_path, "", &scenario.errors.writer));
    const expected_start = try std.fmt.allocPrint(allocator, "Failed to write \"{s}\": ", .{gitignore_path});
    try testing.expect(std.mem.startsWith(u8, scenario.errors.written(), expected_start));
    try testing.expect(std.mem.endsWith(u8, scenario.errors.written(), "\n"));
}

test "initCommand writes both files and names them" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try init.initCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer);

    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "what-changed.yaml") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), ".gitignore") != null);
    try testing.expect(try scenario.temporary.has(testing.io, testing.allocator, "what-changed.yaml"));
    try testing.expect(try scenario.temporary.has(testing.io, testing.allocator, ".gitignore"));
}

test "initCommand succeeds on a project that is already set up" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.write(testing.io, "what-changed.yaml", "targets:\n  - name: tuned\n    paths:\n      - lib\n");
    try scenario.write(testing.io, ".gitignore", ".what-changed/\n");

    //
    // Not a failure: finding the project already set up is a successful answer to "set this project
    // up", and a build script that runs init before anything else must not fail on the second run.
    //
    try init.initCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "already has a what-changed config") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "already ignores") != null);
}

test "initCommand run twice leaves both files as the first run wrote them" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try init.initCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer);

    const config_after_first = try scenario.temporary.read(testing.io, allocator, "what-changed.yaml");
    const gitignore_after_first = try scenario.temporary.read(testing.io, allocator, ".gitignore");

    scenario.clear();
    try init.initCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer);

    try testing.expectEqualStrings(config_after_first, try scenario.temporary.read(testing.io, allocator, "what-changed.yaml"));
    try testing.expectEqualStrings(gitignore_after_first, try scenario.temporary.read(testing.io, allocator, ".gitignore"));
}

test "buildInitCommand declares init with an action and no options of its own" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const command = try init.buildInitCommand(allocator);
    defer command.destroy(allocator);

    try testing.expectEqualStrings("init", command.get_name());
    try testing.expect(command.action_handler != null);
    try testing.expect(command.options.items.len == 0);
}

test "writeStarterConfig says which file it could not write" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const missing = try scenario.temporary.join(allocator, "missing");
    try testing.expectError(error.Failed, init.writeStarterConfig(testing.io, allocator, missing, &scenario.errors.writer));
    try testing.expect(std.mem.startsWith(u8, scenario.errors.written(), "Failed to write the what-changed config at \""));
}
