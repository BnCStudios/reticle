//! What Linux says about the machine and about who is using it.

const std = @import("std");
const paired = @import("paired");

const report = paired.benchmark.report;

/// Kernel files report a size of zero, so this reads until the end instead.
pub fn text(arena: std.mem.Allocator, io: std.Io, path: []const u8) ![]const u8 {
    const file = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    var out: std.ArrayList(u8) = .empty;
    var buf: [4096]u8 = undefined;
    while (true) {
        const n = file.readStreaming(io, &.{&buf}) catch |err| switch (err) {
            error.EndOfStream => break,
            else => |e| return e,
        };
        try out.appendSlice(arena, buf[0..n]);
    }
    const trimmed = std.mem.trim(u8, out.items, " \n");
    return if (trimmed.len > 0) trimmed else error.EmptySystemFile;
}

pub const Cpu = struct { model: []const u8, count: usize };

pub fn cpu(arena: std.mem.Allocator, io: std.Io) !Cpu {
    var found: Cpu = .{ .model = "unknown", .count = 0 };
    var lines = std.mem.splitScalar(u8, try text(arena, io, "/proc/cpuinfo"), '\n');
    while (lines.next()) |line| {
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        const name = std.mem.trim(u8, line[0..colon], " \t");
        if (std.mem.eql(u8, name, "processor")) found.count += 1;
        if (std.mem.eql(u8, name, "model name")) found.model = std.mem.trim(u8, line[colon + 1 ..], " \t");
    }
    return if (found.count == 0) error.NoCpuFacts else found;
}

/// The number in the line of `source` that starts with `name`.
pub fn number(source: []const u8, name: []const u8) !u64 {
    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, name)) continue;
        var words = std.mem.tokenizeAny(u8, line[name.len..], " \t");
        const word = words.next() orelse continue;
        // `name` may only be the beginning of a longer one.
        return std.fmt.parseInt(u64, word, 10) catch continue;
    }
    return error.MissingNumber;
}

/// Where the kernel tells about processes and cgroups. Tests bring their own.
pub const Kernel = struct {
    processes: []const u8 = "/proc",
    cgroups: []const u8 = "/sys/fs/cgroup",
};

/// Where the cgroup of a process is mounted.
pub fn cgroupOf(arena: std.mem.Allocator, io: std.Io, kernel: Kernel, pid: []const u8) ![]const u8 {
    const source = try text(arena, io, try std.fmt.allocPrint(arena, "{s}/{s}/cgroup", .{ kernel.processes, pid }));
    if (!std.mem.startsWith(u8, source, "0::/")) return error.NoCgroup2;
    return std.mem.concat(arena, u8, &.{ kernel.cgroups, source["0::".len..] });
}

const Status = struct { parent: []const u8, ended: bool };

/// Files of a process that is just starting or ending can be unreadable for a
/// moment. What stays unreadable this often is an error.
pub const attempts = 20;
pub const between_attempts: std.Io.Duration = .fromMilliseconds(5);

/// Null once the process is gone. Nothing else counts as proof of that.
fn statusOf(arena: std.mem.Allocator, io: std.Io, kernel: Kernel, pid: []const u8) !?Status {
    const path = try std.fmt.allocPrint(arena, "{s}/{s}/stat", .{ kernel.processes, pid });
    var failure: anyerror = undefined;
    const stat = for (0..attempts) |_| {
        break text(arena, io, path) catch |err| switch (err) {
            error.FileNotFound => return null,
            else => {
                failure = err;
                try io.sleep(between_attempts, .awake);
                continue;
            },
        };
    } else return failure;
    // The name before it may contain anything, also a parenthesis.
    const after = stat[(std.mem.lastIndexOfScalar(u8, stat, ')') orelse return error.BadStat) + 1 ..];
    var words = std.mem.tokenizeScalar(u8, after, ' ');
    const state = words.next() orelse return error.BadStat;
    const parent = words.next() orelse return error.BadStat;
    for (0..15) |_| _ = words.next();
    const threads = try std.fmt.parseInt(u32, words.next() orelse return error.BadStat, 10);
    // It only waits for its parent then, unless other threads of it go on.
    const dead = std.mem.eql(u8, state, "Z") or std.mem.eql(u8, state, "X");
    return .{ .parent = parent, .ended = dead and threads <= 1 };
}

/// Fails when that cannot be told.
pub fn hasEnded(arena: std.mem.Allocator, io: std.Io, kernel: Kernel, pid: []const u8) !bool {
    const status = try statusOf(arena, io, kernel, pid) orelse return true;
    return status.ended;
}

/// Waits until none of `pids` runs any more.
pub fn awaitEnd(gpa: std.mem.Allocator, io: std.Io, kernel: Kernel, pids: []const []const u8, limit: std.Io.Duration) !void {
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    const start: std.Io.Timestamp = .now(io, .awake);
    for (pids) |pid| while (!try hasEnded(scratch.allocator(), io, kernel, pid)) {
        if (start.untilNow(io, .awake).toNanoseconds() >= limit.toNanoseconds()) return error.StillRunning;
        try io.sleep(.fromMilliseconds(10), .awake);
        _ = scratch.reset(.retain_capacity);
    };
}

