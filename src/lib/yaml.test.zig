const std = @import("std");
const value = @import("value.zig");
const yaml = @import("yaml.zig");
const json = @import("json.zig");
const libyaml = @import("libyaml");
const Value = value.Value;
const testing = std.testing;

//
// Parses text in a test, failing the test with the syntax error's own words if it will not parse.
//
pub fn parseForTest(allocator: std.mem.Allocator, text: []const u8) !Value {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    return yaml.parseOrFail(allocator, text, "test YAML", &errors.writer) catch |caught| {
        std.debug.print("{s}\n", .{errors.written()});
        return caught;
    };
}

//
// Checks that text is refused, and that the message says `expected` somewhere in it.
//
pub fn expectRefused(allocator: std.mem.Allocator, text: []const u8, expected: []const u8) !void {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    try testing.expectError(error.Failed, yaml.parseOrFail(allocator, text, "test YAML", &errors.writer));
    if (std.mem.indexOf(u8, errors.written(), expected) == null) {
        std.debug.print("expected \"{s}\" in: {s}\n", .{ expected, errors.written() });
        return error.TestExpectedRefusal;
    }
}

test "isNull, isTrue and isFalse read the words YAML gives a meaning to" {
    try testing.expect(yaml.isNull(""));
    try testing.expect(yaml.isNull("~"));
    try testing.expect(yaml.isNull("null"));
    try testing.expect(yaml.isNull("NULL"));
    try testing.expect(!yaml.isNull("nullish"));

    try testing.expect(yaml.isTrue("true"));
    try testing.expect(yaml.isTrue("True"));
    try testing.expect(!yaml.isTrue("yes"));

    try testing.expect(yaml.isFalse("false"));
    try testing.expect(yaml.isFalse("FALSE"));
    try testing.expect(!yaml.isFalse("no"));
}

test "looksLikeFloat accepts numbers and rejects words" {
    try testing.expect(yaml.looksLikeFloat("1.5"));
    try testing.expect(yaml.looksLikeFloat("-0.25"));
    try testing.expect(yaml.looksLikeFloat("2e10"));
    try testing.expect(yaml.looksLikeFloat("2.5E-3"));
    try testing.expect(yaml.looksLikeFloat("42"));
    try testing.expect(!yaml.looksLikeFloat("inf"));
    try testing.expect(!yaml.looksLikeFloat("nan"));
    try testing.expect(!yaml.looksLikeFloat("1.2.3"));
    try testing.expect(!yaml.looksLikeFloat(""));
    try testing.expect(!yaml.looksLikeFloat("1e"));
    try testing.expect(!yaml.looksLikeFloat(".md"));
}

test "parse reads the config the project ships with" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const parsed = try parseForTest(allocator,
        \\always:
        \\  - package.json
        \\  - mise.toml
        \\
        \\ignore:
        \\  - .md
        \\
        \\targets:
        \\  - name: compile
        \\    paths:
        \\      - src
        \\
        \\  - name: perf
        \\    paths:
        \\      - src
        \\      - perf-tests
    );

    const always = value.get(parsed, "always").?.array;
    try testing.expectEqual(@as(usize, 2), always.items.len);
    try testing.expectEqualStrings("package.json", always.items[0].string);

    const ignore = value.get(parsed, "ignore").?.array;
    try testing.expectEqualStrings(".md", ignore.items[0].string);

    const targets = value.get(parsed, "targets").?.array;
    try testing.expectEqual(@as(usize, 2), targets.items.len);
    try testing.expectEqualStrings("compile", value.get(targets.items[0], "name").?.string);
    try testing.expectEqualStrings("src", value.get(targets.items[0], "paths").?.array.items[0].string);
    try testing.expectEqual(@as(usize, 2), value.get(targets.items[1], "paths").?.array.items.len);
}

