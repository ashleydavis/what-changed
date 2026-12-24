const std = @import("std");
const files = @import("files.zig");
const testing = std.testing;

test "isAbsolutePath spots both platform-absolute paths and leading slashes" {
    try testing.expect(files.isAbsolutePath("/etc/passwd"));
    try testing.expect(files.isAbsolutePath("/"));
    try testing.expect(!files.isAbsolutePath("src"));
    try testing.expect(!files.isAbsolutePath("src/a.ts"));
    try testing.expect(!files.isAbsolutePath("./src"));
    try testing.expect(!files.isAbsolutePath(""));
}

test "resolvePath resolves relative paths against the base and leaves absolute ones alone" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    try testing.expectEqualStrings("/work/src", try files.resolvePath(allocator, "/work", "src"));
    try testing.expectEqualStrings("/other", try files.resolvePath(allocator, "/work", "/other"));
    try testing.expectEqualStrings("/work", try files.resolvePath(allocator, "/work", "."));
    try testing.expectEqualStrings("/work/b", try files.resolvePath(allocator, "/work", "a/../b"));
}

test "dirName gives the directory a path is in" {
    try testing.expectEqualStrings("/work", files.dirName("/work/what-changed.yaml"));
    try testing.expectEqualStrings("/work/nested", files.dirName("/work/nested/what-changed.yaml"));
    try testing.expectEqualStrings(".", files.dirName("what-changed.yaml"));
}

test "joinPath and extension work on the pieces of a path" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    try testing.expectEqualStrings("a/b/c.txt", try files.joinPath(arena.allocator(), &.{ "a", "b", "c.txt" }));
    try testing.expectEqualStrings(".yaml", files.extension("what-changed.yaml"));
    try testing.expectEqualStrings("", files.extension("what-changed"));
}

test "describeError words the common failures the way a person expects" {
    try testing.expectEqualStrings("no such file or directory", files.describeError(error.FileNotFound));
    try testing.expectEqualStrings("permission denied", files.describeError(error.AccessDenied));
    try testing.expectEqualStrings("illegal operation on a directory", files.describeError(error.IsDir));
    try testing.expectEqualStrings("Unexpected", files.describeError(error.Unexpected));
}

test "errorCode names the errno" {
    try testing.expectEqualStrings("ENOENT", files.errorCode(error.FileNotFound));
    try testing.expectEqualStrings("EACCES", files.errorCode(error.AccessDenied));
    try testing.expectEqualStrings("EISDIR", files.errorCode(error.IsDir));
    try testing.expectEqualStrings("ENOSPC", files.errorCode(error.NoSpaceLeft));
}

test "describeOperation reads as one whole message" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    try testing.expectEqualStrings(
        "ENOENT: no such file or directory, open '/work/missing.yaml'",
        try files.describeOperation(arena.allocator(), error.FileNotFound, "open", "/work/missing.yaml"),
    );
}

test "readFile and writeFile round trip a file" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    const path = try temporary.join(allocator, "nested/file.txt");
    try files.makeParentDir(io, path);
    try files.writeFile(io, path, "contents");
    try testing.expectEqualStrings("contents", try files.readFile(io, allocator, path));
}

test "fileExists answers for a file that is there and one that is not" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    try temporary.write(io, testing.allocator, "here.txt", "x");
    try testing.expect(files.fileExists(io, try temporary.join(allocator, "here.txt")));
    try testing.expect(!files.fileExists(io, try temporary.join(allocator, "gone.txt")));
}

test "readFile reports a missing file rather than returning nothing" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    try testing.expectError(error.FileNotFound, files.readFile(io, allocator, try temporary.join(allocator, "gone.txt")));
}

test "makeDirPath creates every directory in the path" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    const deep = try temporary.join(allocator, "a/b/c");
    try files.makeDirPath(io, deep);
    try files.makeDirPath(io, deep); // Doing it twice is not an error.

    try files.writeFile(io, try temporary.join(allocator, "a/b/c/file.txt"), "x");
    try testing.expect(try temporary.has(io, testing.allocator, "a/b/c/file.txt"));
}

test "renameFile moves a file over whatever was there" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    try temporary.write(io, testing.allocator, "from.txt", "new");
    try temporary.write(io, testing.allocator, "to.txt", "old");
    try files.renameFile(io, try temporary.join(allocator, "from.txt"), try temporary.join(allocator, "to.txt"));

    try testing.expectEqualStrings("new", try temporary.read(io, allocator, "to.txt"));
    try testing.expect(!try temporary.has(io, testing.allocator, "from.txt"));
}

test "removeFile deletes a file and reports a missing one" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    try temporary.write(io, testing.allocator, "gone.txt", "x");
    try files.removeFile(io, try temporary.join(allocator, "gone.txt"));
    try testing.expect(!try temporary.has(io, testing.allocator, "gone.txt"));

    //
    // The caller decides what a missing file means. `clearAbandonedLock` shrugs at it and
    // `releaseUpdateLock` counts it as released, and neither could if this swallowed it.
    //
    try testing.expectError(error.FileNotFound, files.removeFile(io, try temporary.join(allocator, "never-existed.txt")));
}

test "createFileExclusive lets exactly one caller win" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);
    const lock_path = try temporary.join(allocator, "thing.lock");

    try files.createFileExclusive(io, lock_path);

    //
    // The second caller is refused. This is what makes the update lock safe across processes: the
    // filesystem, not this code, decides who gets it.
    //
    try testing.expectError(error.PathAlreadyExists, files.createFileExclusive(io, lock_path));

    try files.removeFile(io, lock_path);
    try files.createFileExclusive(io, lock_path);
}

