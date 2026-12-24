const std = @import("std");
const libyaml = @import("libyaml");
const value = @import("value.zig");

const Value = value.Value;

//
// Reading and writing YAML, for config files and `--output yaml`.
//
// Reading is done by libyaml, the YAML project's own C library. It reports the document as a
// stream of events, and this file builds a `Value` from them: an unquoted scalar is typed the way
// YAML's core schema types it (null, true, false, a whole number, a decimal) and a quoted scalar is
// always a string.
//
// Anchors, aliases, tags, block scalars and more than one document are refused rather than read.
// A config this tool misunderstands is a suite that quietly stops running, which is the one failure
// this project exists to prevent.
//
// Writing stays here, because the output is a plain block layout that needs none of libyaml's
// emitter.
//

//
// Parses YAML text into a value, failing with a message that names the format and points at the
// line and column. An empty document is null, which the config checks then complain about by name.
//
// The value is allocated with `allocator` and owned by the caller. Nothing is left allocated when
// this fails.
//
pub fn parseOrFail(allocator: std.mem.Allocator, text: []const u8, description: []const u8, stderr: *std.Io.Writer) !Value {
    var parser: libyaml.yaml_parser_t = undefined;
    if (libyaml.yaml_parser_initialize(&parser) == 0) {
        return error.OutOfMemory;
    }
    defer libyaml.yaml_parser_delete(&parser);

    libyaml.yaml_parser_set_input_string(&parser, text.ptr, text.len);

    var stream_start: libyaml.yaml_event_t = undefined;
    try __nextEvent(&parser, &stream_start, description, stderr);
    libyaml.yaml_event_delete(&stream_start);

    var document_start: libyaml.yaml_event_t = undefined;
    try __nextEvent(&parser, &document_start, description, stderr);
    defer libyaml.yaml_event_delete(&document_start);

    if (document_start.type == libyaml.YAML_STREAM_END_EVENT) {
        return .null;
    }

    var root_event: libyaml.yaml_event_t = undefined;
    try __nextEvent(&parser, &root_event, description, stderr);
    defer libyaml.yaml_event_delete(&root_event);

    const root = try __valueFromEvent(allocator, &parser, &root_event, description, stderr);
    errdefer __freeValue(allocator, root);

    var document_end: libyaml.yaml_event_t = undefined;
    try __nextEvent(&parser, &document_end, description, stderr);
    libyaml.yaml_event_delete(&document_end);

    var after: libyaml.yaml_event_t = undefined;
    try __nextEvent(&parser, &after, description, stderr);
    defer libyaml.yaml_event_delete(&after);

    if (after.type != libyaml.YAML_STREAM_END_EVENT) {
        return __failAtMark(
            after.start_mark,
            description,
            stderr,
            "more than one document in the file, which what-changed does not support",
            .{},
        );
    }
    return root;
}

//
// Reads the next event into `event`, which the caller frees with `yaml_event_delete`. Fails with
// libyaml's own description of a syntax error, and its line and column counted from 1.
//
pub fn __nextEvent(
    parser: *libyaml.yaml_parser_t,
    event: *libyaml.yaml_event_t,
    description: []const u8,
    stderr: *std.Io.Writer,
) !void {
    if (libyaml.yaml_parser_parse(parser, event) != 0) {
        return;
    }
    if (parser.@"error" == libyaml.YAML_MEMORY_ERROR) {
        return error.OutOfMemory;
    }

    var problem: []const u8 = "unreadable YAML";
    if (parser.problem != null) {
        problem = std.mem.span(parser.problem);
    }
    return __failAtMark(parser.problem_mark, description, stderr, "{s}", .{problem});
}

//
// Fails with a message pointing at the line and column of `mark`, counted from 1.
//
pub fn __failAtMark(
    mark: libyaml.yaml_mark_t,
    description: []const u8,
    stderr: *std.Io.Writer,
    comptime problem: []const u8,
    args: anytype,
) error{ Failed, WriteFailed } {
    const format = "{s} is not valid YAML: " ++ problem ++ " at line {d}, column {d}\n";
    stderr.print(format, .{description} ++ args ++ .{ mark.line + 1, mark.column + 1 }) catch return error.WriteFailed;
    return error.Failed;
}