test "parse reads a sequence written level with its key" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const parsed = try parseForTest(arena.allocator(),
        \\targets:
        \\- name: alpha
        \\  paths:
        \\  - src
    );

    const targets = value.get(parsed, "targets").?.array;
    try testing.expectEqualStrings("alpha", value.get(targets.items[0], "name").?.string);
    try testing.expectEqualStrings("src", value.get(targets.items[0], "paths").?.array.items[0].string);
}

test "parse reads flow sequences and mappings" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const parsed = try parseForTest(arena.allocator(), "targets: []\nignore: [.md, .txt]\ntarget: { name: alpha, paths: [src] }");

    try testing.expectEqual(@as(usize, 0), value.get(parsed, "targets").?.array.items.len);
    try testing.expectEqualStrings(".txt", value.get(parsed, "ignore").?.array.items[1].string);

    const target = value.get(parsed, "target").?;
    try testing.expectEqualStrings("alpha", value.get(target, "name").?.string);
    try testing.expectEqualStrings("src", value.get(target, "paths").?.array.items[0].string);
}

test "parse reads scalars as the types YAML gives them" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const parsed = try parseForTest(arena.allocator(),
        \\yes: true
        \\no: false
        \\nothing: null
        \\tilde: ~
        \\whole: 42
        \\fraction: 1.5
        \\word: alpha
        \\quoted: "42"
        \\single: 'a b'
        \\empty:
    );

    try testing.expectEqual(true, value.get(parsed, "yes").?.bool);
    try testing.expectEqual(false, value.get(parsed, "no").?.bool);
    try testing.expect(value.get(parsed, "nothing").? == .null);
    try testing.expect(value.get(parsed, "tilde").? == .null);
    try testing.expectEqual(@as(i64, 42), value.get(parsed, "whole").?.integer);
    try testing.expectEqual(@as(f64, 1.5), value.get(parsed, "fraction").?.float);
    try testing.expectEqualStrings("alpha", value.get(parsed, "word").?.string);
    try testing.expectEqualStrings("42", value.get(parsed, "quoted").?.string);
    try testing.expectEqualStrings("a b", value.get(parsed, "single").?.string);
    try testing.expect(value.get(parsed, "empty").? == .null);
}

test "parse reads escapes in a double-quoted string" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const parsed = try parseForTest(arena.allocator(), "text: \"a\\nb\\t\\\"c\\\"\"");
    try testing.expectEqualStrings("a\nb\t\"c\"", value.get(parsed, "text").?.string);
}

test "parse reads a doubled quote inside a single-quoted string" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const parsed = try parseForTest(arena.allocator(), "text: 'it''s here'");
    try testing.expectEqualStrings("it's here", value.get(parsed, "text").?.string);
}

test "parse drops comments and blank lines" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const parsed = try parseForTest(arena.allocator(),
        \\# what-changed's own configuration.
        \\
        \\ignore:
        \\  - .md   # markdown never affects a suite
        \\
    );

    try testing.expectEqualStrings(".md", value.get(parsed, "ignore").?.array.items[0].string);
}

test "parse accepts a leading document marker" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const parsed = try parseForTest(arena.allocator(), "---\nname: alpha\n...");
    try testing.expectEqualStrings("alpha", value.get(parsed, "name").?.string);
}

test "parse refuses a misaligned key under a sequence item" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    try expectRefused(arena.allocator(),
        \\targets:
        \\  - name: alpha
        \\   paths: [bad indent]
    , "at line 3");
}

test "parse refuses a tab used for indentation" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    try expectRefused(arena.allocator(), "targets:\n\t- name: alpha", "at line 2");
}

test "parse refuses an unterminated flow sequence" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    try expectRefused(arena.allocator(), "ignore: [.md, .txt", "not valid YAML");
}

test "parse refuses a second document" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    try expectRefused(arena.allocator(), "name: a\n---\nname: b", "more than one document");
}

test "parse refuses an unsupported YAML feature rather than guessing" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    try expectRefused(arena.allocator(), "base: &anchor\n  name: alpha", "not support");
}

test "parse of an empty document is null" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    try testing.expect(try parseForTest(arena.allocator(), "") == .null);
    try testing.expect(try parseForTest(arena.allocator(), "\n\n# only a comment\n") == .null);
}

