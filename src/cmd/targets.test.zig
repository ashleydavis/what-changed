const std = @import("std");
const wc = @import("what-changed");
const targets = @import("targets.zig");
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

test "targetsCommand names only the affected targets" {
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

    try targets.targetsCommand(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, "linux", &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expectEqualStrings("unit\n", scenario.printed());
}

test "targetsListCommand names every runnable target whatever has changed" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, TWO_TARGET_CONFIG, &.{.{ "src/a.ts", "one" }});

    try wc.run.runBaseline(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, &scenario.captured.writer, &scenario.errors.writer, .{}, &.{});

    scenario.clear();
    try targets.targetsCommand(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, "linux", &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expectEqualStrings("", scenario.printed());

    scenario.clear();
    try targets.targetsListCommand(allocator, testing.io, scenario.temporary.path, "linux", &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expectEqualStrings("unit\ndocumentation\n", scenario.printed());
}

test "targetsListCommand excludes a target that cannot run here" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io,
        \\targets:
        \\  - name: here-only
        \\    paths:
        \\      - src
        \\    platforms:
        \\      - linux
        \\  - name: elsewhere-only
        \\    paths:
        \\      - src
        \\    platforms:
        \\      - darwin
    , &.{.{ "src/a.ts", "one" }});

    try targets.targetsListCommand(allocator, testing.io, scenario.temporary.path, "linux", &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expectEqualStrings("here-only\n", scenario.printed());
}

test "buildTargetsCommand declares the list subcommand" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = try targets.buildTargetsCommand(allocator);
    defer command.destroy(allocator);

    try testing.expectEqualStrings("targets", command.get_name());
    try testing.expect(command.find_command("list") != null);
    try testing.expect(command.find_command("list").?.find_option("--output") != null);
}

test "--output after list reaches the subcommand rather than its parent" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = try targets.buildTargetsCommand(allocator);
    defer command.destroy(allocator);

    //
    // The real action reads the process's working directory, so parsing through to it would report
    // on whatever directory the tests run in. A parse that runs nothing still fills in what the
    // action would have read.
    //
    const list = command.find_command("list").?;
    _ = command.action(harness.doNothing);
    _ = list.action(harness.doNothing);

    try harness.parseArguments(allocator, scenario, testing.io, command, &.{ "list", "--output", "json" });

    //
    // The regression guard, driven through the parser: the request for json has to reach the
    // subcommand.
    //
    try testing.expectEqualStrings("json", list.get_option_value("output").?.string);
}