//
// Builds the value an event starts, reading the rest of the events of a sequence or mapping. The
// value is owned by the caller.
//
pub fn __valueFromEvent(
    allocator: std.mem.Allocator,
    parser: *libyaml.yaml_parser_t,
    event: *const libyaml.yaml_event_t,
    description: []const u8,
    stderr: *std.Io.Writer,
) error{ Failed, OutOfMemory, WriteFailed }!Value {
    switch (event.type) {
        libyaml.YAML_SCALAR_EVENT => {
            const scalar = event.data.scalar;
            if (scalar.anchor != null or scalar.tag != null) {
                return __failAtMark(
                    event.start_mark,
                    description,
                    stderr,
                    "an anchor or tag, which what-changed does not support",
                    .{},
                );
            }

            const text = scalar.value[0..scalar.length];
            switch (scalar.style) {
                libyaml.YAML_PLAIN_SCALAR_STYLE => {
                    return __plainScalar(allocator, text);
                },
                libyaml.YAML_SINGLE_QUOTED_SCALAR_STYLE,
                libyaml.YAML_DOUBLE_QUOTED_SCALAR_STYLE,
                => {
                    return value.str(try allocator.dupe(u8, text));
                },
                else => {
                    return __failAtMark(
                        event.start_mark,
                        description,
                        stderr,
                        "a block scalar, which what-changed does not support",
                        .{},
                    );
                },
            }
        },
        libyaml.YAML_SEQUENCE_START_EVENT => {
            const start = event.data.sequence_start;
            if (start.anchor != null or start.tag != null) {
                return __failAtMark(
                    event.start_mark,
                    description,
                    stderr,
                    "an anchor or tag, which what-changed does not support",
                    .{},
                );
            }
            return __sequenceValue(allocator, parser, description, stderr);
        },
        libyaml.YAML_MAPPING_START_EVENT => {
            const start = event.data.mapping_start;
            if (start.anchor != null or start.tag != null) {
                return __failAtMark(
                    event.start_mark,
                    description,
                    stderr,
                    "an anchor or tag, which what-changed does not support",
                    .{},
                );
            }
            return __mappingValue(allocator, parser, description, stderr);
        },
        libyaml.YAML_ALIAS_EVENT => {
            return __failAtMark(
                event.start_mark,
                description,
                stderr,
                "an alias, which what-changed does not support",
                .{},
            );
        },
        else => {
            return __failAtMark(
                event.start_mark,
                description,
                stderr,
                "an unexpected part of the document",
                .{},
            );
        },
    }
}

//
// Reads the items of a sequence whose start event has been read, up to and including its end.
//
pub fn __sequenceValue(
    allocator: std.mem.Allocator,
    parser: *libyaml.yaml_parser_t,
    description: []const u8,
    stderr: *std.Io.Writer,
) !Value {
    var array = value.newArray(allocator);
    errdefer __freeValue(allocator, .{ .array = array });

    while (true) {
        var event: libyaml.yaml_event_t = undefined;
        try __nextEvent(parser, &event, description, stderr);
        defer libyaml.yaml_event_delete(&event);

        if (event.type == libyaml.YAML_SEQUENCE_END_EVENT) {
            return .{ .array = array };
        }

        const item = try __valueFromEvent(allocator, parser, &event, description, stderr);
        errdefer __freeValue(allocator, item);

        try array.append(item);
    }
}

//
// Reads the entries of a mapping whose start event has been read, up to and including its end.
//
// A key has to be a scalar. A repeated key is refused rather than letting the later one win,
// because a config with two `targets:` keys means something different from what either says.
//
pub fn __mappingValue(
    allocator: std.mem.Allocator,
    parser: *libyaml.yaml_parser_t,
    description: []const u8,
    stderr: *std.Io.Writer,
) !Value {
    var object: std.json.ObjectMap = .empty;
    errdefer __freeValue(allocator, .{ .object = object });

    while (true) {
        var key_event: libyaml.yaml_event_t = undefined;
        try __nextEvent(parser, &key_event, description, stderr);
        defer libyaml.yaml_event_delete(&key_event);

        if (key_event.type == libyaml.YAML_MAPPING_END_EVENT) {
            return .{ .object = object };
        }
        if (key_event.type != libyaml.YAML_SCALAR_EVENT) {
            return __failAtMark(
                key_event.start_mark,
                description,
                stderr,
                "a key that is not a plain string, which what-changed does not support",
                .{},
            );
        }

        const scalar = key_event.data.scalar;
        const key_text = scalar.value[0..scalar.length];
        if (object.contains(key_text)) {
            return __failAtMark(
                key_event.start_mark,
                description,
                stderr,
                "the key \"{s}\" appears twice",
                .{key_text},
            );
        }

        const key = try allocator.dupe(u8, key_text);
        errdefer allocator.free(key);

        var value_event: libyaml.yaml_event_t = undefined;
        try __nextEvent(parser, &value_event, description, stderr);
        defer libyaml.yaml_event_delete(&value_event);

        const entry_value = try __valueFromEvent(
            allocator,
            parser,
            &value_event,
            description,
            stderr,
        );
        errdefer __freeValue(allocator, entry_value);

        try object.put(allocator, key, entry_value);
    }
}

