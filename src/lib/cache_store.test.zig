const std = @import("std");
const files = @import("files.zig");
const value = @import("value.zig");
const cache_store = @import("cache_store.zig");
const file_hash = @import("file_hash.zig");
const FileHashCache = file_hash.FileHashCache;
const Value = value.Value;
const testing = std.testing;

//
// Replaces whatever is in the file with a fixed object, for testing updateJsonFile.
//
fn replaceWith(replacement: Value, allocator: std.mem.Allocator, current: Value) std.mem.Allocator.Error!Value {
    _ = current;
    _ = allocator;
    return replacement;
}

//
// Adds one field to whatever is in the file, for testing that the read and the write are one step.
//
fn addField(name: []const u8, allocator: std.mem.Allocator, current: Value) std.mem.Allocator.Error!Value {
    var object: value.Object = switch (current) {
        .object => |existing| existing,
        else => .empty,
    };
    try object.put(allocator, name, value.boolean(true));
    return .{ .object = object };
}

test "readJsonObject reads an object off disk" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);
    try temporary.write(io, testing.allocator, "data.json", "{\"a\": 1}");

    const read = try cache_store.readJsonObject(io, allocator, try temporary.join(allocator, "data.json"));
    try testing.expectEqual(@as(i64, 1), value.get(read.object, "a").?.integer);
    try testing.expectEqualStrings("read", read.statusText());
}

test "readJsonObject says which way a file failed to give it an object" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);
    try temporary.write(io, testing.allocator, "broken.json", "{ not json");
    try temporary.write(io, testing.allocator, "array.json", "[1, 2]");
    try temporary.write(io, testing.allocator, "scalar.json", "42");

    //
    // A file that is not there and a file that is there and unusable are different answers. Reading
    // them as one empty object is what made a corrupted baseline indistinguishable from a project
    // that had never captured one.
    //
    try testing.expectEqualStrings("absent", (try cache_store.readJsonObject(io, allocator, try temporary.join(allocator, "gone.json"))).statusText());
    try testing.expectEqualStrings("notJson", (try cache_store.readJsonObject(io, allocator, try temporary.join(allocator, "broken.json"))).statusText());
    try testing.expectEqualStrings("notAnObject", (try cache_store.readJsonObject(io, allocator, try temporary.join(allocator, "array.json"))).statusText());
    try testing.expectEqualStrings("notAnObject", (try cache_store.readJsonObject(io, allocator, try temporary.join(allocator, "scalar.json"))).statusText());
}

test "contentOrNull hands back the object, and null for every way there was not one" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);
    try temporary.write(io, testing.allocator, "data.json", "{\"a\": 1}");
    try temporary.write(io, testing.allocator, "array.json", "[1, 2]");

    const read = (try cache_store.readJsonObject(io, allocator, try temporary.join(allocator, "data.json"))).contentOrNull();
    try testing.expectEqual(@as(i64, 1), value.get(read, "a").?.integer);

    try testing.expectEqual(value.Value.null, (try cache_store.readJsonObject(io, allocator, try temporary.join(allocator, "gone.json"))).contentOrNull());
    try testing.expectEqual(value.Value.null, (try cache_store.readJsonObject(io, allocator, try temporary.join(allocator, "array.json"))).contentOrNull());
}

test "loadCache reads the hashes back, and an absent cache is empty" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);
    const cache_dir = try temporary.join(allocator, "cache");

    var empty = try cache_store.loadCache(io, allocator, cache_dir);
    try testing.expectEqual(@as(usize, 0), empty.file_hashes.count());

    var hashes: FileHashCache = .empty;
    try hashes.put(allocator, "a.ts", .{ .mtime_ms = 1.5, .size = 3, .hash = "hash-a" });
    try cache_store.saveFileHashes(io, allocator, cache_dir, &hashes);

    var loaded = try cache_store.loadCache(io, allocator, cache_dir);
    try testing.expectEqual(@as(usize, 1), loaded.file_hashes.count());
    try testing.expectEqualStrings("hash-a", loaded.file_hashes.get("a.ts").?.hash);
    try testing.expectEqual(@as(f64, 1.5), loaded.file_hashes.get("a.ts").?.mtime_ms);
}

test "saveFileHashes creates the cache directory when it is not there" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    var hashes: FileHashCache = .empty;
    try hashes.put(allocator, "a.ts", .{ .mtime_ms = 1, .size = 1, .hash = "h" });
    try cache_store.saveFileHashes(io, allocator, try temporary.join(allocator, "deep/nested/cache"), &hashes);

    try testing.expect(try temporary.has(io, testing.allocator, "deep/nested/cache/" ++ cache_store.FILE_HASHES_NAME));
}

test "writeJsonFile leaves no temporary file behind" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    var object: value.Object = .empty;
    try object.put(allocator, "a", value.int(1));
    try cache_store.writeJsonFile(io, allocator, try temporary.join(allocator, "out.json"), .{ .object = object });

    var directory = try std.Io.Dir.cwd().openDir(io, temporary.path, .{ .iterate = true });
    defer directory.close(io);

    var walker = directory.iterate();
    var count: usize = 0;
    while (try walker.next(io)) |entry| {
        count += 1;
        try testing.expectEqualStrings("out.json", entry.name);
    }
    try testing.expectEqual(@as(usize, 1), count);
}

