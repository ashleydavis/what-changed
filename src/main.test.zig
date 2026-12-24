const std = @import("std");
const builtin = @import("builtin");
const main = @import("main.zig");
const testing = std.testing;
const harness = @import("cmd/test/harness.zig");
const wc = @import("what-changed");

test "platformName uses the names a config is written against" {
    //
    // Node's names, not Zig's: "darwin" rather than "macos", "win32" rather than "windows". A config
    // saying `platforms: [darwin]` has to keep meaning macOS.
    //
    const name = main.platformName();
    try testing.expect(name.len > 0);
    try testing.expect(std.mem.indexOfScalar(u8, name, ' ') == null);

    switch (builtin.os.tag) {
        .linux => try testing.expectEqualStrings("linux", name),
        .macos => try testing.expectEqualStrings("darwin", name),
        .windows => try testing.expectEqualStrings("win32", name),
        else => {},
    }
}

test "buildProgram declares every command the tool has" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const program = try main.buildProgram(allocator);
    defer program.destroy(allocator);

    for ([_][]const u8{ "summary", "changes", "targets", "baseline", "cache", "version" }) |name| {
        try testing.expect(program.find_command(name) != null);
    }

    //
    // The program declares no --config of its own. Declaring it in both places makes the parser
    // resolve it to the program's copy, where nothing reads it.
    //
    try testing.expect(program.find_option("--config") == null);
}

test "the program help names every command and the usage line a script looks for" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const program = try main.buildProgram(allocator);
    defer program.destroy(allocator);

    try testing.expectError(error.CommanderError, harness.parseArguments(allocator, scenario, testing.io, program, &.{"--help"}));
    try testing.expectEqual(@as(u8, 0), program.exit_error.?.exit_code);

    const help = scenario.printed();
    try testing.expect(std.mem.startsWith(u8, help, "Usage: what-changed [options] [command]"));
    for ([_][]const u8{ "summary", "changes", "targets", "baseline", "cache", "version" }) |name| {
        try testing.expect(std.mem.indexOf(u8, help, name) != null);
    }
    try testing.expect(std.mem.indexOf(u8, help, "what-changed targets list") != null);

    //
    // Printing usage rather than reporting is the point of the no-command case: the first thing
    // someone tries must not have a side effect they did not ask for.
    //
    try testing.expect(std.mem.indexOf(u8, help, "Changed since the baseline") == null);
}

test "the program's help option is --help, and -h is not one of its spellings" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const program = try main.buildProgram(allocator);
    defer program.destroy(allocator);

    const help = try program.help_information(allocator, .{});
    try testing.expect(std.mem.indexOf(u8, help, "  --help ") != null);
    try testing.expect(std.mem.indexOf(u8, help, "-h, --help") == null);
    try testing.expect(std.mem.indexOf(u8, help, "  -v, --version ") != null);

    try testing.expectError(error.CommanderError, harness.parseArguments(allocator, scenario, testing.io, program, &.{"-h"}));
    try testing.expectEqualStrings("error: unknown option '-h'\n", scenario.errors.written());
}

test "-v prints the version" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const program = try main.buildProgram(allocator);
    defer program.destroy(allocator);

    try testing.expectError(error.CommanderError, harness.parseArguments(allocator, scenario, testing.io, program, &.{"-v"}));
    try testing.expectEqual(@as(u8, 0), program.exit_error.?.exit_code);
    try testing.expectEqualStrings(wc.version.version ++ "\n", scenario.printed());
}

test "an unknown option is refused through the whole program" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const program = try main.buildProgram(allocator);
    defer program.destroy(allocator);

    try testing.expectError(error.CommanderError, harness.parseArguments(allocator, scenario, testing.io, program, &.{"--nosuchoption"}));
    try testing.expectEqual(@as(u8, 1), program.exit_error.?.exit_code);
    try testing.expectEqualStrings("error: unknown option '--nosuchoption'\n", scenario.errors.written());
}

test "--config reaches the subcommand it follows" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const program = try main.buildProgram(allocator);
    defer program.destroy(allocator);

    //
    // The real action reads the process's working directory, so parsing through to it would report
    // on whatever directory the tests run in. A parse that runs nothing still fills in what the
    // action would have read.
    //
    const targets = program.find_command("targets").?;
    _ = targets.action(harness.doNothing);

    try harness.parseArguments(allocator, scenario, testing.io, program, &.{ "targets", "--config", "other.yaml" });
    try testing.expectEqualStrings("other.yaml", targets.get_option_value("config").?.string);
}

test "an action's failure comes back from the parse with its own message" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const program = try main.buildProgram(allocator);
    defer program.destroy(allocator);

    //
    // `version`, because its action is the one that reads nothing from the process.
    //
    try testing.expectError(error.Failed, harness.parseArguments(allocator, scenario, testing.io, program, &.{ "version", "--output", "xml" }));
    try testing.expect(std.mem.indexOf(u8, scenario.errors.written(), "Unknown --output format") != null);
}

test "configureCommands gives every command the writers and hands stops back from the parse" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const program = try main.buildProgram(allocator);
    defer program.destroy(allocator);

    main.configureCommands(program, .{ .out = &scenario.captured.writer, .err = &scenario.errors.writer });

    const capture = program.find_command("baseline").?.find_command("capture").?;
    try testing.expect(capture.output.out == &scenario.captured.writer);
    try testing.expect(capture.output.err == &scenario.errors.writer);

    //
    // Without the override a mistake on the command line would end the test process.
    //
    try testing.expectError(error.CommanderError, program.parse(allocator, testing.io, &.{ "baseline", "capture", "--nosuchoption" }, .{ .from = .user }));
    try testing.expectEqualStrings("error: unknown option '--nosuchoption'\n", scenario.errors.written());
}

test "__run prints the program help and succeeds when there are no arguments" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try testing.expectEqual(@as(u8, 0), try main.__run(allocator, testing.io, &.{}, &scenario.captured.writer, &scenario.errors.writer));
    try testing.expect(std.mem.startsWith(u8, scenario.printed(), "Usage: what-changed"));
    try testing.expectEqualStrings("", scenario.errors.written());
}

test "__run returns commander's exit code when the parse stops" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try testing.expectEqual(@as(u8, 0), try main.__run(allocator, testing.io, &.{"--version"}, &scenario.captured.writer, &scenario.errors.writer));
    try testing.expectEqualStrings(wc.version.version ++ "\n", scenario.printed());

    try testing.expectEqual(@as(u8, 1), try main.__run(allocator, testing.io, &.{"--nosuchoption"}, &scenario.captured.writer, &scenario.errors.writer));
    try testing.expectEqualStrings("error: unknown option '--nosuchoption'\n", scenario.errors.written());
}

test "__run runs the action the command line names and passes on its failure" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    //
    // `version` reads nothing from the process, so it is the action a test can run for real.
    //
    try testing.expectEqual(@as(u8, 0), try main.__run(allocator, testing.io, &.{ "version", "--output", "json" }, &scenario.captured.writer, &scenario.errors.writer));
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), wc.version.version) != null);

    try testing.expectError(error.Failed, main.__run(allocator, testing.io, &.{ "version", "--output", "xml" }, &scenario.captured.writer, &scenario.errors.writer));
}