test "parse reads a top-level sequence" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const parsed = try parseForTest(arena.allocator(), "- one\n- two");
    try testing.expectEqual(@as(usize, 2), parsed.array.items.len);
    try testing.expectEqualStrings("two", parsed.array.items[1].string);
}

test "parse reads a bare dash carrying a nested block" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const parsed = try parseForTest(arena.allocator(),
        \\targets:
        \\  -
        \\    name: alpha
        \\    paths:
        \\      - src
    );

    const first = value.get(parsed, "targets").?.array.items[0];
    try testing.expectEqualStrings("alpha", value.get(first, "name").?.string);
}

test "parseOrFail names the format and the line" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    try testing.expectError(error.Failed, yaml.parseOrFail(allocator, "targets:\n  - name: alpha\n   paths: [x]\n", "what-changed config", &errors.writer));
    try testing.expect(std.mem.startsWith(u8, errors.written(), "what-changed config is not valid YAML: "));
    try testing.expect(std.mem.indexOf(u8, errors.written(), "line 3") != null);
}

test "needsQuoting quotes only what would read back as something else" {
    try testing.expect(yaml.needsQuoting(""));
    try testing.expect(yaml.needsQuoting("true"));
    try testing.expect(yaml.needsQuoting("null"));
    try testing.expect(yaml.needsQuoting("42"));
    try testing.expect(yaml.needsQuoting("1.5"));
    try testing.expect(yaml.needsQuoting("- leading dash"));
    try testing.expect(yaml.needsQuoting("key: value"));
    try testing.expect(yaml.needsQuoting("trailing "));
    try testing.expect(yaml.needsQuoting("has # comment"));

    try testing.expect(!yaml.needsQuoting("alpha"));
    try testing.expect(!yaml.needsQuoting(".md"));
    try testing.expect(!yaml.needsQuoting("src/a.ts"));
    try testing.expect(!yaml.needsQuoting("what-changed.yaml"));
    try testing.expect(!yaml.needsQuoting("/tmp/x/.what-changed/baseline.json"));
    try testing.expect(!yaml.needsQuoting("5424073a96f9f8a5"));
    try testing.expect(!yaml.needsQuoting("a#b"));
}

test "stringify renders a report the way the yaml package does" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var change: value.Object = .empty;
    try change.put(allocator, "path", value.str("src/a.ts"));
    try change.put(allocator, "kind", value.str("added"));
    try change.put(allocator, "previousHash", value.str(""));

    var changed = value.newArray(allocator);
    try changed.append(.{ .object = change });

    var root: value.Object = .empty;
    try root.put(allocator, "hasBaseline", value.boolean(false));
    try root.put(allocator, "fileCount", value.int(4));
    try root.put(allocator, "changed", .{ .array = changed });

    try testing.expectEqualStrings(
        \\hasBaseline: false
        \\fileCount: 4
        \\changed:
        \\  - path: src/a.ts
        \\    kind: added
        \\    previousHash: ""
    , try yaml.stringify(allocator, .{ .object = root }));
}

test "stringify renders a nested sequence inside a sequence item" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var watched = value.newArray(allocator);
    try watched.append(value.str("src"));
    try watched.append(value.str("scripts"));

    var target: value.Object = .empty;
    try target.put(allocator, "name", value.str("unit"));
    try target.put(allocator, "watchedPaths", .{ .array = watched });
    try target.put(allocator, "changed", .{ .array = value.newArray(allocator) });

    var targets = value.newArray(allocator);
    try targets.append(.{ .object = target });

    var root: value.Object = .empty;
    try root.put(allocator, "targets", .{ .array = targets });

    try testing.expectEqualStrings(
        \\targets:
        \\  - name: unit
        \\    watchedPaths:
        \\      - src
        \\      - scripts
        \\    changed: []
    , try yaml.stringify(allocator, .{ .object = root }));
}