//
// Turns an unquoted scalar into a value, recognising the handful of words and number formats YAML
// gives a meaning to and treating everything else as a string. The value is owned by the caller.
//
pub fn __plainScalar(allocator: std.mem.Allocator, text: []const u8) !Value {
    if (isNull(text)) {
        return .null;
    }
    if (isTrue(text)) {
        return value.boolean(true);
    }
    if (isFalse(text)) {
        return value.boolean(false);
    }
    if (std.fmt.parseInt(i64, text, 10)) |whole| {
        return value.int(whole);
    } else |_| {}
    if (looksLikeFloat(text)) {
        if (std.fmt.parseFloat(f64, text)) |number| {
            return .{ .float = number };
        } else |_| {}
    }
    return value.str(try allocator.dupe(u8, text));
}

//
// Frees a value made by `parseOrFail`, and everything in it.
//
// Used when a parse fails part way, so nothing built before the failure is left allocated.
//
pub fn __freeValue(allocator: std.mem.Allocator, freed: Value) void {
    switch (freed) {
        .string, .number_string => |text| allocator.free(text),
        .array => |array| {
            for (array.items) |item| {
                __freeValue(allocator, item);
            }
            var owned = array;
            owned.deinit();
        },
        .object => |object| {
            var owned = object;
            var entries = owned.iterator();
            while (entries.next()) |entry| {
                allocator.free(entry.key_ptr.*);
                __freeValue(allocator, entry.value_ptr.*);
            }
            owned.deinit(allocator);
        },
        .null, .bool, .integer, .float => {},
    }
}

//
// True for the words YAML reads as null.
//
pub fn isNull(text: []const u8) bool {
    return text.len == 0 or
        std.mem.eql(u8, text, "~") or
        std.ascii.eqlIgnoreCase(text, "null");
}

//
// True for the words YAML reads as true.
//
pub fn isTrue(text: []const u8) bool {
    return std.ascii.eqlIgnoreCase(text, "true");
}

//
// True for the words YAML reads as false.
//
pub fn isFalse(text: []const u8) bool {
    return std.ascii.eqlIgnoreCase(text, "false");
}

//
// True when a scalar is written like a decimal number, so it is worth trying to read as one.
//
// Checked before parsing rather than relying on the parse failing, because Zig's float parser
// accepts words this tool must keep as strings, "inf" and "nan" among them.
//
pub fn looksLikeFloat(text: []const u8) bool {
    var at: usize = 0;
    if (at < text.len and (text[at] == '+' or text[at] == '-')) at += 1;

    var digits: usize = 0;
    var dots: usize = 0;
    while (at < text.len) : (at += 1) {
        switch (text[at]) {
            '0'...'9' => digits += 1,
            '.' => dots += 1,
            'e', 'E' => {
                //
                // An exponent has to come after some digits and be a whole number itself.
                //
                if (digits == 0 or at + 1 >= text.len) return false;
                var exponent = at + 1;
                if (text[exponent] == '+' or text[exponent] == '-') exponent += 1;
                if (exponent >= text.len) return false;
                while (exponent < text.len) : (exponent += 1) {
                    if (!std.ascii.isDigit(text[exponent])) return false;
                }
                return dots <= 1;
            },
            else => return false,
        }
    }

    return digits > 0 and dots <= 1;
}

//
// True when a string has to be quoted to survive a round trip through YAML.
//
// Erring towards quoting is safe: a quoted string always reads back as itself. Erring the other way
// is not, because a plain `true`, `1.5` or empty string reads back as something else entirely.
//
pub fn needsQuoting(text: []const u8) bool {
    if (text.len == 0) return true;
    if (isNull(text) or isTrue(text) or isFalse(text)) return true;
    if (std.fmt.parseInt(i64, text, 10)) |_| return true else |_| {}
    if (looksLikeFloat(text)) return true;

    //
    // Leading or trailing whitespace does not survive plain style, since the reader trims it.
    //
    if (text[0] == ' ' or text[text.len - 1] == ' ') return true;

    //
    // An indicator at the start of a scalar means something to YAML.
    //
    switch (text[0]) {
        '-', '?', ':', ',', '[', ']', '{', '}', '#', '&', '*', '!', '|', '>', '\'', '"', '%', '@', '`' => return true,
        else => {},
    }

    //
    // Inside the text, only the sequences that would end the scalar or start a comment matter.
    //
    for (text, 0..) |character, at| {
        switch (character) {
            '\n', '\r', '\t' => return true,
            ':' => if (at + 1 == text.len or text[at + 1] == ' ') return true,
            '#' => if (at > 0 and text[at - 1] == ' ') return true,
            else => {},
        }
    }

    return false;
}

