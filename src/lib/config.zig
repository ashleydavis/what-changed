const std = @import("std");
const value = @import("value.zig");
const json = @import("json.zig");
const yaml = @import("yaml.zig");
const files = @import("files.zig");

const Value = value.Value;

//
// The config file formats the tool understands, chosen by the file's extension.
//
pub const ConfigFormat = enum {
    yaml,
    json,

    //
    // What each format is called in an error message.
    //
    pub fn name(self: ConfigFormat) []const u8 {
        return switch (self) {
            .yaml => "YAML",
            .json => "JSON",
        };
    }
};

//
// The config file names looked for, in order, when none is named on the command line. YAML comes
// first because it is the format the examples lead with.
//
pub const DEFAULT_CONFIG_NAMES = [_][]const u8{
    "what-changed.yaml",
    "what-changed.yml",
    "what-changed.json",
};

//
// The cache directory used when the config does not name one, relative to the config file.
//
// Under .what-changed/ alongside the baseline so a project has one path to gitignore, but in its own
// subdirectory: the cache is disposable and the baseline is not, so "cache reset" must never be able
// to reach the baseline.
//
pub const DEFAULT_CACHE_DIR = ".what-changed/cache";

//
// The baseline file used when the config does not name one, relative to the config file.
//
pub const DEFAULT_BASELINE_PATH = ".what-changed/baseline.json";

//
// One script the tool can ask the runner for, and the paths that decide whether it needs to run.
//
pub const TargetConfig = struct {
    //
    // The script name handed to the runner.
    //
    name: []const u8,

    //
    // Repository-relative files or directories whose content decides whether this target runs.
    //
    paths: [][]const u8,

    //
    // The platform names this target can run on. Empty means every platform.
    //
    platforms: [][]const u8,
};

//
// The whole configuration. Everything project-specific lives here, so the package itself carries
// nothing about any particular project.
//
pub const Config = struct {
    //
    // Where the recorded hashes are kept, relative to the config file's directory.
    //
    cache_dir: []const u8,

    //
    // Where the baseline is recorded, relative to the config file's directory. Kept apart from the
    // cache directory because the cache is disposable and this is not.
    //
    baseline_path: []const u8,

    //
    // Paths watched by every target, for things that change how every suite runs.
    //
    always: [][]const u8,

    //
    // File extensions, each including its leading dot, that are left out of the file list entirely.
    // A file whose extension is listed can never make any target run.
    //
    ignore: [][]const u8,

    //
    // The targets the tool can run.
    //
    targets: []TargetConfig,
};

//
// Decides which format a config file is in from its extension. An unrecognised extension is an error
// rather than a guess: reading a YAML file as JSON would fail with a message about the wrong thing.
//
pub fn formatForPath(allocator: std.mem.Allocator, config_path: []const u8, stderr: *std.Io.Writer) !ConfigFormat {
    const extension = try std.ascii.allocLowerString(allocator, std.fs.path.extension(config_path));

    if (std.mem.eql(u8, extension, ".yaml") or std.mem.eql(u8, extension, ".yml")) {
        return .yaml;
    }
    if (std.mem.eql(u8, extension, ".json")) {
        return .json;
    }

    try stderr.print(
        "what-changed config \"{s}\" has an unrecognised extension \"{s}\". Use .yaml, .yml or .json.\n",
        .{ config_path, extension },
    );
    return error.Failed;
}

//
// Parses the raw text of a config in whichever format it is written in, and reports a syntax error
// naming that format.
//
pub fn parseConfigText(allocator: std.mem.Allocator, raw_text: []const u8, format: ConfigFormat, stderr: *std.Io.Writer) !Value {
    return switch (format) {
        .yaml => yaml.parseOrFail(allocator, raw_text, "what-changed config", stderr),
        .json => json.parseOrFail(allocator, raw_text, "what-changed config", stderr),
    };
}

