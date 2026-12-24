const std = @import("std");
const wc = @import("what-changed");
const version = @import("version.zig");
const testing = std.testing;
const harness = @import("test/harness.zig");

test "versionCommand names the tool and its version" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try version.versionCommand(allocator, &scenario.captured.writer, &scenario.errors.writer, null);

    //
    // Which version, not what it is: the release workflow rewrites the value, so asserting it would
    // fail on exactly the builds that ship.
    //
    try testing.expect(std.mem.startsWith(u8, scenario.printed(), "what-changed "));
    try testing.expect(scenario.printed().len > "what-changed \n".len);
}

test "versionCommand says a working copy is not a release" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try version.versionCommand(allocator, &scenario.captured.writer, &scenario.errors.writer, null);

    //
    // True of a build from source, which is what this test runs as. A release build says which
    // commit it came from instead, and the branch for that is exercised by reading the metadata.
    //
    if (std.mem.eql(u8, wc.version.build_metadata.commit_hash, "dev")) {
        try testing.expect(std.mem.indexOf(u8, scenario.printed(), "Built from source, not from a release.") != null);
    } else {
        try testing.expect(std.mem.indexOf(u8, scenario.printed(), "Commit: ") != null);
    }
}

test "versionCommand renders every field as json" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try version.versionCommand(allocator, &scenario.captured.writer, &scenario.errors.writer, "json");

    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "\"version\"") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "\"commitHash\"") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "\"buildDate\"") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "\"isPreRelease\"") != null);
}

test "versionCommand renders yaml too" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try version.versionCommand(allocator, &scenario.captured.writer, &scenario.errors.writer, "yaml");
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "version:") != null);

    //
    // That the field is rendered, not what it holds. A tagged release stamps it false and a
    // pre-release stamps it true, so asserting either value fails on exactly the builds that ship.
    //
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "isPreRelease:") != null);
}

test "versionCommand refuses an unknown format" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try testing.expectError(error.Failed, version.versionCommand(allocator, &scenario.captured.writer, &scenario.errors.writer, "xml"));
    try testing.expect(std.mem.indexOf(u8, scenario.errors.written(), "Unknown --output format") != null);
}

test "buildVersionCommand declares only --output" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = try version.buildVersionCommand(allocator);
    defer command.destroy(allocator);

    try testing.expectEqualStrings("version", command.get_name());
    try testing.expect(command.find_option("--output") != null);
    try testing.expect(command.find_option("--config") == null);
}

test "the version command runs through the parser" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = try version.buildVersionCommand(allocator);
    defer command.destroy(allocator);

    try harness.parseArguments(allocator, scenario, testing.io, command, &.{ "--output", "json" });

    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "\"commitHash\"") != null);
}
