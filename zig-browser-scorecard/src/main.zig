//! Command line: reads the named files, writes the JSON scoreboard and prints
//! the table. Exits with 1 and writes nothing if any input is refused.

const std = @import("std");
const scoreboard = @import("scoreboard");

const usage =
    \\usage: zig-browser-scoreboard --commit HASH [--paired FILE]... [--test262 FILE]... [--benchmark FILE]... [--wpt FILE] [--json OUT]
    \\
;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;

    var commit: ?[]const u8 = null;
    var wpt: ?[]const u8 = null;
    var out: ?[]const u8 = null;
    var paired: std.ArrayList(scoreboard.File) = .empty;
    var test262: std.ArrayList(scoreboard.File) = .empty;
    var benchmarks: std.ArrayList(scoreboard.File) = .empty;
    var args = try init.minimal.args.iterateAllocator(arena);
    _ = args.next();
    while (args.next()) |arg| {
        const value = args.next() orelse std.process.fatal("{s} needs a value\n{s}", .{ arg, usage });
        if (std.mem.eql(u8, arg, "--paired")) {
            try paired.append(arena, try read(io, arena, value, scoreboard.paired.max_bytes));
            continue;
        }
        if (std.mem.eql(u8, arg, "--test262")) {
            try test262.append(arena, try read(io, arena, value, scoreboard.test262.max_bytes));
            continue;
        }
        if (std.mem.eql(u8, arg, "--benchmark")) {
            try benchmarks.append(arena, try read(io, arena, value, scoreboard.benchmark.max_bytes));
            continue;
        }
        const target = if (std.mem.eql(u8, arg, "--commit"))
            &commit
        else if (std.mem.eql(u8, arg, "--wpt"))
            &wpt
        else if (std.mem.eql(u8, arg, "--json"))
            &out
        else
            std.process.fatal("unknown argument {s}\n{s}", .{ arg, usage });
        if (target.* != null) std.process.fatal("{s} was given twice\n{s}", .{ arg, usage });
        target.* = value;
    }

    const result = try scoreboard.build(arena, .{
        .commit = commit orelse std.process.fatal("--commit is required\n{s}", .{usage}),
        .paired = paired.items,
        .test262 = test262.items,
        .benchmarks = benchmarks.items,
        .wpt = if (wpt) |path| try read(io, arena, path, scoreboard.wpt.max_bytes) else null,
    });
    const board = switch (result) {
        .refused => |refusals| {
            for (refusals) |r| std.debug.print("refused {s}: {s}\n", .{ r.name, r.reason });
            return 1;
        },
        .board => |b| b,
    };

    if (out) |path| try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = try board.json(arena) });
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    try board.writeText(&stdout.interface);
    try stdout.interface.flush();
    return 0;
}

fn read(io: std.Io, arena: std.mem.Allocator, path: []const u8, max_bytes: usize) !scoreboard.File {
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(max_bytes + 1)) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        error.StreamTooLong => std.process.fatal("refused {s}: larger than {d} bytes", .{ path, max_bytes }),
        else => std.process.fatal("cannot read {s}: {t}", .{ path, err }),
    };
    return .{ .name = path, .bytes = bytes };
}
