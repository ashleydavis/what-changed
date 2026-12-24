const std = @import("std");
const baseline = @import("baseline.zig");
const testing = std.testing;
const harness = @import("test/harness.zig");
const wc = @import("what-changed");

test "resolveBaselinePath resolves the config's path against the config's directory" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.write(testing.io, "what-changed.yaml", "baselinePath: recorded/base.json\ntargets:\n  - name: unit\n    paths:\n      - src\n");

    const path = try baseline.resolveBaselinePath(allocator, testing.io, scenario.temporary.path, &scenario.errors.writer, .{});
    try testing.expect(std.mem.endsWith(u8, path, "/recorded/base.json"));
    try testing.expect(std.mem.startsWith(u8, path, scenario.temporary.path));
}

test "resolveBaselinePath falls back to the default location" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.write(testing.io, "what-changed.yaml", "targets:\n  - name: unit\n    paths:\n      - src\n");

    try testing.expect(std.mem.endsWith(u8, try baseline.resolveBaselinePath(allocator, testing.io, scenario.temporary.path, &scenario.errors.writer, .{}), "/.what-changed/baseline.json"));
}

test "baselineShowCommand says nothing is captured when nothing is" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.write(testing.io, "what-changed.yaml", "targets:\n  - name: unit\n    paths:\n      - src\n");

    try baseline.baselineShowCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "Baseline file: ") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "No target has been captured yet") != null);
}

test "baselineShowCommand says a damaged baseline is there rather than never captured" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.write(testing.io, "what-changed.yaml", "targets:\n  - name: unit\n    paths:\n      - src\n");
    try scenario.write(testing.io, ".what-changed/baseline.json", "{ not json");

    try baseline.baselineShowCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{});

    //
    // The file is sitting right there, so saying nothing has ever been captured would send someone
    // looking for a capture step that already ran.
    //
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "The file is there and is not valid JSON.") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "No target has been captured yet") == null);
}

test "baselineShowCommand says a baseline holding the wrong kind of JSON is there" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.write(testing.io, "what-changed.yaml", "targets:\n  - name: unit\n    paths:\n      - src\n");
    try scenario.write(testing.io, ".what-changed/baseline.json", "[1, 2]");

    try baseline.baselineShowCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "The file is there and does not hold a JSON object.") != null);
}

test "baselineShowCommand reports the file's status in json" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.write(testing.io, "what-changed.yaml", "targets:\n  - name: unit\n    paths:\n      - src\n");
    try scenario.write(testing.io, ".what-changed/baseline.json", "{ not json");

    try baseline.baselineShowCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{ .output = "json" });
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "\"status\": \"notJson\"") != null);

    scenario.clear();

    //
    // A project that has captured nothing reports "absent", so a script can tell the two apart the
    // same way the text output does.
    //
    var fresh = try harness.Scenario.create(testing.io);
    defer fresh.destroy(testing.io);
    try fresh.write(testing.io, "what-changed.yaml", "targets:\n  - name: unit\n    paths:\n      - src\n");

    try baseline.baselineShowCommand(allocator, testing.io, fresh.temporary.path, &fresh.captured.writer, &fresh.errors.writer, .{ .output = "json" });
    try testing.expect(std.mem.indexOf(u8, fresh.printed(), "\"status\": \"absent\"") != null);
}

test "baselineShowCommand counts each captured target, in name order" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, "targets:\n  - name: unit\n    paths:\n      - src\n  - name: docs\n    paths:\n      - documentation\n", &.{
        .{ "src/a.ts", "one" },
        .{ "src/b.ts", "two" },
        .{ "documentation/g.txt", "docs" },
    });

    try baseline.baselineSetCommand(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, &scenario.captured.writer, &scenario.errors.writer, .{}, &.{});
    scenario.clear();

    try baseline.baselineShowCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "2 target(s) captured:") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "  docs: 1 file(s)") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "  unit: 2 file(s)") != null);
}

test "baselineShowCommand renders json when asked" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, "targets:\n  - name: unit\n    paths:\n      - src\n", &.{.{ "src/a.ts", "one" }});

    try baseline.baselineSetCommand(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, &scenario.captured.writer, &scenario.errors.writer, .{}, &.{});
    scenario.clear();

    try baseline.baselineShowCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{ .output = "json" });
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "\"baselinePath\"") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "\"name\": \"unit\"") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "\"fileCount\": 1") != null);
}

