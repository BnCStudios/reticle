//! Compares two reports of `main.zig` over the same tests:
//! `zig-browser-web-tests-compare ZIG_REPORT CHROME_REPORT LOSSES [CAUSES]`.
//! Writes every loss as a line of LOSSES and a summary to the standard output.

const std = @import("std");
const web_tests = @import("web_tests");

const Reader = web_tests.results.Reader;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 4 or args.len > 5) std.process.fatal("usage: {s} ZIG_REPORT CHROME_REPORT LOSSES [CAUSES]", .{args[0]});
    const max_causes = if (args.len == 5) try std.fmt.parseInt(usize, args[4], 10) else 100;

    var zig = try open(arena, io, args[1], .zig);
    var chrome = try open(arena, io, args[2], .chrome);
    if (!std.mem.eql(u8, zig.header.filter, chrome.header.filter)) std.process.fatal("the reports cover different tests", .{});
    var comparison: web_tests.compare.Comparison = .init(arena);
    while (try zig.next(arena)) |record| {
        const other = try chrome.next(arena) orelse std.process.fatal("Chrome's report ends before {s}", .{record.url});
        comparison.add(record, other) catch |err| std.process.fatal("{s} and {s}: {s}", .{ record.url, other.url, @errorName(err) });
    }
    if (try chrome.next(arena)) |record| std.process.fatal("our report ends before {s}", .{record.url});

    var losses: std.Io.Writer.Allocating = .init(arena);
    for (comparison.losses.items) |loss| {
        try std.json.Stringify.value(loss, .{}, &losses.writer);
        try losses.writer.writeByte('\n');
    }
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = args[3], .data = losses.written() });

    var buf: [64 << 10]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buf);
    try stdout.interface.print("WPT {s}, our engine {s}{s}, Chrome {s}\n\n", .{
        zig.header.wpt_commit,
        zig.header.engine_commit orelse "?",
        if (zig.header.engine_modified orelse true) " with changes" else "",
        chrome.header.chrome orelse "?",
    });
    try comparison.write(&stdout.interface, max_causes);
    try stdout.interface.flush();
}

fn open(arena: std.mem.Allocator, io: std.Io, path: []const u8, browser: web_tests.results.Browser) !Reader {
    const text = try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(1 << 30));
    const reader = Reader.open(arena, text) catch |err| std.process.fatal("{s}: {s}", .{ path, @errorName(err) });
    if (reader.header.browser != browser) std.process.fatal("{s} is a report of {t}", .{ path, reader.header.browser });
    return reader;
}
