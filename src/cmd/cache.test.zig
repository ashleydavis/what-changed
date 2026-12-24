const std = @import("std");
const wc = @import("what-changed");
const cache = @import("cache.zig");
const testing = std.testing;
const harness = @import("test/harness.zig");

const ONE_TARGET_CONFIG = "targets:\n  - name: unit\n    paths:\n      - src\n";

test "resolveCacheDir resolves the config's path against the config's directory" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.write(testing.io, "what-changed.yaml", "cacheDir: tmp/hashes\ntargets:\n  - name: unit\n    paths:\n      - src\n");

    const directory = try cache.resolveCacheDir(allocator, testing.io, scenario.temporary.path, &scenario.errors.writer, .{});
    try testing.expect(std.mem.endsWith(u8, directory, "/tmp/hashes"));
    try testing.expect(std.mem.startsWith(u8, directory, scenario.temporary.path));
}

test "resolveCacheDir falls back to the default location" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.write(testing.io, "what-changed.yaml", ONE_TARGET_CONFIG);

    try testing.expect(std.mem.endsWith(u8, try cache.resolveCacheDir(allocator, testing.io, scenario.temporary.path, &scenario.errors.writer, .{}), "/.what-changed/cache"));
}

test "cacheShowCommand says where the cache is and how much is in it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, ONE_TARGET_CONFIG, &.{ .{ "src/a.ts", "one" }, .{ "src/b.ts", "two" } });

    try cache.cacheCaptureCommand(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, &scenario.captured.writer, &scenario.errors.writer, .{});
    scenario.clear();

    try cache.cacheShowCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "Cache directory: ") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "2 file hash(es) cached.") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "This is a file hash cache only.") != null);
}

test "cacheShowCommand reports an empty cache rather than failing" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.write(testing.io, "what-changed.yaml", ONE_TARGET_CONFIG);

    try cache.cacheShowCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "0 file hash(es) cached.") != null);
}

test "cacheShowCommand renders json when asked" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, ONE_TARGET_CONFIG, &.{.{ "src/a.ts", "one" }});

    try cache.cacheCaptureCommand(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, &scenario.captured.writer, &scenario.errors.writer, .{});
    scenario.clear();

    try cache.cacheShowCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{ .output = "json" });
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "\"cacheDir\"") != null);
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "\"entryCount\": 1") != null);
}

test "cacheCaptureCommand stores the hashes and says how many" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, ONE_TARGET_CONFIG, &.{ .{ "src/a.ts", "one" }, .{ "src/b.ts", "two" } });

    try cache.cacheCaptureCommand(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expectEqualStrings("Cache captured. 2 file hash(es) stored. The baseline is untouched.\n", scenario.printed());
}

test "cacheResetCommand empties the cache and leaves the baseline alone" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, ONE_TARGET_CONFIG, &.{.{ "src/a.ts", "one" }});

    try wc.run.runBaseline(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, &scenario.captured.writer, &scenario.errors.writer, .{}, &.{});
    try cache.cacheCaptureCommand(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, &scenario.captured.writer, &scenario.errors.writer, .{});
    scenario.clear();

    try cache.cacheResetCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expectEqualStrings("Cache reset. The next report will rehash every file. The baseline is untouched.\n", scenario.printed());

    scenario.clear();
    try cache.cacheShowCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{});
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "0 file hash(es) cached.") != null);

    //
    // The baseline is what says whether anything changed. Resetting the cache must not move it, or
    // "cache reset" would quietly become "run everything again".
    //
    scenario.clear();
    try wc.run.compareFileTree(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, "linux", &scenario.captured.writer, &scenario.errors.writer, .{ .options = .{}, .mode = .summary });
    try testing.expect(std.mem.indexOf(u8, scenario.printed(), "No files have changed since the baseline") != null);
}

test "cacheReset cannot reach the baseline, because they are different directories" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    try scenario.project(testing.io, ONE_TARGET_CONFIG, &.{.{ "src/a.ts", "one" }});

    try wc.run.runBaseline(allocator, testing.io, null, scenario.temporary.path, &scenario.file_lister, &scenario.captured.writer, &scenario.errors.writer, .{}, &.{});
    try cache.cacheResetCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{});

    //
    // The cache is under its own subdirectory precisely so this can never go wrong.
    //
    try testing.expect(try scenario.temporary.has(testing.io, testing.allocator, ".what-changed/baseline.json"));
    try testing.expect(try scenario.temporary.has(testing.io, testing.allocator, ".what-changed/cache/file-hashes.json"));
}

test "buildCacheCommand declares capture, reset and show, with capture's alias" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = try cache.buildCacheCommand(allocator);
    defer command.destroy(allocator);

    try testing.expectEqualStrings("cache", command.get_name());
    try testing.expect(command.find_command("capture") != null);
    try testing.expect(command.find_command("update") != null);
    try testing.expect(command.find_command("reset") != null);
    try testing.expect(command.find_command("show") != null);
    try testing.expect(command.find_command("show").?.find_option("--output") != null);
}

test "cache capture takes --config through the parser" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const command = try cache.buildCacheCommand(allocator);
    defer command.destroy(allocator);

    //
    // The real action reads the process's working directory, so parsing through to it would report
    // on whatever directory the tests run in. A parse that runs nothing still fills in what the
    // action would have read.
    //
    const capture = command.find_command("capture").?;
    _ = capture.action(harness.doNothing);

    try harness.parseArguments(allocator, scenario, testing.io, command, &.{ "capture", "--config", "other.yaml" });

    try testing.expectEqualStrings("other.yaml", capture.get_option_value("config").?.string);
}

test "cacheResetCommand says so when the cache cannot be written" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    //
    // A file where the cache directory should be.
    //
    try scenario.project(testing.io, "cacheDir: blocker\ntargets:\n  - name: unit\n    paths:\n      - src\n", &.{.{ "blocker", "not a directory" }});

    try testing.expectError(error.Failed, cache.cacheResetCommand(allocator, testing.io, scenario.temporary.path, &scenario.captured.writer, &scenario.errors.writer, .{}));
    try testing.expect(std.mem.startsWith(u8, scenario.errors.written(), "Failed to reset the cache in \""));
}
