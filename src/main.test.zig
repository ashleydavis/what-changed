const std = @import("std");
const builtin = @import("builtin");
const main = @import("main.zig");
const commander = wc.commander;
const testing = std.testing;
const harness = @import("cmd/test/harness.zig");
const wc = @import("what-changed");

test "platformName uses the names a config is written against" {
    //
    // Node's names, not Zig's: "darwin" rather than "macos", "win32" rather than "windows". A config
    // saying `platforms: [darwin]` has to keep meaning macOS.
    //
    const name = main.platformName();
    try testing.expect(name.len > 0);
    try testing.expect(std.mem.indexOfScalar(u8, name, ' ') == null);

    switch (builtin.os.tag) {
        .linux => try testing.expectEqualStrings("linux", name),
        .macos => try testing.expectEqualStrings("darwin", name),
        .windows => try testing.expectEqualStrings("win32", name),
        else => {},
    }
}

test "buildProgram declares every command the tool has" {
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const program = main.buildProgram(scenario.allocator());

    for ([_][]const u8{ "summary", "changes", "targets", "baseline", "cache", "version" }) |name| {
        try testing.expect(program.findSubcommand(name) != null);
    }

    //
    // The program declares no --config of its own. Declaring it in both places makes the parser
    // resolve it to the program's copy, where nothing reads it.
    //
    try testing.expect(program.findOption("--config") == null);
    try testing.expect(program.positional_options);
}

test "the program help names every command and the usage line a script looks for" {
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const help = try commander.renderHelp(scenario.allocator(), main.buildProgram(scenario.allocator()));

    try testing.expect(std.mem.startsWith(u8, help, "Usage: what-changed [options] [command]"));
    for ([_][]const u8{ "summary", "changes", "targets", "baseline", "cache", "version" }) |name| {
        try testing.expect(std.mem.indexOf(u8, help, name) != null);
    }
    try testing.expect(std.mem.indexOf(u8, help, "what-changed targets list") != null);

    //
    // Printing usage rather than reporting is the point of the no-command case: the first thing
    // someone tries must not have a side effect they did not ask for.
    //
    try testing.expect(std.mem.indexOf(u8, help, "Changed since the baseline") == null);
}

test "the program's help option is --help, and -h is not one of its spellings" {
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const program = main.buildProgram(scenario.allocator());

    try testing.expect(program.isHelpFlag("--help"));
    try testing.expect(!program.isHelpFlag("-h"));
    try testing.expect(program.isVersionFlag("-v"));
    try testing.expect(program.isVersionFlag("--version"));
}

test "an unknown option is refused through the whole program" {
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    var runner = commander.Program{ .out = &scenario.captured.writer, .err = &scenario.errors.writer };

    try testing.expectError(error.Refused, commander.parse(scenario.allocator(), testing.io, &runner, main.buildProgram(scenario.allocator()), &.{"--nosuchoption"}));
    try testing.expectEqualStrings("error: unknown option '--nosuchoption'", runner.message.?);
}

test "--config reaches the subcommand it follows" {
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    const program = main.buildProgram(scenario.allocator());

    //
    // The real action reads the process's working directory, so parsing through to it would report
    // on whatever directory the tests run in. A parse that runs nothing still fills in what the
    // action would have read.
    //
    const targets = program.findSubcommand("targets").?;
    _ = targets.action(harness.doNothing);

    var runner = commander.Program{ .out = &scenario.captured.writer, .err = &scenario.errors.writer };

    try commander.parse(scenario.allocator(), testing.io, &runner, program, &.{ "targets", "--config", "other.yaml" });
    try testing.expectEqualStrings("other.yaml", targets.optionValue("config").?);
}

test "an action's failure comes back as a refusal with its own message" {
    var scenario = try harness.Scenario.create(testing.io);
    defer scenario.destroy(testing.io);

    //
    // `version`, because its action is the one that reads nothing from the process.
    //
    var runner = commander.Program{ .out = &scenario.captured.writer, .err = &scenario.errors.writer };

    try testing.expectError(error.Refused, commander.parse(scenario.allocator(), testing.io, &runner, main.buildProgram(scenario.allocator()), &.{ "version", "--output", "xml" }));
    try testing.expect(std.mem.indexOf(u8, scenario.errors.written(), "Unknown --output format") != null);
}
