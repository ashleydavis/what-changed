const std = @import("std");
const value = @import("value.zig");
const output = @import("output.zig");
const testing = std.testing;

test "parseOutputFormat defaults to text when nothing is given" {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    try testing.expectEqual(output.OutputFormat.text, try output.parseOutputFormat(null, &errors.writer));
}

test "parseOutputFormat accepts every format it lists" {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    try testing.expectEqual(output.OutputFormat.text, try output.parseOutputFormat("text", &errors.writer));
    try testing.expectEqual(output.OutputFormat.json, try output.parseOutputFormat("json", &errors.writer));
    try testing.expectEqual(output.OutputFormat.yaml, try output.parseOutputFormat("yaml", &errors.writer));
}

test "parseOutputFormat ignores case" {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    try testing.expectEqual(output.OutputFormat.json, try output.parseOutputFormat("JSON", &errors.writer));
    try testing.expectEqual(output.OutputFormat.yaml, try output.parseOutputFormat("Yaml", &errors.writer));
}

test "parseOutputFormat refuses an unknown format and names the accepted ones" {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    try testing.expectError(error.Failed, output.parseOutputFormat("xml", &errors.writer));
    try testing.expectEqualStrings("Unknown --output format \"xml\". Use one of: text, json, yaml.\n", errors.written());
}

test "parseOutputFormat refuses an empty format" {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    try testing.expectError(error.Failed, output.parseOutputFormat("", &errors.writer));
}

test "renderStructured renders json and yaml from the same object" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var names = value.newArray(allocator);
    try names.append(value.str("unit"));

    var root: value.Object = .empty;
    try root.put(allocator, "targets", .{ .array = names });

    try testing.expectEqualStrings(
        \\{
        \\  "targets": [
        \\    "unit"
        \\  ]
        \\}
    , try output.renderStructured(allocator, .{ .object = root }, .json));

    try testing.expectEqualStrings(
        \\targets:
        \\  - unit
    , try output.renderStructured(allocator, .{ .object = root }, .yaml));
}

test "printStructured writes the rendering and one newline" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var root: value.Object = .empty;
    try root.put(allocator, "targets", .{ .array = value.newArray(allocator) });

    var captured = std.Io.Writer.Allocating.init(allocator);
    var stdout = output.Output{ .writer = &captured.writer };
    try output.printStructured(allocator, &stdout, .{ .object = root }, .yaml);

    try testing.expectEqualStrings("targets: []\n", captured.written());
    try testing.expect(!stdout.failed);
}

test "Output writes lines and blank lines" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var captured = std.Io.Writer.Allocating.init(allocator);
    var stdout = output.Output{ .writer = &captured.writer };

    stdout.line("first {d}", .{1});
    stdout.blank();
    stdout.line("last", .{});

    try testing.expectEqualStrings("first 1\n\nlast\n", captured.written());
    try testing.expect(!stdout.failed);
}