test "stringify renders empty collections on one line" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var root: value.Object = .empty;
    try root.put(allocator, "targets", .{ .array = value.newArray(allocator) });
    try root.put(allocator, "files", .{ .object = .empty });

    try testing.expectEqualStrings("targets: []\nfiles: {}", try yaml.stringify(allocator, .{ .object = root }));
}

test "stringify renders a scalar on its own" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    try testing.expectEqualStrings("alpha", try yaml.stringify(allocator, value.str("alpha")));
    try testing.expectEqualStrings("null", try yaml.stringify(allocator, .null));
    try testing.expectEqualStrings("7", try yaml.stringify(allocator, value.int(7)));
}

test "stringify then parse gives back the same document" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var target: value.Object = .empty;
    try target.put(allocator, "name", value.str("unit"));
    try target.put(allocator, "appliesHere", value.boolean(true));
    try target.put(allocator, "previousHash", value.str(""));

    var targets = value.newArray(allocator);
    try targets.append(.{ .object = target });

    var root: value.Object = .empty;
    try root.put(allocator, "fileCount", value.int(9));
    try root.put(allocator, "targets", .{ .array = targets });

    const round_tripped = try parseForTest(allocator, try yaml.stringify(allocator, .{ .object = root }));

    try testing.expectEqual(@as(i64, 9), value.get(round_tripped, "fileCount").?.integer);
    const first = value.get(round_tripped, "targets").?.array.items[0];
    try testing.expectEqualStrings("unit", value.get(first, "name").?.string);
    try testing.expectEqual(true, value.get(first, "appliesHere").?.bool);
    try testing.expectEqualStrings("", value.get(first, "previousHash").?.string);
}

//
// Parses text that must be refused, with `std.testing.allocator`, and checks the message says
// `expected` somewhere in it. Frees the message, so a leak anywhere in the failed parse fails the
// test.
//
pub fn expect_refused_without_leaks(text: []const u8, expected: []const u8) !void {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();

    try testing.expectError(
        error.Failed,
        yaml.parseOrFail(testing.allocator, text, "test YAML", &errors.writer),
    );
    if (std.mem.indexOf(u8, errors.written(), expected) == null) {
        std.debug.print("expected \"{s}\" in: {s}\n", .{ expected, errors.written() });
        return error.TestExpectedRefusal;
    }
}

test "parseOrFail refuses a key that appears twice" {
    try expect_refused_without_leaks(
        "name: a\npaths: [src]\nname: b\n",
        "the key \"name\" appears twice at line 3",
    );
}

test "parseOrFail refuses aliases, tags, block scalars and complex keys" {
    try expect_refused_without_leaks("base: [a]\nother: *base\n", "an alias");
    try expect_refused_without_leaks("base: &shared [a]\n", "an anchor or tag");
    try expect_refused_without_leaks("name: !custom alpha\n", "an anchor or tag");
    try expect_refused_without_leaks("text: |\n  line one\n", "a block scalar");
    try expect_refused_without_leaks("? [a, b]\n: c\n", "a key that is not a plain string");
}

test "parseOrFail reads a key with no value on the last line as null" {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();

    const parsed = try yaml.parseOrFail(testing.allocator, "word: alpha\nignore:\n", "test YAML", &errors.writer);
    defer yaml.__freeValue(testing.allocator, parsed);

    try testing.expectEqualStrings("alpha", value.get(parsed, "word").?.string);
    try testing.expect(value.get(parsed, "ignore").? == .null);
}

test "__plainScalar types the words and numbers YAML gives a meaning to" {
    try testing.expect(try yaml.__plainScalar(testing.allocator, "~") == .null);
    try testing.expectEqual(true, (try yaml.__plainScalar(testing.allocator, "True")).bool);
    try testing.expectEqual(false, (try yaml.__plainScalar(testing.allocator, "false")).bool);
    const whole = try yaml.__plainScalar(testing.allocator, "-3");
    try testing.expectEqual(@as(i64, -3), whole.integer);

    const fraction = try yaml.__plainScalar(testing.allocator, "2.5");
    try testing.expectEqual(@as(f64, 2.5), fraction.float);

    const word = try yaml.__plainScalar(testing.allocator, "inf");
    defer yaml.__freeValue(testing.allocator, word);

    try testing.expectEqualStrings("inf", word.string);
}