test "baselineResetCommand empties the baseline and says so" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, "targets:\n  - name: unit\n    paths:\n      - src\n", &.{.{ "src/a.ts", "one" }});

    try baseline.baselineSetCommand(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, &scenario.captured.writer, &scenario.errors.writer, .{}, &.{});
    scenario.clear();

    try baseline.baselineResetCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expectEqualStrings("Baseline reset. The next report will treat every file as new.\n", scenario.printed());

    scenario.clear();
    try baseline.baselineShowCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "No target has been captured yet") != null);
}

test "baselineResetCommand leaves the file behind rather than deleting it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, "targets:\n  - name: unit\n    paths:\n      - src\n", &.{.{ "src/a.ts", "one" }});

    try baseline.baselineResetCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{});

    //
    // Written rather than deleted, for the same reason the cache reset writes: a delete of a
    // computed path can take something real with it if the path is ever wrong.
    //
    try testing.expect(try scenario.temporary.has(testing.io, testing.allocator, ".what-changed/baseline.json"));
}

test "baselineSetCommand hands the names through to the run" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, "targets:\n  - name: unit\n    paths:\n      - src\n  - name: docs\n    paths:\n      - documentation\n", &.{
        .{ "src/a.ts", "one" },
        .{ "documentation/g.txt", "docs" },
    });

    try baseline.baselineSetCommand(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, &scenario.captured.writer, &scenario.errors.writer, .{}, &.{"unit"});
    try testing.expectEqualStrings("Captured the baseline for 1 target(s): unit.\n", scenario.printed());
}

test "__describeUnusable says what is wrong with a file that is there, and nothing otherwise" {
    try testing.expect(baseline.__describeUnusable(.{ .object = .null }) == null);
    try testing.expect(baseline.__describeUnusable(.absent) == null);
    try testing.expectEqualStrings("The file is there and could not be read.", baseline.__describeUnusable(.{ .unreadable = error.AccessDenied }).?);
    try testing.expectEqualStrings("The file is there and is not valid JSON.", baseline.__describeUnusable(.not_json).?);
    try testing.expectEqualStrings("The file is there and does not hold a JSON object.", baseline.__describeUnusable(.not_an_object).?);
}

test "buildBaselineCommand declares capture, reset and show, with capture's aliases" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = try baseline.buildBaselineCommand(allocator);
    defer command.destroy(allocator);

    try testing.expectEqualStrings("baseline", command.get_name());
    try testing.expect(command.find_command("capture") != null);
    try testing.expect(command.find_command("update") != null);
    try testing.expect(command.find_command("set") != null);
    try testing.expect(command.find_command("reset") != null);
    try testing.expect(command.find_command("show") != null);

    //
    // Capture takes names and a config, and deliberately no --output: it prints one line of prose.
    //
    const capture = command.find_command("capture").?;
    try testing.expect(capture.registered_arguments.items.len == 1);
    try testing.expect(capture.find_option("--config") != null);
    try testing.expect(capture.find_option("--output") == null);
}

test "baseline capture takes its target names through the parser" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = try baseline.buildBaselineCommand(allocator);
    defer command.destroy(allocator);

    //
    // The real action reads the process's working directory, so parsing through to it would report
    // on whatever directory the tests run in. A parse that runs nothing still fills in what the
    // action would have read.
    //
    const capture = command.find_command("capture").?;
    _ = capture.action(harness.doNothing);

    try harness.parseArguments(allocator, scenario, testing.io, command, &.{ "capture", "unit" });

    const names = capture.processed_args.items[0].?.list;
    try testing.expectEqual(@as(usize, 1), names.len);
    try testing.expectEqualStrings("unit", names[0].string);
}

test "the capture help warns against capturing a suite that did not run" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = try baseline.buildBaselineCommand(allocator);
    defer command.destroy(allocator);

    //
    // Asked for on the command line, because the warning is extra text written around the help
    // rather than part of the help itself.
    //
    try testing.expectError(error.CommanderError, harness.parseArguments(allocator, scenario, testing.io, command, &.{ "capture", "--help" }));
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "only after that target has actually passed") != null);
}

test "baselineResetCommand says so when the baseline cannot be written" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    //
    // A file where the directory holding the baseline should be.
    //
    try scenario.project(testing.io, "baselinePath: blocker/baseline.json\ntargets:\n  - name: unit\n    paths:\n      - src\n", &.{.{ "blocker", "not a directory" }});

    try testing.expectError(error.Failed, baseline.baselineResetCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{}));
    try testing.expect(std.mem.startsWith(u8, scenario.errors.written(), "Failed to reset the baseline at \""));
}