//
// Parses and validates a configuration, failing with a message naming the offending field and value
// for anything malformed. A wrong config must fail loudly: silently falling back to a default would
// mean a suite quietly stops running.
//
pub fn parseConfig(allocator: std.mem.Allocator, raw_text: []const u8, format: ConfigFormat, stderr: *std.Io.Writer) !Config {
    const parsed = try parseConfigText(allocator, raw_text, format, stderr);

    if (!value.isPlainObject(parsed)) {
        try stderr.print("what-changed config must be a {s} object, got {s}\n", .{
            format.name(), try value.describe(allocator, parsed),
        });
        return error.Failed;
    }

    const cache_dir = try __readPathField(allocator, parsed, "cacheDir", DEFAULT_CACHE_DIR, stderr);
    const baseline_path = try __readPathField(allocator, parsed, "baselinePath", DEFAULT_BASELINE_PATH, stderr);

    const always = try __readStringArrayField(allocator, parsed, "always", stderr);
    for (always) |watched_path| {
        try validateWatchedPath(watched_path, "always", stderr);
    }

    const ignore = try __readStringArrayField(allocator, parsed, "ignore", stderr);
    for (ignore) |extension| {
        try validateIgnoreExtension(extension, stderr);
    }

    const raw_targets = value.get(parsed, "targets");
    const targets_array = switch (raw_targets orelse Value.null) {
        .array => |array| array,
        else => {
            try stderr.print("what-changed config field \"targets\" must be a non-empty array, got {s}\n", .{
                try value.describe(allocator, raw_targets),
            });
            return error.Failed;
        },
    };
    if (targets_array.items.len == 0) {
        try stderr.print("what-changed config field \"targets\" must be a non-empty array, got {s}\n", .{
            try value.describe(allocator, raw_targets),
        });
        return error.Failed;
    }

    //
    // Names are collected as the targets are parsed, so a duplicate is caught by the target that
    // repeats it rather than by a second pass that would have to say which of the two is at fault.
    //
    var seen_names: std.StringArrayHashMapUnmanaged(void) = .empty;
    var targets: std.ArrayList(TargetConfig) = .empty;
    for (targets_array.items) |raw_target| {
        try targets.append(allocator, try parseTarget(allocator, raw_target, &seen_names, stderr));
    }

    return .{
        .cache_dir = cache_dir,
        .baseline_path = baseline_path,
        .always = always,
        .ignore = ignore,
        .targets = try targets.toOwnedSlice(allocator),
    };
}

//
// Reads a field that must be a non-empty string, or is absent and takes a default.
//
pub fn __readPathField(allocator: std.mem.Allocator, parsed: Value, field: []const u8, default: []const u8, stderr: *std.Io.Writer) ![]const u8 {
    const raw = value.get(parsed, field) orelse return default;
    switch (raw) {
        .string => |text| if (text.len > 0) return text,
        else => {},
    }
    try stderr.print("what-changed config field \"{s}\" must be a non-empty string, got {s}\n", .{
        field, try value.describe(allocator, raw),
    });
    return error.Failed;
}

//
// Reads a field that must be an array, or is absent and defaults to an empty one.
//
// The entries are not checked here. What makes an entry valid differs between the fields, and each
// caller says so itself with a message naming that field.
//
pub fn __readStringArrayField(allocator: std.mem.Allocator, parsed: Value, field: []const u8, stderr: *std.Io.Writer) ![][]const u8 {
    const raw = value.get(parsed, field) orelse return &.{};

    const array = switch (raw) {
        .array => |array| array,
        else => {
            try stderr.print("what-changed config field \"{s}\" must be an array, got {s}\n", .{
                field, try value.describe(allocator, raw),
            });
            return error.Failed;
        },
    };

    //
    // Anything that is not a string is left as an empty entry, which every caller then rejects with
    // its own message. Checking here instead would mean one message for two different fields.
    //
    var entries: std.ArrayList([]const u8) = .empty;
    for (array.items) |item| {
        try entries.append(allocator, switch (item) {
            .string => |text| text,
            else => try __nonStringPlaceholder(allocator, item),
        });
    }
    return entries.toOwnedSlice(allocator);
}

