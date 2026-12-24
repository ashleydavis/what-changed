const std = @import("std");
const wc = @import("what-changed");
const summary = @import("summary.zig");
const testing = std.testing;
const harness = @import("test/harness.zig");

const TWO_TARGET_CONFIG =
    \\targets:
    \\  - name: unit
    \\    paths:
    \\      - src
    \\  - name: documentation
    \\    paths:
    \\      - documentation
;

test "summaryCommand groups the changes under their targets" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, TWO_TARGET_CONFIG, &.{
        .{ "src/a.ts", "one" },
        .{ "documentation/g.txt", "docs" },
    });

    try wc.run.runBaseline(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, &scenario.captured.writer, &scenario.errors.writer, .{}, &.{});
    try scenario.write(testing.io, "src/a.ts", "edited");
    scenario.clear();

    try summary.summaryCommand(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, "linux", &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "unit: 1 changed") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "documentation: unchanged") != null);
}

test "summaryCommand honours --output" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, TWO_TARGET_CONFIG, &.{.{ "src/a.ts", "one" }});

    try summary.summaryCommand(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, "linux", &scenario.captured.writer, &scenario.errors.writer, .{ .output = "json" });
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "\"appliesHere\"") != null);
}

test "buildSummaryCommand declares the options and help the command line promises" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = try summary.buildSummaryCommand(allocator);
    defer command.destroy(allocator);

    try testing.expectEqualStrings("summary", command.get_name());
    try testing.expect(command.find_option("--config") != null);
    try testing.expect(command.find_option("--output") != null);
    try testing.expectEqualStrings("text", command.find_option("--output").?.default_value.?.string);
    try testing.expect(command.action_handler != null);
}

test "the summary command takes its options through the parser" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = try summary.buildSummaryCommand(allocator);
    defer command.destroy(allocator);

    //
    // The real action reads the process's working directory, so parsing through to it would report
    // on whatever directory the tests run in. A parse that runs nothing still fills in what the
    // action would have read.
    //
    _ = command.action(harness.doNothing);

    try harness.parseArguments(allocator, scenario, testing.io, command, &.{ "--config", "other.yaml" });

    try testing.expectEqualStrings("other.yaml", command.get_option_value("config").?.string);
    try testing.expectEqualStrings("text", command.get_option_value("output").?.string);
}