/// A process and everything that descends from it, by the IDs of their parents.
/// Empty when it is gone. Fails when any process cannot be looked at, because
/// that one could belong to it.
pub fn family(arena: std.mem.Allocator, io: std.Io, kernel: Kernel, main_pid: []const u8) ![]const []const u8 {
    var parents: std.StringArrayHashMapUnmanaged([]const u8) = .empty;
    var dir = try std.Io.Dir.cwd().openDir(io, kernel.processes, .{ .iterate = true });
    defer dir.close(io);
    var entries = dir.iterate();
    while (try entries.next(io)) |entry| {
        if (!std.ascii.isDigit(entry.name[0])) continue;
        const pid = try arena.dupe(u8, entry.name);
        const status = try statusOf(arena, io, kernel, pid) orelse continue;
        try parents.put(arena, pid, status.parent);
    }
    var out: std.ArrayList([]const u8) = .empty;
    if (!parents.contains(main_pid)) return out.items;
    for (parents.keys()) |pid| {
        var at = pid;
        for (0..64) |_| {
            if (std.mem.eql(u8, at, main_pid)) {
                try out.append(arena, pid);
                break;
            }
            at = parents.get(at) orelse break;
        }
    }
    return out.items;
}

/// Counters since the machine started.
pub const Reading = struct {
    at: std.Io.Timestamp,
    /// In ticks of 10 ms, summed over all CPUs.
    busy: u64,
    /// Everything in our own cgroup, which the browsers must not leave.
    own_us: u64,
    waiting_us: u64,
    io_waiting_us: u64,
    load: f64,

    pub fn take(gpa: std.mem.Allocator, io: std.Io) anyerror!Reading {
        var scratch: std.heap.ArenaAllocator = .init(gpa);
        defer scratch.deinit();
        const arena = scratch.allocator();
        const own = try cgroupOf(arena, io, .{}, "self");
        const load = try text(arena, io, "/proc/loadavg");
        return .{
            .at = .now(io, .awake),
            .busy = try busyTicks(try text(arena, io, "/proc/stat")),
            .own_us = try number(try text(arena, io, try std.fmt.allocPrint(arena, "{s}/cpu.stat", .{own})), "usage_usec"),
            .waiting_us = try waited(try text(arena, io, "/proc/pressure/cpu")),
            .io_waiting_us = try waited(try text(arena, io, "/proc/pressure/io")),
            .load = try std.fmt.parseFloat(f64, load[0 .. std.mem.indexOfScalar(u8, load, ' ') orelse load.len]),
        };
    }

    pub fn since(after: Reading, before: Reading, section: paired.benchmark.plan.Section, first_block: usize, last_block: usize) report.Activity {
        const wall: f64 = @floatFromInt(@max(1, before.at.durationTo(after.at).toNanoseconds()));
        const busy = @as(f64, @floatFromInt(after.busy - before.busy)) * 10 * std.time.ns_per_ms;
        const own = @as(f64, @floatFromInt(after.own_us - before.own_us)) * std.time.ns_per_us;
        return .{
            .section = section,
            .first_block = @intCast(first_block),
            .last_block = @intCast(last_block),
            .wall_ns = @intFromFloat(wall),
            .foreign_cores = @max(0, busy - own) / wall,
            .pressure = @as(f64, @floatFromInt(after.waiting_us - before.waiting_us)) * std.time.ns_per_us / wall,
            .io_pressure = @as(f64, @floatFromInt(after.io_waiting_us - before.io_waiting_us)) * std.time.ns_per_us / wall,
            .load_before = before.load,
            .load_after = after.load,
        };
    }
};

/// All ticks but idle and iowait, from the first line of `/proc/stat`. Guest
/// time is already part of user time; time the hypervisor took is counted.
pub fn busyTicks(stat: []const u8) !u64 {
    var words = std.mem.tokenizeAny(u8, stat[0 .. std.mem.indexOfScalar(u8, stat, '\n') orelse stat.len], " ");
    if (!std.mem.eql(u8, words.next() orelse "", "cpu")) return error.MissingNumber;
    var sum: u64 = 0;
    for (0..8) |i| {
        const ticks = try std.fmt.parseInt(u64, words.next() orelse return error.MissingNumber, 10);
        if (i != 3 and i != 4) sum += ticks;
    }
    return sum;
}

fn waited(pressure: []const u8) !u64 {
    const line = pressure[0 .. std.mem.indexOfScalar(u8, pressure, '\n') orelse pressure.len];
    const at = std.mem.lastIndexOf(u8, line, "total=") orelse return error.MissingNumber;
    return std.fmt.parseInt(u64, line[at + "total=".len ..], 10);
}

pub fn removeTree(io: std.Io, path: []const u8) void {
    // Browser helpers may still be writing for a moment after the main exit.
    for (0..20) |_| {
        std.Io.Dir.cwd().deleteTree(io, path) catch {
            io.sleep(.fromMilliseconds(100), .awake) catch return;
            continue;
        };
        return;
    }
    std.debug.print("could not remove {s}\n", .{path});
}