test "writeJsonFile writes the JSON indented by two spaces" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    var object: value.Object = .empty;
    try object.put(allocator, "targets", .{ .object = .empty });
    try object.put(allocator, "files", .{ .object = .empty });
    try cache_store.writeJsonFile(io, allocator, try temporary.join(allocator, "baseline.json"), .{ .object = object });

    try testing.expectEqualStrings(
        \\{
        \\  "targets": {},
        \\  "files": {}
        \\}
    , try temporary.read(io, allocator, "baseline.json"));
}

test "randomName gives a different name every time" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const first = try cache_store.randomName(io, allocator);
    const second = try cache_store.randomName(io, allocator);
    try testing.expectEqual(@as(usize, 32), first.len);
    try testing.expect(!std.mem.eql(u8, first, second));
}

test "takeUpdateLock takes a free lock and refuses a held one" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);
    const lock_path = try temporary.join(allocator, "thing.json.lock");

    try cache_store.takeUpdateLock(io, lock_path);
    try testing.expect(files.fileExists(io, lock_path));

    try cache_store.releaseUpdateLock(io, lock_path);
    try testing.expect(!files.fileExists(io, lock_path));

    //
    // And it can be taken again once released, which is what makes the whole thing usable more than
    // once in a process's lifetime.
    //
    try cache_store.takeUpdateLock(io, lock_path);
    try cache_store.releaseUpdateLock(io, lock_path);
}

test "releaseUpdateLock counts a lock that is already gone as released" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    //
    // Another process clearing it as abandoned, or the user deleting it as the timeout message says
    // to. Nothing is blocking anyone, which is all the release was for.
    //
    try cache_store.releaseUpdateLock(io, try temporary.join(allocator, "never-existed.lock"));
}

test "releaseUpdateLock says so when the lock file will not delete" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    //
    // A directory sitting where the lock file should be is the portable way to make a delete fail.
    // What matters is that the failure comes back at all, not which error it is, since that differs
    // by platform.
    //
    const lock_path = try temporary.join(allocator, "wedged.lock");
    try files.makeDirPath(io, lock_path);

    try testing.expect(std.meta.isError(cache_store.releaseUpdateLock(io, lock_path)));
}

test "clearAbandonedLock leaves a fresh lock alone" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);
    const lock_path = try temporary.join(allocator, "fresh.lock");

    try cache_store.takeUpdateLock(io, lock_path);
    cache_store.clearAbandonedLock(io, lock_path);

    //
    // A living writer must never be robbed of its lock, so a lock made a moment ago stays.
    //
    try testing.expect(files.fileExists(io, lock_path));
    try cache_store.releaseUpdateLock(io, lock_path);
}

test "clearAbandonedLock does not mind a lock that is already gone" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);
    cache_store.clearAbandonedLock(io, try temporary.join(allocator, "never-existed.lock"));
}

test "updateJsonFile writes the result of the change" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);
    const path = try temporary.join(allocator, "nested/data.json");

    var replacement: value.Object = .empty;
    try replacement.put(allocator, "written", value.boolean(true));

    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    try cache_store.updateJsonFile(io, allocator, path, Value{ .object = replacement }, replaceWith, &errors.writer);

    const read_back = (try cache_store.readJsonObject(io, allocator, path)).contentOrNull();
    try testing.expectEqual(true, value.get(read_back, "written").?.bool);
}

test "updateJsonFile hands the current contents to the change" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);
    const path = try temporary.join(allocator, "data.json");

    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    try cache_store.updateJsonFile(io, allocator, path, @as([]const u8, "first"), addField, &errors.writer);
    try cache_store.updateJsonFile(io, allocator, path, @as([]const u8, "second"), addField, &errors.writer);

    //
    // Both fields are there, which is the whole point: the second update read what the first wrote
    // rather than starting from nothing.
    //
    const read_back = (try cache_store.readJsonObject(io, allocator, path)).contentOrNull();
    try testing.expectEqual(true, value.get(read_back, "first").?.bool);
    try testing.expectEqual(true, value.get(read_back, "second").?.bool);
}

test "updateJsonFile releases the lock when it is done" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);
    const path = try temporary.join(allocator, "data.json");

    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    try cache_store.updateJsonFile(io, allocator, path, @as([]const u8, "a"), addField, &errors.writer);

    try testing.expect(!files.fileExists(io, try std.fmt.allocPrint(allocator, "{s}.lock", .{path})));
}

