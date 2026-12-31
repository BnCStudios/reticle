//! The program of `zig build scaling-bench`, which starts it once for each point of the plan and
//! once more for the report:
//!
//!     --point CASE N SECONDS MIB      runs one point and writes a line of JSON
//!     --report [--json] [CASE N FILE]...
//!
//! The report is a table. With `--json` it goes to stderr, and lines of JSON to stdout.

const std = @import("std");
const plan = @import("scaling_plan.zig");
const cases = @import("scaling_cases.zig");
const report = @import("scaling_report.zig");
const checked = @import("scaling_checked.zig");
const Guard = @import("scaling_guard.zig").Guard;

pub const std_options: std.Options = .{ .logFn = checked.log };

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    if (args.len == 6 and std.mem.eql(u8, args[1], "--point")) {
        return runPoint(init.io, args[2], try number(args[3]), try number(args[4]), try number(args[5]));
    }
    if (args.len >= 2 and std.mem.eql(u8, args[1], "--report")) return writeReport(init.io, a, args[2..]);
    std.process.fatal("use `zig build scaling-bench`", .{});
}

fn number(text: []const u8) !u64 {
    return std.fmt.parseInt(u64, text, 10);
}

fn runPoint(io: std.Io, id: []const u8, n: u64, seconds: u64, mib: u64) !void {
    if (plan.find(id) == null) std.process.fatal("no case {s}", .{id});
    var arena: std.heap.ArenaAllocator = .init(std.heap.smp_allocator);
    var memory: checked.Checked = .{};
    const backing = if (std.debug.runtime_safety) memory.allocator() else std.heap.smp_allocator;
    var guard: Guard = .init(backing, io, mib << 20, seconds * std.time.ns_per_s);
    var process: Process = .{ .io = io };
    var bench: cases.Bench = .{
        .guard = &guard,
        .arena = arena.allocator(),
        .ready = .{ .ctx = &process, .call = Process.forgetPeak },
    };
    const result = try cases.run(&bench, id, n);
    const peak_rss_bytes = try process.peak();
    // What the guard counts can come to nothing even so, as when one block is freed twice and another never.
    const lost = if (std.debug.runtime_safety) memory.finish() else null;
    const record: report.Record = .{
        .outcome = result.outcome,
        .detail = lost orelse result.detail,
        .time_ns = result.time_ns,
        .repeats = result.repeats,
        .peak_bytes = result.peak_bytes,
        .peak_rss_bytes = peak_rss_bytes,
        .work = result.work,
        .leaked = lost != null or guard.live > 0,
    };
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    try std.json.Stringify.value(record, .{}, &stdout.interface);
    try stdout.interface.writeByte('\n');
    try stdout.interface.flush();
}

/// What Linux knows of the memory of this process.
const Process = struct {
    io: std.Io,

    /// Lets the highest use of memory start from what is in use now, without what the input took.
    fn forgetPeak(ctx: *anyopaque) void {
        const self: *Process = @ptrCast(@alignCast(ctx));
        // Where that is not allowed, the peak has the input in it.
        const file = std.Io.Dir.cwd().openFile(self.io, "/proc/self/clear_refs", .{ .mode = .write_only }) catch return;
        defer file.close(self.io);
        file.writeStreamingAll(self.io, "5") catch return;
    }

    fn peak(self: *Process) !usize {
        const file = try std.Io.Dir.cwd().openFile(self.io, "/proc/self/status", .{});
        defer file.close(self.io);
        // Its size is given as zero, so it has to be read until it ends.
        var reader = file.readerStreaming(self.io, &.{});
        var buffer: [8192]u8 = undefined;
        const text = buffer[0..try reader.interface.readSliceShort(&buffer)];
        const key = "VmHWM:";
        const start = std.mem.indexOf(u8, text, key) orelse return error.NoPeak;
        var words = std.mem.tokenizeAny(u8, text[start + key.len ..], " \t\n");
        return 1024 * try std.fmt.parseInt(usize, words.next() orelse return error.NoPeak, 10);
    }
};

fn writeReport(io: std.Io, a: std.mem.Allocator, args: []const [:0]const u8) !void {
    var is_json = false;
    var rows: std.ArrayList(report.Row) = .empty;
    var series: ?report.Series = null;
    var i: usize = 0;
    while (i < args.len) {
        if (std.mem.eql(u8, args[i], "--json")) {
            is_json = true;
            i += 1;
            continue;
        }
        if (i + 3 > args.len) std.process.fatal("unknown option {s}", .{args[i]});
        const case = plan.find(args[i]) orelse std.process.fatal("no case {s}", .{args[i]});
        const n = try number(args[i + 1]);
        const point = for (case.points) |point| {
            if (point.n == n) break point;
        } else std.process.fatal("{s} has no point {d}", .{ case.id, n });
        if (series == null or series.?.case != case) series = .{ .case = case };
        const output = try std.Io.Dir.cwd().readFileAlloc(io, args[i + 2], a, .limited(1 << 20));
        try rows.append(a, try series.?.row(a, point, output));
        i += 3;
    }
    var buffer: [8192]u8 = undefined;
    if (is_json) {
        var lines = std.Io.File.stdout().writerStreaming(io, &buffer);
        try report.writeJson(&lines.interface, rows.items);
        try lines.interface.flush();
    }
    var table = (if (is_json) std.Io.File.stderr() else std.Io.File.stdout()).writerStreaming(io, &buffer);
    try report.writeMarkdown(&table.interface, rows.items);
    try table.interface.flush();
    if (report.hasFailure(rows.items)) std.process.fatal("a point crashed or lost memory", .{});
}
