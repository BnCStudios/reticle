//! Measures one browser in a cgroup of its own, from outside of it.

const std = @import("std");
const machine = @import("machine.zig");
const paired = @import("paired");

const Memory = paired.benchmark.report.Memory;

/// Far above what either browser needs here. Reaching it makes a reading void.
const limit = "MemoryMax=4G";

/// A command that starts the command after it in a new scope. The scope stays
/// in our own slice, whose limit then covers it as well.
pub fn scope(arena: std.mem.Allocator, own_cgroup: []const u8, unit: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    try out.appendSlice(arena, &.{ "systemd-run", "--user", "--scope", "--quiet", "--collect", try std.fmt.allocPrint(arena, "--unit={s}", .{unit}) });
    const parent = std.fs.path.basenamePosix(std.fs.path.dirnamePosix(own_cgroup) orelse "");
    if (std.mem.endsWith(u8, parent, ".slice")) try out.append(arena, try std.fmt.allocPrint(arena, "--slice={s}", .{parent}));
    try out.appendSlice(arena, &.{ "-p", limit, "-p", "MemorySwapMax=0", "--" });
    return out.items;
}

pub const Watch = struct {
    io: std.Io,
    kernel: machine.Kernel = .{},
    /// Of this process. The browser is in one of its own once it has left it.
    own_cgroup: []const u8,
    main_pid: []const u8 = "",
    thread: ?std.Thread = null,
    done: std.atomic.Value(bool) = .init(false),
    /// Set when `cgroup` holds the browser's.
    entered: std.atomic.Value(bool) = .init(false),
    cgroup_buffer: [512]u8 = undefined,
    cgroup_len: usize = 0,
    highest: std.atomic.Value(u64) = .init(0),
    samples: std.atomic.Value(u32) = .init(0),
    unreadable: std.atomic.Value(u32) = .init(0),

    const period: std.Io.Duration = .fromMilliseconds(20);

    /// Called as soon as the process exists, so that its start is seen too.
    /// `self` and `main_pid` must stay where they are until `stop`.
    pub fn start(self: *Watch, main_pid: []const u8) !void {
        self.main_pid = main_pid;
        self.thread = try std.Thread.spawn(.{}, run, .{self});
    }

    pub fn stop(self: *Watch) void {
        self.done.store(true, .release);
        if (self.thread) |thread| thread.join();
        self.thread = null;
    }

    fn cgroup(self: *const Watch) []const u8 {
        return self.cgroup_buffer[0..self.cgroup_len];
    }

    fn run(self: *Watch) void {
        var arena_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        while (!self.done.load(.acquire)) {
            defer _ = arena_state.reset(.retain_capacity);
            if (self.enter(arena)) break;
            self.io.sleep(.fromMilliseconds(1), .awake) catch return;
        }
        while (!self.done.load(.acquire)) {
            defer _ = arena_state.reset(.retain_capacity);
            if (pss(arena, self.io, self.kernel, self.cgroup())) |sum| {
                _ = self.highest.fetchMax(sum, .monotonic);
                _ = self.samples.fetchAdd(1, .monotonic);
            } else |_| _ = self.unreadable.fetchAdd(1, .monotonic);
            self.io.sleep(period, .awake) catch return;
        }
    }

    fn enter(self: *Watch, arena: std.mem.Allocator) bool {
        const where = machine.cgroupOf(arena, self.io, self.kernel, self.main_pid) catch return false;
        if (std.mem.eql(u8, where, self.own_cgroup) or where.len > self.cgroup_buffer.len) return false;
        @memcpy(self.cgroup_buffer[0..where.len], where);
        self.cgroup_len = where.len;
        self.entered.store(true, .release);
        return true;
    }

    /// Fills in everything but the block, the scenario and the outcome, or says
    /// why the reading would not cover the whole browser.
    pub fn read(self: *Watch, arena: std.mem.Allocator, into: *Memory) !?[]const u8 {
        const file = struct {
            fn read(a: std.mem.Allocator, w: *Watch, name: []const u8) ![]const u8 {
                return machine.text(a, w.io, try std.fmt.allocPrint(a, "{s}/{s}", .{ w.cgroup(), name }));
            }
        }.read;
        if (!self.entered.load(.acquire)) return "the browser never got a cgroup of its own";
        const pids = try file(arena, self, "cgroup.procs");
        var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer scratch.deinit();
        if (try stray(scratch.allocator(), self.io, self.kernel, self.main_pid, self.cgroup())) |pid| {
            return try std.fmt.allocPrint(arena, "process {s} of the browser is not in its cgroup", .{pid});
        }
        const events = try file(arena, self, "memory.events");
        for ([_][]const u8{ "max ", "oom ", "oom_kill " }) |name| {
            if (try machine.number(events, name) != 0) return "the browser reached its memory limit";
        }
        if (self.unreadable.load(.monotonic) != 0) return "the memory of a process could not be read";
        const samples = self.samples.load(.monotonic);
        if (samples == 0) return "no PSS sample was taken";
        const stat = try file(arena, self, "memory.stat");
        into.peak = try std.fmt.parseInt(u64, try file(arena, self, "memory.peak"), 10);
        into.current = try std.fmt.parseInt(u64, try file(arena, self, "memory.current"), 10);
        into.anon = try machine.number(stat, "anon ");
        into.file = try machine.number(stat, "file ");
        into.shmem = try machine.number(stat, "shmem ");
        into.kernel = try machine.number(stat, "kernel ");
        into.pss_highest = self.highest.load(.monotonic);
        into.cpu_ns = try machine.number(try file(arena, self, "cpu.stat"), "usage_usec ") * std.time.ns_per_us;
        into.pss_samples = samples;
        into.processes = @intCast(std.mem.count(u8, pids, "\n") + 1);
        return null;
    }
};

/// Sum over the processes in a cgroup. One that has ended counts nothing; one
/// that cannot be read makes the sum an error.
pub fn pss(arena: std.mem.Allocator, io: std.Io, kernel: machine.Kernel, cgroup: []const u8) !u64 {
    var sum: u64 = 0;
    const listed = machine.text(arena, io, try std.fmt.allocPrint(arena, "{s}/cgroup.procs", .{cgroup})) catch |err| switch (err) {
        error.EmptySystemFile => return 0,
        else => |e| return e,
    };
    var pids = std.mem.tokenizeScalar(u8, listed, '\n');
    next: while (pids.next()) |pid| {
        const path = try std.fmt.allocPrint(arena, "{s}/{s}/smaps_rollup", .{ kernel.processes, pid });
        var failure: anyerror = undefined;
        for (0..machine.attempts) |_| {
            const rollup = machine.text(arena, io, path) catch |err| {
                if (try machine.hasEnded(arena, io, kernel, pid)) continue :next;
                failure = err;
                try io.sleep(machine.between_attempts, .awake);
                continue;
            };
            sum += try machine.number(rollup, "Pss:") * 1024;
            break;
        } else return failure;
    }
    return sum;
}

/// A process of the browser that is in another cgroup. Fails when that cannot
/// be told for one that still runs.
pub fn stray(arena: std.mem.Allocator, io: std.Io, kernel: machine.Kernel, main_pid: []const u8, cgroup: []const u8) !?[]const u8 {
    const pids = try machine.family(arena, io, kernel, main_pid);
    if (pids.len == 0) return error.BrowserGone;
    for (pids) |pid| {
        const where = machine.cgroupOf(arena, io, kernel, pid) catch |err| {
            if (try machine.hasEnded(arena, io, kernel, pid)) continue;
            return err;
        };
        if (!std.mem.eql(u8, where, cgroup)) return pid;
    }
    return null;
}