//
// Writes a string as YAML, quoting it only when it would not read back as itself.
//
pub fn __writeString(out: *std.ArrayList(u8), allocator: std.mem.Allocator, text: []const u8) std.mem.Allocator.Error!void {
    if (!needsQuoting(text)) {
        return out.appendSlice(allocator, text);
    }

    try out.append(allocator, '"');
    for (text) |character| {
        switch (character) {
            '"' => try out.appendSlice(allocator, "\\\""),
            '\\' => try out.appendSlice(allocator, "\\\\"),
            '\n' => try out.appendSlice(allocator, "\\n"),
            '\r' => try out.appendSlice(allocator, "\\r"),
            '\t' => try out.appendSlice(allocator, "\\t"),
            else => try out.append(allocator, character),
        }
    }
    try out.append(allocator, '"');
}

//
// Writes a scalar: anything that is not an array or an object.
//
pub fn __writeScalar(out: *std.ArrayList(u8), allocator: std.mem.Allocator, node: Value) std.mem.Allocator.Error!void {
    switch (node) {
        .null => try out.appendSlice(allocator, "null"),
        .bool => |flag| try out.appendSlice(allocator, if (flag) "true" else "false"),
        .integer => |whole| try out.print(allocator, "{d}", .{whole}),
        .float => |number| try out.print(allocator, "{d}", .{number}),
        .number_string => |text| try out.appendSlice(allocator, text),
        .string => |text| try __writeString(out, allocator, text),
        .array, .object => unreachable, // Handled by __writeNode.
    }
}

//
// True for a value that is written on the line after its key rather than on the key's own line.
//
pub fn __isBlock(node: Value) bool {
    return switch (node) {
        .array => |array| array.items.len > 0,
        .object => |object| object.count() > 0,
        else => false,
    };
}

//
// Writes any value at the given indentation.
//
// `first_line_written` says the opening of the line is already on the page, which is what a
// sequence item needs: `- ` is printed, and then the item's first key has to land right after it
// rather than on a line of its own.
//
pub fn __writeNode(out: *std.ArrayList(u8), allocator: std.mem.Allocator, node: Value, indent: usize, first_line_written: bool) std.mem.Allocator.Error!void {
    switch (node) {
        .array => |array| {
            if (array.items.len == 0) {
                if (!first_line_written) try __writeIndent(out, allocator, indent);
                try out.appendSlice(allocator, "[]");
                return;
            }
            for (array.items, 0..) |item, at| {
                if (at > 0 or !first_line_written) {
                    if (at > 0) try out.append(allocator, '\n');
                    try __writeIndent(out, allocator, indent);
                }
                try out.appendSlice(allocator, "- ");
                try __writeNode(out, allocator, item, indent + 2, true);
            }
        },
        .object => |object| {
            if (object.count() == 0) {
                if (!first_line_written) try __writeIndent(out, allocator, indent);
                try out.appendSlice(allocator, "{}");
                return;
            }
            var at: usize = 0;
            var walker = object.iterator();
            while (walker.next()) |entry| : (at += 1) {
                if (at > 0 or !first_line_written) {
                    if (at > 0) try out.append(allocator, '\n');
                    try __writeIndent(out, allocator, indent);
                }
                try __writeString(out, allocator, entry.key_ptr.*);
                try out.append(allocator, ':');

                if (__isBlock(entry.value_ptr.*)) {
                    try out.append(allocator, '\n');
                    try __writeNode(out, allocator, entry.value_ptr.*, indent + 2, false);
                } else {
                    try out.append(allocator, ' ');
                    try __writeNode(out, allocator, entry.value_ptr.*, indent, true);
                }
            }
        },
        else => try __writeScalar(out, allocator, node),
    }
}

//
// Writes the given number of spaces.
//
pub fn __writeIndent(out: *std.ArrayList(u8), allocator: std.mem.Allocator, indent: usize) std.mem.Allocator.Error!void {
    try out.appendNTimes(allocator, ' ', indent);
}

//
// Renders a value as YAML.
//
// No trailing newline, because the caller prints the result as one line of output and adds its own.
//
pub fn stringify(allocator: std.mem.Allocator, root: Value) std.mem.Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    try __writeNode(&out, allocator, root, 0, false);
    return out.toOwnedSlice(allocator);
}

test {
    //
    // The tests live in their own file so a change to them is never mistaken for a change
    // to the code. Nothing else imports that file, so naming it here is what runs it.
    //
    _ = @import("yaml.test.zig");
}