//
// Renders a non-string array entry so the message about it can quote what was actually written.
//
// Prefixed with a NUL, which no real path or extension can hold, so the checks downstream can tell
// a placeholder from a genuine value and report the original rather than the rendering.
//
pub fn __nonStringPlaceholder(allocator: std.mem.Allocator, item: Value) std.mem.Allocator.Error![]const u8 {
    return std.mem.concat(allocator, u8, &.{ "\x00", try value.describe(allocator, item) });
}

//
// The rendering of a value that was not a string, or null when the entry really is a string.
//
pub fn __placeholderText(entry: []const u8) ?[]const u8 {
    if (entry.len > 0 and entry[0] == 0) return entry[1..];
    return null;
}

//
// Parses and validates one target, recording its name so a duplicate can be rejected.
//
pub fn parseTarget(allocator: std.mem.Allocator, raw_target: Value, seen_names: *std.StringArrayHashMapUnmanaged(void), stderr: *std.Io.Writer) !TargetConfig {
    if (!value.isPlainObject(raw_target)) {
        try stderr.print("what-changed config target must be an object, got {s}\n", .{
            try value.describe(allocator, raw_target),
        });
        return error.Failed;
    }

    const raw_name = value.get(raw_target, "name");
    const name = switch (raw_name orelse Value.null) {
        .string => |text| text,
        else => "",
    };
    if (name.len == 0) {
        try stderr.print("what-changed config target field \"name\" must be a non-empty string, got {s}\n", .{
            try value.describe(allocator, raw_name),
        });
        return error.Failed;
    }
    if (seen_names.contains(name)) {
        try stderr.print("what-changed config has a duplicate target name \"{s}\"\n", .{name});
        return error.Failed;
    }
    try seen_names.put(allocator, name, {});

    const raw_paths = value.get(raw_target, "paths");
    const is_array = switch (raw_paths orelse Value.null) {
        .array => |array| array.items.len > 0,
        else => false,
    };
    if (!is_array) {
        try stderr.print("what-changed config target \"{s}\" field \"paths\" must be a non-empty array, got {s}\n", .{
            name, try value.describe(allocator, raw_paths),
        });
        return error.Failed;
    }

    const paths = try __readStringArrayField(allocator, raw_target, "paths", stderr);
    const field_description = try std.fmt.allocPrint(allocator, "target \"{s}\" paths", .{name});
    for (paths) |watched_path| {
        try validateWatchedPath(watched_path, field_description, stderr);
    }

    //
    // A platform list is optional, and an absent one means every platform, which is what a config
    // that says nothing about platforms has always meant.
    //
    if (value.get(raw_target, "platforms")) |raw_platforms| {
        switch (raw_platforms) {
            .array => {},
            else => {
                try stderr.print("what-changed config target \"{s}\" field \"platforms\" must be an array, got {s}\n", .{
                    name, try value.describe(allocator, raw_platforms),
                });
                return error.Failed;
            },
        }
    }
    const platforms = try __readStringArrayField(allocator, raw_target, "platforms", stderr);
    for (platforms) |platform| {
        if (__placeholderText(platform)) |written| {
            try stderr.print("what-changed config target \"{s}\" field \"platforms\" must hold non-empty strings, got {s}\n", .{ name, written });
            return error.Failed;
        }
        if (platform.len == 0) {
            try stderr.print("what-changed config target \"{s}\" field \"platforms\" must hold non-empty strings, got \"\"\n", .{name});
            return error.Failed;
        }
    }

    return .{
        .name = name,
        .paths = paths,
        .platforms = platforms,
    };
}

