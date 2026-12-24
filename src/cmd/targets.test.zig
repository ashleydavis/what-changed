const std = @import("std");
const wc = @import("what-changed");
const targets = @import("targets.zig");
const commander = wc.commander;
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
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, TWO_TARGET_CONFIG, &.{
        .{ "src/a.ts", "one" },
        .{ "documentation/g.txt", "docs" },
    });

    try wc.run.runBaseline(scenario.allocator(), testing.io, null, scenario.temporary.path, &scenario.file_lister, &scenario.captured.writer, &scenario.errors.writer, .{}, &.{});
    try scenario.write(testing.io, "src/a.ts", "edited");
    scenario.clear();

    try targets.targetsCommand(scenario.allocator(), testing.io, null, scenario.temporary.path, &scenario.file_lister, "linux", &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expectEqualStrings("unit\n", scenario.printed());
}

test "targetsListCommand names every runnable target whatever has changed" {
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, TWO_TARGET_CONFIG, &.{.{ "src/a.ts", "one" }});

    try wc.run.runBaseline(scenario.allocator(), testing.io, null, scenario.temporary.path, &scenario.file_lister, &scenario.captured.writer, &scenario.errors.writer, .{}, &.{});

    scenario.clear();
    try targets.targetsCommand(scenario.allocator(), testing.io, null, scenario.temporary.path, &scenario.file_lister, "linux", &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expectEqualStrings("", scenario.printed());

    scenario.clear();
    try targets.targetsListCommand(scenario.allocator(), testing.io, scenario.temporary.path, "linux", &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expectEqualStrings("unit\ndocumentation\n", scenario.printed());
}

test "targetsListCommand excludes a target that cannot run here" {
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

    try targets.targetsListCommand(scenario.allocator(), testing.io, scenario.temporary.path, "linux", &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expectEqualStrings("here-only\n", scenario.printed());
}

test "buildTargetsCommand declares the list subcommand and turns positional options on" {
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = targets.buildTargetsCommand(scenario.allocator());

    try testing.expectEqualStrings("targets", command.command_name);
    try testing.expect(command.positional_options);
    try testing.expect(command.findSubcommand("list") != null);
    try testing.expect(command.findSubcommand("list").?.findOption("--output") != null);
}

test "--output after list reaches the subcommand rather than its parent" {
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = targets.buildTargetsCommand(scenario.allocator());

    //
    // The real action reads the process's working directory, so parsing through to it would report
    // on whatever directory the tests run in. A parse that runs nothing still fills in what the
    // action would have read.
    //
    const list = command.findSubcommand("list").?;
    _ = command.action(harness.doNothing);
    _ = list.action(harness.doNothing);

    var program = commander.Program{ .out = &scenario.captured.writer, .err = &scenario.errors.writer };
    try commander.parse(scenario.allocator(), testing.io, &program, command, &.{ "list", "--output", "json" });

    //
    // The regression guard, driven through the parser: the request for json has to reach the
    // subcommand.
    //
    try testing.expectEqualStrings("json", list.optionValue("output").?);
}