//
// Parses a document with every kind of value in it and frees the result, so every allocation the
// parse makes can be failed in turn.
//
pub fn parse_and_free(gpa: std.mem.Allocator) !void {
    var errors: std.Io.Writer.Allocating = .init(gpa);
    defer errors.deinit();

    const parsed = try yaml.parseOrFail(gpa,
        \\name: alpha
        \\count: 3
        \\ratio: 0.5
        \\on: true
        \\quoted: "text"
        \\nothing:
        \\paths: [src, docs]
        \\nested:
        \\  - key: value
        \\    more: [1, 2]
    , "test YAML", &errors.writer);
    yaml.__freeValue(gpa, parsed);
}

test "parseOrFail frees everything when an allocation fails" {
    try testing.checkAllAllocationFailures(testing.allocator, parse_and_free, .{});
}

//
// Parses a document that is refused part way through, after values have been built, so every
// allocation made before the refusal can be failed in turn.
//
pub fn parse_refused(gpa: std.mem.Allocator) !void {
    var errors: std.Io.Writer.Allocating = .init(gpa);
    defer errors.deinit();

    const text = "name: a\npaths: [src, docs]\nname: b\n";
    const parsed = yaml.parseOrFail(gpa, text, "test YAML", &errors.writer) catch |err| switch (err) {
        error.Failed => return,
        error.OutOfMemory => return error.OutOfMemory,

        //
        // The refusal message is written to an allocating writer, which fails this way only when
        // its allocation fails.
        //
        error.WriteFailed => return error.OutOfMemory,
    };
    yaml.__freeValue(gpa, parsed);
    return error.TestExpectedRefusal;
}

test "parseOrFail frees what it built when it refuses a document and an allocation fails" {
    try testing.checkAllAllocationFailures(testing.allocator, parse_refused, .{});
}

//
// Gives libyaml `text` and reads the first `count` events, so a test can call a function that
// expects those events to have been read already. The caller initialises and deletes the parser.
//
fn skipEvents(parser: *libyaml.yaml_parser_t, text: []const u8, count: usize, stderr: *std.Io.Writer) !void {
    libyaml.yaml_parser_set_input_string(parser, text.ptr, text.len);
    for (0..count) |_| {
        var event: libyaml.yaml_event_t = undefined;
        try yaml.__nextEvent(parser, &event, "test YAML", stderr);
        libyaml.yaml_event_delete(&event);
    }
}

test "__nextEvent reads the next event" {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();

    var parser: libyaml.yaml_parser_t = undefined;
    try testing.expect(libyaml.yaml_parser_initialize(&parser) != 0);
    defer libyaml.yaml_parser_delete(&parser);

    libyaml.yaml_parser_set_input_string(&parser, "a", 1);
    var event: libyaml.yaml_event_t = undefined;
    try yaml.__nextEvent(&parser, &event, "test YAML", &errors.writer);
    defer libyaml.yaml_event_delete(&event);

    try testing.expectEqual(@as(c_uint, libyaml.YAML_STREAM_START_EVENT), event.type);
    try testing.expectEqualStrings("", errors.written());
}

test "__nextEvent refuses broken YAML with libyaml's problem and where it is" {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();

    var parser: libyaml.yaml_parser_t = undefined;
    try testing.expect(libyaml.yaml_parser_initialize(&parser) != 0);
    defer libyaml.yaml_parser_delete(&parser);

    try testing.expectError(error.Failed, skipEvents(&parser, "a: [b\n", 10, &errors.writer));
    try testing.expect(std.mem.startsWith(u8, errors.written(), "test YAML is not valid YAML: "));
    try testing.expect(std.mem.indexOf(u8, errors.written(), " at line 2, column 1\n") != null);
}