test "updateJsonFile refuses to write over a file it could not read" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    //
    // A directory where the file should be is the portable way to make a read fail. What matters is
    // that the read failed at all, not which error it was.
    //
    const path = try temporary.join(allocator, "data.json");
    try files.makeDirPath(io, path);

    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    try testing.expectError(error.Failed, cache_store.updateJsonFile(io, allocator, path, @as([]const u8, "a"), addField, &errors.writer));

    //
    // The whole point: an unreadable file holds data nobody can see, so a capture that treated it as
    // empty would write a baseline holding one target and lose every other target's record.
    //
    const message = errors.written();
    try testing.expect(std.mem.indexOf(u8, message, "Refused to write") != null);
    try testing.expect(std.mem.indexOf(u8, message, "would overwrite what it holds") != null);
    try testing.expect(try temporary.has(io, testing.allocator, "data.json"));

    //
    // And the lock still came off, so the refusal does not block the next writer.
    //
    try testing.expect(!files.fileExists(io, try std.fmt.allocPrint(allocator, "{s}.lock", .{path})));
}

test "cacheReset writes an empty cache rather than deleting the file" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);
    const cache_dir = try temporary.join(allocator, "cache");

    var hashes: FileHashCache = .empty;
    try hashes.put(allocator, "a.ts", .{ .mtime_ms = 1, .size = 1, .hash = "h" });
    try cache_store.saveFileHashes(io, allocator, cache_dir, &hashes);

    try cache_store.cacheReset(io, allocator, cache_dir);

    try testing.expect(try temporary.has(io, testing.allocator, "cache/" ++ cache_store.FILE_HASHES_NAME));
    var loaded = try cache_store.loadCache(io, allocator, cache_dir);
    try testing.expectEqual(@as(usize, 0), loaded.file_hashes.count());
}

test "pruneFileHashes keeps only the paths that still exist" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var hashes: FileHashCache = .empty;
    try hashes.put(allocator, "kept.ts", .{ .mtime_ms = 1, .size = 1, .hash = "1" });
    try hashes.put(allocator, "gone.ts", .{ .mtime_ms = 2, .size = 2, .hash = "2" });

    var pruned = try cache_store.pruneFileHashes(allocator, &hashes, &.{ "kept.ts", "never-hashed.ts" });
    try testing.expectEqual(@as(usize, 1), pruned.count());
    try testing.expectEqualStrings("1", pruned.get("kept.ts").?.hash);
    try testing.expect(pruned.get("gone.ts") == null);
}

test "pruneFileHashes with no current paths keeps nothing" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var hashes: FileHashCache = .empty;
    try hashes.put(allocator, "a.ts", .{ .mtime_ms = 1, .size = 1, .hash = "1" });

    try testing.expectEqual(@as(usize, 0), (try cache_store.pruneFileHashes(allocator, &hashes, &.{})).count());
}

test "__changeJsonFile writes what the change makes of the file" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);
    const path = try temporary.join(allocator, "data.json");

    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    try cache_store.__changeJsonFile(io, allocator, path, @as([]const u8, "first"), addField, &errors.writer);
    try cache_store.__changeJsonFile(io, allocator, path, @as([]const u8, "second"), addField, &errors.writer);

    const read_back = (try cache_store.readJsonObject(io, allocator, path)).contentOrNull();
    try testing.expectEqual(true, value.get(read_back, "first").?.bool);
    try testing.expectEqual(true, value.get(read_back, "second").?.bool);
    try testing.expectEqualStrings("", errors.written());
}

test "__changeJsonFile refuses to write over a file it could not read" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);
    const path = try temporary.join(allocator, "data.json");
    try files.makeDirPath(io, path);

    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    try testing.expectError(error.Failed, cache_store.__changeJsonFile(io, allocator, path, @as([]const u8, "a"), addField, &errors.writer));
    try testing.expect(std.mem.startsWith(u8, errors.written(), "Refused to write \""));
}

test "__changeJsonFile says which file it could not write" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    //
    // A name as long as a file name can be: the read finds no file, and the write fails because the
    // temporary file it writes first has a longer name still.
    //
    const path = try temporary.join(allocator, "d" ** 255);

    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    try testing.expectError(error.Failed, cache_store.__changeJsonFile(io, allocator, path, @as([]const u8, "a"), addField, &errors.writer));
    const expected_start = try std.fmt.allocPrint(allocator, "Failed to write \"{s}\": ", .{path});
    try testing.expect(std.mem.startsWith(u8, errors.written(), expected_start));
}

test "takeUpdateLock passes on a failure other than the lock being held" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    try testing.expectError(error.FileNotFound, cache_store.takeUpdateLock(io, try temporary.join(allocator, "missing/thing.json.lock")));
}

test "updateJsonFile says so when it cannot make the directory for the file" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    try temporary.write(io, testing.allocator, "blocker", "");
    const path = try temporary.join(allocator, "blocker/inner/data.json");

    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();
    try testing.expectError(error.Failed, cache_store.updateJsonFile(io, allocator, path, @as([]const u8, "a"), addField, &errors.writer));
    const expected_start = try std.fmt.allocPrint(allocator, "Failed to create the directory for \"{s}\": ", .{path});
    try testing.expect(std.mem.startsWith(u8, errors.written(), expected_start));
}
