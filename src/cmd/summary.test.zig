const std = @import("std");
const wc = @import("what-changed");
const summary = @import("summary.zig");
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

test "summaryCommand groups the changes under their targets" {
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, TWO_TARGET_CONFIG, &.{
        .{ "src/a.ts", "one" },
        .{ "documentation/g.txt", "docs" },
    });

    try wc.run.runBaseline(scenario.allocator(), testing.io, null, scenario.temporary.path, &scenario.file_lister, &scenario.captured.writer, &scenario.errors.writer, .{}, &.{});
    try scenario.write(testing.io, "src/a.ts", "edited");
    scenario.clear();

    try summary.summaryCommand(scenario.allocator(), testing.io, null, scenario.temporary.path, &scenario.file_lister, "linux", &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "unit: 1 changed") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "documentation: unchanged") != null);
}

test "summaryCommand honours --output" {
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, TWO_TARGET_CONFIG, &.{.{ "src/a.ts", "one" }});

    try summary.summaryCommand(scenario.allocator(), testing.io, null, scenario.temporary.path, &scenario.file_lister, "linux", &scenario.captured.writer, &scenario.errors.writer, .{ .output = "json" });
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "\"appliesHere\"") != null);
}

test "buildSummaryCommand declares the options and help the command line promises" {
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = summary.buildSummaryCommand(scenario.allocator());

    try testing.expectEqualStrings("summary", command.command_name);
    try testing.expect(command.findOption("--config") != null);
    try testing.expect(command.findOption("--output") != null);
    try testing.expectEqualStrings("text", command.findOption("--output").?.default_value.?);
    try testing.expect(command.action_fn != null);
}

test "the summary command takes its options through the parser" {
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = summary.buildSummaryCommand(scenario.allocator());

    //
    // The real action reads the process's working directory, so parsing through to it would report
    // on whatever directory the tests run in. A parse that runs nothing still fills in what the
    // action would have read.
    //
    _ = command.action(harness.doNothing);

    var program = commander.Program{ .out = &scenario.captured.writer, .err = &scenario.errors.writer };
    try commander.parse(scenario.allocator(), testing.io, &program, command, &.{ "--config", "other.yaml" });

    try testing.expectEqualStrings("other.yaml", command.optionValue("config").?);
    try testing.expectEqualStrings("text", command.optionValue("output").?);
}