test "__failAtMark counts the line and column from 1 and ends the message with a newline" {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();

    const mark: libyaml.yaml_mark_t = .{ .index = 0, .line = 2, .column = 4 };
    try testing.expectEqual(error.Failed, yaml.__failAtMark(mark, "test YAML", &errors.writer, "odd thing {d}", .{7}));
    try testing.expectEqualStrings("test YAML is not valid YAML: odd thing 7 at line 3, column 5\n", errors.written());
}

test "__valueFromEvent builds the sequence its start event begins" {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();

    var parser: libyaml.yaml_parser_t = undefined;
    try testing.expect(libyaml.yaml_parser_initialize(&parser) != 0);
    defer libyaml.yaml_parser_delete(&parser);

    try skipEvents(&parser, "[a, b]", 2, &errors.writer);
    var event: libyaml.yaml_event_t = undefined;
    try yaml.__nextEvent(&parser, &event, "test YAML", &errors.writer);
    defer libyaml.yaml_event_delete(&event);

    const built = try yaml.__valueFromEvent(testing.allocator, &parser, &event, "test YAML", &errors.writer);
    defer yaml.__freeValue(testing.allocator, built);

    try testing.expectEqual(@as(usize, 2), built.array.items.len);
    try testing.expectEqualStrings("b", built.array.items[1].string);
}

test "__valueFromEvent refuses a scalar with an anchor" {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();

    var parser: libyaml.yaml_parser_t = undefined;
    try testing.expect(libyaml.yaml_parser_initialize(&parser) != 0);
    defer libyaml.yaml_parser_delete(&parser);

    try skipEvents(&parser, "&x a", 2, &errors.writer);
    var event: libyaml.yaml_event_t = undefined;
    try yaml.__nextEvent(&parser, &event, "test YAML", &errors.writer);
    defer libyaml.yaml_event_delete(&event);

    try testing.expectError(error.Failed, yaml.__valueFromEvent(testing.allocator, &parser, &event, "test YAML", &errors.writer));
    try testing.expect(std.mem.indexOf(u8, errors.written(), "an anchor or tag") != null);
}

test "__sequenceValue reads the items up to the end of the sequence" {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();

    var parser: libyaml.yaml_parser_t = undefined;
    try testing.expect(libyaml.yaml_parser_initialize(&parser) != 0);
    defer libyaml.yaml_parser_delete(&parser);

    try skipEvents(&parser, "[a, [b, c]]", 3, &errors.writer);
    const built = try yaml.__sequenceValue(testing.allocator, &parser, "test YAML", &errors.writer);
    defer yaml.__freeValue(testing.allocator, built);

    try testing.expectEqual(@as(usize, 2), built.array.items.len);
    try testing.expectEqualStrings("c", built.array.items[1].array.items[1].string);
}

test "__sequenceValue refuses an item with a tag" {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();

    var parser: libyaml.yaml_parser_t = undefined;
    try testing.expect(libyaml.yaml_parser_initialize(&parser) != 0);
    defer libyaml.yaml_parser_delete(&parser);

    try skipEvents(&parser, "[a, !custom b]", 3, &errors.writer);
    try testing.expectError(error.Failed, yaml.__sequenceValue(testing.allocator, &parser, "test YAML", &errors.writer));
    try testing.expect(std.mem.indexOf(u8, errors.written(), "an anchor or tag") != null);
}

test "__mappingValue reads the entries up to the end of the mapping" {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();

    var parser: libyaml.yaml_parser_t = undefined;
    try testing.expect(libyaml.yaml_parser_initialize(&parser) != 0);
    defer libyaml.yaml_parser_delete(&parser);

    try skipEvents(&parser, "{a: x, b: [y]}", 3, &errors.writer);
    const built = try yaml.__mappingValue(testing.allocator, &parser, "test YAML", &errors.writer);
    defer yaml.__freeValue(testing.allocator, built);

    try testing.expectEqual(@as(usize, 2), built.object.count());
    try testing.expectEqualStrings("x", value.get(built, "a").?.string);
}

