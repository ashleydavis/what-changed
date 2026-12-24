const std = @import("std");
const wc = @import("what-changed");
const run = @import("run.zig");
const testing = std.testing;

test "buildFileTree writes the requested number of files, spread across directories" {
    const io = testing.io;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try wc.files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    const paths = try run.buildFileTree(io, allocator, temporary.path, 120);

    try testing.expectEqual(@as(usize, 120), paths.len);
    try testing.expectEqualStrings("packages/package-0/src/file-0.ts", paths[0]);
    try testing.expectEqualStrings("packages/package-2/src/file-19.ts", paths[119]);
    try testing.expect(try temporary.has(io, testing.allocator, "packages/package-0/src/file-0.ts"));
    try testing.expect(try temporary.has(io, testing.allocator, "packages/package-2/src/file-19.ts"));
}

test "buildFileTree gives every file different content, so hashing has real work to do" {
    const io = testing.io;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try wc.files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    const paths = try run.buildFileTree(io, allocator, temporary.path, 3);

    var cache: wc.file_hash.FileHashCache = .empty;
    var hashes = (try wc.file_hash.hashFiles(io, allocator, temporary.path, paths, &cache)).hashes;

    try testing.expect(!std.mem.eql(u8, hashes.get(paths[0]).?, hashes.get(paths[1]).?));
    try testing.expect(!std.mem.eql(u8, hashes.get(paths[1]).?, hashes.get(paths[2]).?));
}

test "buildFileTree writes files of the size the benchmark says it does" {
    const io = testing.io;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var temporary = try wc.files.TemporaryDir.create(io, testing.allocator);
    defer temporary.destroy(io, testing.allocator);

    const paths = try run.buildFileTree(io, allocator, temporary.path, 1);
    const stat = try wc.files.statFile(io, try wc.files.joinPath(allocator, &.{ temporary.path, paths[0] }));

    try testing.expectEqual(@as(u64, run.FILE_SIZE_BYTES + paths[0].len), stat.size);
}

test "elapsedMs measures forwards" {
    const io = testing.io;

    const at = run.start(io);
    wc.files.sleepMs(io, 1);
    try testing.expect(run.elapsedMs(io, at) >= 1.0);
}

test "measurementFor finds a recorded result and reports a missing one" {
    const results = [_]run.BenchmarkResult{.{ .name = "hash", .file_count = 100, .milliseconds = 2.5 }};

    try testing.expectEqual(@as(f64, 2.5), run.measurementFor(&results, "hash", 100).?);
    try testing.expect(run.measurementFor(&results, "hash", 1000) == null);
    try testing.expect(run.measurementFor(&results, "other", 100) == null);
}

test "stageNames lists each stage once, in the order first measured" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const results = [_]run.BenchmarkResult{
        .{ .name = "cold", .file_count = 100, .milliseconds = 1 },
        .{ .name = "warm", .file_count = 100, .milliseconds = 1 },
        .{ .name = "cold", .file_count = 1000, .milliseconds = 1 },
    };

    const names = try run.stageNames(allocator, &results);
    try testing.expectEqual(@as(usize, 2), names.len);
    try testing.expectEqualStrings("cold", names[0]);
    try testing.expectEqualStrings("warm", names[1]);
}

test "record keeps the result and prints it as it happens" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var results: std.ArrayList(run.BenchmarkResult) = .empty;
    var captured = std.Io.Writer.Allocating.init(allocator);
    const stdout = &captured.writer;

    try run.record(allocator, &results, stdout, "hash", 100, 2.5);

    try testing.expectEqual(@as(usize, 1), results.items.len);
    try testing.expectEqualStrings("hash", results.items[0].name);
    try testing.expectEqualStrings("  hash at 100 files: 2.5ms\n", captured.written());
}

test "printHeader prints the column names and the markdown separator" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    var captured = std.Io.Writer.Allocating.init(arena.allocator());
    const stdout = &captured.writer;

    try run.printHeader(stdout);

    try testing.expectEqualStrings(
        "| Stage | 100 files | 1000 files | 5000 files | 20000 files |\n| --- | --- | --- | --- | --- |\n",
        captured.written(),
    );
}

test "printTable prints the totals, then the same results per file, leaving a missing size empty" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var captured = std.Io.Writer.Allocating.init(allocator);
    const stdout = &captured.writer;

    const results = [_]run.BenchmarkResult{.{ .name = "hash", .file_count = 100, .milliseconds = 2.5 }};
    try run.printTable(allocator, &results, stdout);

    try testing.expect(std.mem.indexOf(u8, captured.written(), "| hash | 2.5ms |  |  |  |\n") != null);
    try testing.expect(std.mem.indexOf(u8, captured.written(), "| hash (per file) | 25.00us |  |  |  |\n") != null);
}

test "benchmarkSize measures every stage and stays within budget" {
    const io = testing.io;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    //
    // Run at a tiny size, so the benchmark's own correctness is checked without the test suite
    // paying for a twenty-thousand-file tree.
    //
    var results: std.ArrayList(run.BenchmarkResult) = .empty;
    var captured = std.Io.Writer.Allocating.init(allocator);
    const stdout = &captured.writer;

    try testing.expect(try run.benchmarkSize(io, allocator, &results, stdout, 60));
    try testing.expectEqual(@as(usize, 4), results.items.len);

    for (results.items) |result| {
        try testing.expectEqual(@as(usize, 60), result.file_count);
        try testing.expect(result.milliseconds >= 0);
    }

    //
    // The warm run must be faster than the cold one. That is the whole claim the cache makes, and a
    // change that broke it would otherwise show up only as a slow build nobody traced back here.
    //
    try testing.expect(results.items[1].milliseconds < results.items[0].milliseconds);
}
