const std = @import("std");
const wc = @import("what-changed");

//
// The performance benchmarks.
//
// The stages a check is made of, at four tree sizes, so how the cost grows with a project is
// visible rather than one number from one machine.
//

//
// The tree sizes each benchmark is run at. The largest is well past any real repository, so how the
// curve grows is visible rather than just one number.
//
const TREE_SIZES = [_]usize{ 100, 1000, 5000, 20000 };

//
// Bytes written into each generated file. Small on purpose: this measures the tool's own cost, and a
// large payload would only measure the filesystem's read throughput.
// Public only so the tests in run.test.zig can reach it. Nothing else calls it.
//
//
pub const FILE_SIZE_BYTES = 512;

//
// The slowest a single warm check is allowed to be, in milliseconds per file. A warm check is one
// `stat` and a map lookup, so anything approaching a millisecond per file means something is wrong.
//
// Nowhere near what a warm check actually costs. It is there to catch a change that makes the warm
// path read files again, which shows up as a jump towards the cold numbers, not to police small
// variations between machines.
//
const WARM_BUDGET_MS_PER_FILE = 0.15;

//
// One measured result, ready to be printed as a row.
//
const BenchmarkResult = struct {
    //
    // What was measured.
    //
    name: []const u8,

    //
    // How many files the tree held.
    //
    file_count: usize,

    //
    // How long the measured work took, in milliseconds.
    //
    milliseconds: f64,
};

//
// Every result gathered so far, printed as one table at the end.
// Public only so the tests in run.test.zig can reach it. Nothing else calls it.
//
//
pub var results: std.ArrayList(BenchmarkResult) = .empty;

//
// Where the benchmark's own output goes.
// Public only so the tests in run.test.zig can reach it. Nothing else calls it.
//
//
pub var stdout: wc.output.Output = undefined;

//
// Starts a measurement.
//
// The "awake" clock, which counts forwards while the machine is running and is not affected by the
// system clock being adjusted. Measuring against the wall clock would report a negative duration
// the moment NTP nudged it mid-run.
// Public only so the tests in run.test.zig can reach it. Nothing else calls it.
//
//
pub fn start(io: std.Io) i96 {
    return std.Io.Clock.Timestamp.now(io, .awake).raw.nanoseconds;
}

//
// Finishes a measurement, in milliseconds.
// Public only so the tests in run.test.zig can reach it. Nothing else calls it.
//
//
pub fn elapsedMs(io: std.Io, from: i96) f64 {
    const now = std.Io.Clock.Timestamp.now(io, .awake).raw.nanoseconds;
    return @as(f64, @floatFromInt(now - from)) / std.time.ns_per_ms;
}

//
// Records a measurement and prints it as it happens, so a long run shows progress.
//
fn record(allocator: std.mem.Allocator, name: []const u8, file_count: usize, milliseconds: f64) !void {
    try results.append(allocator, .{ .name = name, .file_count = file_count, .milliseconds = milliseconds });
    stdout.line("  {s} at {d} files: {d:.1}ms", .{ name, file_count, milliseconds });
}

//
// Writes a tree of files spread across directories, laid out like a real project rather than one
// flat directory, and returns their relative paths.
// Public only so the tests in run.test.zig can reach it. Nothing else calls it.
//
//
pub fn buildFileTree(io: std.Io, allocator: std.mem.Allocator, root_dir: []const u8, file_count: usize) ![][]const u8 {
    const files_per_directory = 50;
    const directory_count = (file_count + files_per_directory - 1) / files_per_directory;

    var relative_paths: std.ArrayList([]const u8) = .empty;
    const content = try allocator.alloc(u8, FILE_SIZE_BYTES);
    @memset(content, 'x');

    var directory_index: usize = 0;
    while (directory_index < directory_count) : (directory_index += 1) {
        const directory = try std.fmt.allocPrint(allocator, "packages/package-{d}/src", .{directory_index});
        try wc.files.makeDirPath(io, try wc.files.joinPath(allocator, &.{ root_dir, directory }));

        var file_index: usize = 0;
        while (file_index < files_per_directory and relative_paths.items.len < file_count) : (file_index += 1) {
            const relative_path = try std.fmt.allocPrint(allocator, "{s}/file-{d}.ts", .{ directory, file_index });

            //
            // The path is written into the file, so no two files share content and the hashing has
            // as much to do as it would on a real tree.
            //
            const body = try std.mem.concat(allocator, u8, &.{ content, relative_path });
            try wc.files.writeFile(io, try wc.files.joinPath(allocator, &.{ root_dir, relative_path }), body);

            try relative_paths.append(allocator, relative_path);
        }
    }

    return relative_paths.toOwnedSlice(allocator);
}