test "__mappingValue refuses a key that appears twice" {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();

    var parser: libyaml.yaml_parser_t = undefined;
    try testing.expect(libyaml.yaml_parser_initialize(&parser) != 0);
    defer libyaml.yaml_parser_delete(&parser);

    try skipEvents(&parser, "{a: x, a: y}", 3, &errors.writer);
    try testing.expectError(error.Failed, yaml.__mappingValue(testing.allocator, &parser, "test YAML", &errors.writer));
    try testing.expect(std.mem.indexOf(u8, errors.written(), "the key \"a\" appears twice") != null);
}

//
// Runs one of the writing functions into a fresh buffer and returns what it wrote, owned by
// `allocator`.
//
fn written(allocator: std.mem.Allocator, comptime write: anytype, args: anytype) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try @call(.auto, write, .{ &out, allocator } ++ args);
    return out.toOwnedSlice(allocator);
}

test "__writeString quotes only what would not read back as itself" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    try testing.expectEqualStrings("plain", try written(allocator, yaml.__writeString, .{"plain"}));
    try testing.expectEqualStrings("\"true\"", try written(allocator, yaml.__writeString, .{"true"}));
    try testing.expectEqualStrings("\"a: \\\"b\\\"\\\\\\n\\r\\t\"", try written(allocator, yaml.__writeString, .{"a: \"b\"\\\n\r\t"}));
}

test "__writeScalar writes each kind of scalar" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    try testing.expectEqualStrings("null", try written(allocator, yaml.__writeScalar, .{Value.null}));
    try testing.expectEqualStrings("true", try written(allocator, yaml.__writeScalar, .{Value{ .bool = true }}));
    try testing.expectEqualStrings("false", try written(allocator, yaml.__writeScalar, .{Value{ .bool = false }}));
    try testing.expectEqualStrings("42", try written(allocator, yaml.__writeScalar, .{Value{ .integer = 42 }}));
    try testing.expectEqualStrings("1.5", try written(allocator, yaml.__writeScalar, .{Value{ .float = 1.5 }}));
    try testing.expectEqualStrings("12345678901234567890", try written(allocator, yaml.__writeScalar, .{Value{ .number_string = "12345678901234567890" }}));
    try testing.expectEqualStrings("name", try written(allocator, yaml.__writeScalar, .{Value{ .string = "name" }}));
}

test "__isBlock is true only for a collection with something in it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    try testing.expect(yaml.__isBlock(try json.parse(allocator, "[1]")));
    try testing.expect(yaml.__isBlock(try json.parse(allocator, "{\"a\": 1}")));
    try testing.expect(!yaml.__isBlock(try json.parse(allocator, "[]")));
    try testing.expect(!yaml.__isBlock(try json.parse(allocator, "{}")));
    try testing.expect(!yaml.__isBlock(Value{ .string = "a" }));
}

test "__writeNode writes nested collections at their indentation" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const node = try json.parse(allocator, "{\"a\": [1, {\"b\": 2, \"c\": []}], \"d\": {}}");
    try testing.expectEqualStrings(
        \\  a:
        \\    - 1
        \\    - b: 2
        \\      c: []
        \\  d: {}
    , try written(allocator, yaml.__writeNode, .{ node, 2, false }));
    try testing.expectEqualStrings("[]", try written(allocator, yaml.__writeNode, .{ try json.parse(allocator, "[]"), 2, true }));
}

test "__writeIndent writes the number of spaces asked for" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    try testing.expectEqualStrings("   ", try written(allocator, yaml.__writeIndent, .{@as(usize, 3)}));
    try testing.expectEqualStrings("", try written(allocator, yaml.__writeIndent, .{@as(usize, 0)}));
}

test "needsQuoting quotes a line break or tab inside the text" {
    try testing.expect(yaml.needsQuoting("a\nb"));
    try testing.expect(yaml.needsQuoting("a\rb"));
    try testing.expect(yaml.needsQuoting("a\tb"));
}
