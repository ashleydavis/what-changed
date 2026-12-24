const std = @import("std");
const wc = @import("what-changed");
const changes = @import("changes.zig");
const testing = std.testing;
const harness = @import("test/harness.zig");

const ONE_TARGET_CONFIG = "targets:\n  - name: unit\n    paths:\n      - src\n";

test "changesCommand lists the changes without grouping them" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, ONE_TARGET_CONFIG, &.{.{ "src/a.ts", "one" }});

    try wc.run.runBaseline(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, &scenario.captured.writer, &scenario.errors.writer, .{}, &.{});
    try scenario.write(testing.io, "src/a.ts", "edited");
    scenario.clear();

    try changes.changesCommand(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, "linux", &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "Changed since the baseline:") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "src/a.ts") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "unit:") == null);
}

test "changesCommand honours --output" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, ONE_TARGET_CONFIG, &.{.{ "src/a.ts", "one" }});

    try changes.changesCommand(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, "linux", &scenario.captured.writer, &scenario.errors.writer, .{ .output = "json" });
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "\"changed\"") != null);
}

test "buildChangesCommand declares the options and help the command line promises" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = try changes.buildChangesCommand(allocator);
    defer command.destroy(allocator);

    try testing.expectEqualStrings("changes", command.get_name());
    try testing.expect(command.find_option("--config") != null);
    try testing.expectEqualStrings("text", command.find_option("--output").?.default_value.?.string);
}