//
// Measures the stages that decide how long a check takes: hashing with a cold cache, hashing with a
// warm one, and the changed-file diff.
// Public only so the tests in run.test.zig can reach it. Nothing else calls it.
//
//
pub fn benchmarkSize(io: std.Io, allocator: std.mem.Allocator, file_count: usize) !bool {
    var temporary = try wc.files.TemporaryDir.create(io, allocator);
    defer temporary.destroy(io, allocator);

    var within_budget = true;

    const relative_paths = try buildFileTree(io, allocator, temporary.path, file_count);

    var cold_cache: wc.file_hash.FileHashCache = .empty;
    var at = start(io);
    _ = try wc.file_hash.hashFiles(io, allocator, temporary.path, relative_paths, &cold_cache);
    try record(allocator, "hash (cold, reads every file)", file_count, elapsedMs(io, at));

    at = start(io);
    var hashes = (try wc.file_hash.hashFiles(io, allocator, temporary.path, relative_paths, &cold_cache)).hashes;
    const warm_ms = elapsedMs(io, at);
    try record(allocator, "hash (warm, stat only)", file_count, warm_ms);

    const per_file_ms = warm_ms / @as(f64, @floatFromInt(file_count));
    if (per_file_ms > WARM_BUDGET_MS_PER_FILE) {
        stdout.line("  BUDGET EXCEEDED: warm hashing took {d:.4}ms per file, budget is {d}ms", .{ per_file_ms, WARM_BUDGET_MS_PER_FILE });
        within_budget = false;
    }

    var baseline = try hashes.clone(allocator);

    at = start(io);
    std.mem.doNotOptimizeAway(try wc.changed_files.diffFileHashes(allocator, &hashes, &baseline, &.{}));
    try record(allocator, "diff files (nothing changed)", file_count, elapsedMs(io, at));

    var one_changed = try hashes.clone(allocator);
    try one_changed.put(allocator, relative_paths[0], "changed");

    at = start(io);
    std.mem.doNotOptimizeAway(try wc.changed_files.diffFileHashes(allocator, &one_changed, &baseline, &.{}));
    try record(allocator, "diff files (one changed)", file_count, elapsedMs(io, at));

    return within_budget;
}

//
// Every distinct stage name, in the order they were first measured.
// Public only so the tests in run.test.zig can reach it. Nothing else calls it.
//
//
pub fn stageNames(allocator: std.mem.Allocator) ![][]const u8 {
    var names: std.StringArrayHashMapUnmanaged(void) = .empty;
    for (results.items) |result| {
        try names.put(allocator, result.name, {});
    }
    return allocator.dupe([]const u8, names.keys());
}

//
// The measurement for one stage at one size, or null when there is none.
// Public only so the tests in run.test.zig can reach it. Nothing else calls it.
//
//
pub fn measurementFor(name: []const u8, file_count: usize) ?f64 {
    for (results.items) |result| {
        if (result.file_count == file_count and std.mem.eql(u8, result.name, name)) {
            return result.milliseconds;
        }
    }
    return null;
}

//
// Prints every measurement as one markdown table, so the numbers can be pasted straight into the
// docs.
//
fn printTable(allocator: std.mem.Allocator) !void {
    const names = try stageNames(allocator);

    stdout.blank();
    try printHeader();
    for (names) |name| {
        stdout.writer.print("| {s} |", .{name}) catch {};
        for (TREE_SIZES) |size| {
            if (measurementFor(name, size)) |milliseconds| {
                stdout.writer.print(" {d:.1}ms |", .{milliseconds}) catch {};
            } else {
                stdout.writer.print("  |", .{}) catch {};
            }
        }
        stdout.blank();
    }

    stdout.blank();
    try printHeader();
    for (names) |name| {
        stdout.writer.print("| {s} (per file) |", .{name}) catch {};
        for (TREE_SIZES) |size| {
            if (measurementFor(name, size)) |milliseconds| {
                stdout.writer.print(" {d:.2}us |", .{milliseconds / @as(f64, @floatFromInt(size)) * 1000}) catch {};
            } else {
                stdout.writer.print("  |", .{}) catch {};
            }
        }
        stdout.blank();
    }
}

//
// Prints the two header rows a markdown table needs.
//
fn printHeader() !void {
    stdout.writer.print("| Stage |", .{}) catch {};
    for (TREE_SIZES) |size| {
        stdout.writer.print(" {d} files |", .{size}) catch {};
    }
    stdout.blank();

    stdout.writer.print("| --- |", .{}) catch {};
    for (TREE_SIZES) |_| {
        stdout.writer.print(" --- |", .{}) catch {};
    }
    stdout.blank();
}

//
// Runs every benchmark at every size and exits non-zero if any of them blew its budget.
//
pub fn main(init: std.process.Init) !u8 {
    const allocator = init.arena.allocator();

    var buffer: [64 * 1024]u8 = undefined;
    var stdout_file = std.Io.File.stdout().writer(init.io, &buffer);
    stdout = .{ .writer = &stdout_file.interface };

    stdout.line("what-changed performance benchmarks", .{});
    stdout.line("File size: {d} bytes. Warm budget: {d}ms per file.", .{ FILE_SIZE_BYTES, WARM_BUDGET_MS_PER_FILE });
    stdout.blank();

    var all_within_budget = true;
    for (TREE_SIZES) |file_count| {
        stdout.line("{d} files:", .{file_count});
        const within_budget = try benchmarkSize(init.io, allocator, file_count);
        all_within_budget = all_within_budget and within_budget;
        stdout.blank();
    }

    try printTable(allocator);

    stdout.blank();
    if (!all_within_budget) {
        stdout.line("FAIL: at least one stage exceeded its budget.", .{});
        stdout_file.interface.flush() catch {};
        return 1;
    }
    stdout.line("PASS: every stage within budget.", .{});

    stdout_file.interface.flush() catch {};
    return 0;
}

test {
    //
    // The tests live in their own file so a change to them is never mistaken for a change
    // to the code. Nothing else imports that file, so naming it here is what runs it.
    //
    _ = @import("run.test.zig");
}