test "statFile reads the size and a plausible modification time" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    try temporary.write(io, testing.allocator, "sized.txt", "12345");
    const stat = try files.statFile(io, try temporary.join(allocator, "sized.txt"));

    try testing.expectEqual(@as(u64, 5), stat.size);
    //
    // Only that it is a real wall-clock time in milliseconds, not what it is: the file was written
    // by this test, so anything from the last day is right and a fixed value would be wrong.
    //
    try testing.expect(stat.mtime_ms > 1_600_000_000_000.0);
}

test "openFile and fileReader stream a file's bytes" {
    const io = testing.io;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);
    try temporary.write(io, testing.allocator, "streamed.txt", "abcdefghij");

    const file = try files.openFile(io, try temporary.join(allocator, "streamed.txt"));
    defer files.closeFile(io, file);

    var reader_buffer: [4]u8 = undefined;
    var chunk: [4]u8 = undefined;
    var reader = files.fileReader(io, file, &reader_buffer);

    var seen: usize = 0;
    while (true) {
        const read_bytes = reader.interface.readSliceShort(&chunk) catch break;
        if (read_bytes == 0) break;
        seen += read_bytes;
    }
    try testing.expectEqual(@as(usize, 10), seen);
}

test "nowMs reads a real wall-clock time" {
    try testing.expect(files.nowMs(testing.io) > 1_600_000_000_000.0);
}

test "TemporaryDir gives each caller its own directory" {
    const io = testing.io;

    var first = try files.TemporaryDir.create(io, testing.allocator);
    defer first.destroy(io, testing.allocator);
    var second = try files.TemporaryDir.create(io, testing.allocator);
    defer second.destroy(io, testing.allocator);

    try testing.expect(!std.mem.eql(u8, first.path, second.path));

    try first.write(io, testing.allocator, "only-here.txt", "x");
    try testing.expect(try first.has(io, testing.allocator, "only-here.txt"));
    try testing.expect(!try second.has(io, testing.allocator, "only-here.txt"));
}

test "TemporaryDir writes, reads and finds a file whose path is longer than 512 bytes" {
    const io = testing.io;

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    const directory_name = "d" ** 200;
    const sub_path = directory_name ++ "/" ++ directory_name ++ "/" ++ directory_name ++ "/a.txt";
    try testing.expect(temporary.path.len + 1 + sub_path.len > 512);

    try temporary.write(io, testing.allocator, sub_path, "long");
    try testing.expect(try temporary.has(io, testing.allocator, sub_path));

    const contents = try temporary.read(io, testing.allocator, sub_path);
    defer testing.allocator.free(contents);

    try testing.expectEqualStrings("long", contents);
}

//
// Writes, finds and reads one file, so every allocation the three make can be failed in turn.
//
pub fn write_has_and_read(
    gpa: std.mem.Allocator,
    io: std.Io,
    temporary: *const files.TemporaryDir,
) !void {
    try temporary.write(io, gpa, "failing/file.txt", "contents");
    try testing.expect(try temporary.has(io, gpa, "failing/file.txt"));

    const contents = try temporary.read(io, gpa, "failing/file.txt");
    defer gpa.free(contents);

    try testing.expectEqualStrings("contents", contents);
}

test "TemporaryDir write, has and read free everything when an allocation fails" {
    const io = testing.io;

    var temporary = try files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    try testing.checkAllAllocationFailures(
        testing.allocator,
        write_has_and_read,
        .{ io, &temporary },
    );
}

//
// Makes and removes one directory, so every allocation `create` makes can be failed in turn.
//
pub fn create_and_destroy(gpa: std.mem.Allocator, io: std.Io) !void {
    var temporary = try files.TemporaryDir.create(io, gpa);
    defer temporary.destroy(io, gpa);

    try testing.expect(std.mem.startsWith(u8, temporary.path, "/tmp/what-changed-test-"));
}

test "TemporaryDir create frees its path when an allocation fails" {
    try testing.checkAllAllocationFailures(testing.allocator, create_and_destroy, .{testing.io});
}

test "readWorkingDirectory reads the directory the process was started in" {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();

    const expected = try std.process.currentPathAlloc(testing.io, testing.allocator);
    defer testing.allocator.free(expected);

    const cwd = try files.readWorkingDirectory(testing.io, testing.allocator, &errors.writer);
    defer testing.allocator.free(cwd);

    try testing.expectEqualStrings(expected, cwd);
    try testing.expect(files.isAbsolutePath(cwd));
    try testing.expectEqualStrings("", errors.written());
}

//
// Reads the working directory and frees it, for the allocation failure test below.
//
fn readWorkingDirectoryAndFree(allocator: std.mem.Allocator) !void {
    var errors: std.Io.Writer.Allocating = .init(testing.allocator);
    defer errors.deinit();

    const cwd = try files.readWorkingDirectory(testing.io, allocator, &errors.writer);
    allocator.free(cwd);
}

test "readWorkingDirectory passes on running out of memory and leaks nothing" {
    //
    // Any error other than running out of memory fails this, so it also shows that running out of
    // memory is passed on as it is, not reported as a directory that could not be read.
    //
    try testing.checkAllAllocationFailures(testing.allocator, readWorkingDirectoryAndFree, .{});
}

test "errorCode falls back to the error's own name" {
    try testing.expectEqualStrings("Unexpected", files.errorCode(error.Unexpected));
}

test "sleepMs waits and returns" {
    files.sleepMs(testing.io, 1);
}