//
// Rejects anything that is not a relative path inside the project. An absolute path or one that
// climbs out with ".." would let the tool watch, and later report on, files outside the repository.
//
pub fn validateWatchedPath(watched_path: []const u8, field_description: []const u8, stderr: *std.Io.Writer) !void {
    if (__placeholderText(watched_path)) |written| {
        try stderr.print("what-changed config field \"{s}\" must hold non-empty strings, got {s}\n", .{ field_description, written });
        return error.Failed;
    }
    if (watched_path.len == 0) {
        try stderr.print("what-changed config field \"{s}\" must hold non-empty strings, got \"\"\n", .{field_description});
        return error.Failed;
    }
    if (files.isAbsolutePath(watched_path)) {
        try stderr.print("what-changed config field \"{s}\" must hold relative paths, got \"{s}\"\n", .{ field_description, watched_path });
        return error.Failed;
    }

    var segments = std.mem.splitScalar(u8, watched_path, '/');
    while (segments.next()) |segment| {
        if (std.mem.eql(u8, segment, "..")) {
            try stderr.print("what-changed config field \"{s}\" must not contain a \"..\" segment, got \"{s}\"\n", .{ field_description, watched_path });
            return error.Failed;
        }
    }
}

//
// Rejects anything that is not a file extension with a leading dot. The dot is required rather than
// added silently, because "ts" could plausibly mean an extension or a directory and guessing wrong
// would quietly stop a suite from running.
//
pub fn validateIgnoreExtension(extension: []const u8, stderr: *std.Io.Writer) !void {
    if (__placeholderText(extension)) |written| {
        try stderr.print("what-changed config field \"ignore\" must hold non-empty strings, got {s}\n", .{written});
        return error.Failed;
    }
    if (extension.len == 0) {
        try stderr.print("what-changed config field \"ignore\" must hold non-empty strings, got \"\"\n", .{});
        return error.Failed;
    }
    if (extension[0] != '.') {
        try stderr.print("what-changed config field \"ignore\" entries must start with a dot, got \"{s}\"\n", .{extension});
        return error.Failed;
    }
    if (extension.len == 1) {
        try stderr.print("what-changed config field \"ignore\" entries must have something after the dot, got \"{s}\"\n", .{extension});
        return error.Failed;
    }
    if (std.mem.indexOfScalar(u8, extension, '/') != null) {
        try stderr.print("what-changed config field \"ignore\" holds extensions, not paths, got \"{s}\"\n", .{extension});
        return error.Failed;
    }
}

//
// Reads a configuration from disk and parses it, naming the path when the file cannot be read.
//
pub fn loadConfig(io: std.Io, allocator: std.mem.Allocator, config_path: []const u8, stderr: *std.Io.Writer) !Config {
    const format = try formatForPath(allocator, config_path, stderr);

    const raw_text = files.readFile(io, allocator, config_path) catch |err| {
        try stderr.print("Failed to read the what-changed config at \"{s}\": {s}\n", .{
            config_path, try files.describeOperation(allocator, err, "open", config_path),
        });
        return error.Failed;
    };

    return parseConfig(allocator, raw_text, format, stderr);
}

//
// Resolves the config file to read: the one named on the command line, or the first known name
// found in the working directory.
//
pub fn resolveConfigPath(io: std.Io, allocator: std.mem.Allocator, named_config: ?[]const u8, cwd: []const u8, stderr: *std.Io.Writer) ![]const u8 {
    if (named_config) |named| {
        return files.resolvePath(allocator, cwd, named);
    }
    return findConfig(io, allocator, cwd, stderr);
}

//
// Looks for a config under each of the known names in turn.
//
// Naming every name it looked for matters: "no config found" without the list leaves the user
// guessing which spellings and formats are allowed.
//
pub fn findConfig(io: std.Io, allocator: std.mem.Allocator, root_dir: []const u8, stderr: *std.Io.Writer) ![]const u8 {
    for (DEFAULT_CONFIG_NAMES) |name| {
        const candidate = try std.fs.path.join(allocator, &.{ root_dir, name });
        if (files.fileExists(io, candidate)) {
            return candidate;
        }
    }

    try stderr.print("No what-changed config found in \"{s}\". Looked for: {s}, {s}, {s}.\n", .{
        root_dir, DEFAULT_CONFIG_NAMES[0], DEFAULT_CONFIG_NAMES[1], DEFAULT_CONFIG_NAMES[2],
    });
    return error.Failed;
}

test {
    //
    // The tests live in their own file so a change to them is never mistaken for a change
    // to the code. Nothing else imports that file, so naming it here is what runs it.
    //
    _ = @import("config.test.zig");
}
