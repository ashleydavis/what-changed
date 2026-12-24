const std = @import("std");
const harness = @import("harness.zig");
const wc = @import("what-changed");
const commander = @import("commander");
const testing = std.testing;

test "a scenario gives each test its own empty project" {
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try testing.expectEqualStrings("", scenario.printed());
    try testing.expect(!try scenario.temporary.has(testing.io, testing.allocator, "what-changed.yaml"));
}

test "project writes the config and the files, and the lister reports them" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, "targets:\n  - name: unit\n    paths:\n      - src\n", &.{ .{ "src/a.ts", "one" }, .{ "src/b.ts", "two" } });

    try testing.expect(try scenario.temporary.has(testing.io, testing.allocator, "what-changed.yaml"));
    try testing.expect(try scenario.temporary.has(testing.io, testing.allocator, "src/a.ts"));

    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    const listed = try harness.listFromScenario(&scenario.file_lister, testing.io, null, allocator, scenario.temporary.path, &errors.writer);
    try testing.expectEqual(@as(usize, 2), listed.len);
    try testing.expectEqualStrings("src/a.ts", listed[0]);
}

test "clear forgets what was printed" {
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.captured.writer.print("something\n", .{});
    try testing.expectEqualStrings("something\n", scenario.printed());

    scenario.clear();
    try testing.expectEqualStrings("", scenario.printed());
}

test "doNothing runs without printing anything" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = try commander.Command.create(allocator, "summary");
    defer command.destroy(allocator);
    try harness.doNothing(allocator, testing.io, command);

    try testing.expectEqualStrings("", scenario.printed());
    try testing.expectEqualStrings("", scenario.errors.written());
}

test "parseArguments parses the user's arguments with the scenario's writers" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = try commander.Command.create(allocator, "summary");
    defer command.destroy(allocator);

    _ = command.option(allocator, "--config <path>", "The config file.", .{});

    try testing.expectError(error.CommanderError, harness.parseArguments(allocator, scenario, testing.io, command, &.{"--nosuchoption"}));
    try testing.expectEqualStrings("error: unknown option '--nosuchoption'\n", scenario.errors.written());
}
