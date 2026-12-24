//! Times both browsers on the pages that were just shown to be equal.

const std = @import("std");
const paired = @import("paired");
const launch = @import("launch.zig");
const machine = @import("machine.zig");
const memory = @import("memory.zig");
const setup = @import("setup.zig");

const Collector = paired.collect.Collector;
const Plan = paired.benchmark.plan.Plan;
const report = paired.benchmark.report;
const Side = paired.report.Side;
const Timestamp = std.Io.Timestamp;

/// Notes when the first byte of a visit left and when the last one came.
/// Everything the driver does with a reply afterwards is outside of the time.
pub const Stopwatch = struct {
    io: std.Io,
    inner: paired.session.Link,
    first_send: ?Timestamp = null,
    last_receive: ?Timestamp = null,

    pub fn link(self: *Stopwatch) paired.session.Link {
        return .{ .ctx = self, .sendFn = send, .recvFn = recv };
    }

    fn send(ctx: *anyopaque, bytes: []const u8) anyerror!void {
        const self: *Stopwatch = @ptrCast(@alignCast(ctx));
        if (self.first_send == null) self.first_send = .now(self.io, .awake);
        return self.inner.sendFn(self.inner.ctx, bytes);
    }

    fn recv(ctx: *anyopaque, buf: []u8) anyerror!usize {
        const self: *Stopwatch = @ptrCast(@alignCast(ctx));
        const n = try self.inner.recvFn(self.inner.ctx, buf);
        self.last_receive = .now(self.io, .awake);
        return n;
    }
};

/// What a page ends on in one browser, by the comparison made before.
const Expected = std.enums.EnumMap(paired.judge.Slice, [64]u8);

const Open = struct {
    side: Side,
    process: *launch.Process,
    watch: Stopwatch,
    session: paired.session.Session,
    /// One holds the current visit, the other one the visit before.
    arenas: [2]std.heap.ArenaAllocator,
    current: u1 = 0,
    started: Timestamp,
    ready: Timestamp = undefined,
    profile: []const u8,
    /// Set when it stopped answering.
    lost: ?[]const u8 = null,

    fn arena(self: *Open) std.mem.Allocator {
        return self.arenas[self.current].allocator();
    }

    /// Frees what the visit before the last one read.
    fn turnOver(self: *Open, site: *paired.site.Site) !void {
        const next = self.current ^ 1;
        _ = self.arenas[next].reset(.retain_capacity);
        try self.session.moveTo(self.arenas[next].allocator());
        self.current = next;
        site.arena = self.arena();
    }
};

const Timed = struct {
    outcome: report.Outcome,
    detail: []const u8 = "",
    start: Timestamp = undefined,
    first: ?Timestamp = null,
    last: Timestamp = undefined,
    retries: u32 = 0,
};

pub const Bench = struct {
    /// Keeps everything the report needs.
    arena: std.mem.Allocator,
    gpa: std.mem.Allocator,
    io: std.Io,
    scratch: []const u8,
    exes: std.enums.EnumArray(Side, launch.Executable),
    plan: Plan,
    site: paired.site.Site,
    /// In the order of `plan.pages`.
    expected: []const std.enums.EnumArray(Side, Expected),
    altered: ?[]const u8 = null,
    /// How long to wait in all for the machine to be quiet.
    patience: std.Io.Duration = .fromSeconds(0),
    /// Measure although it is not, which the report then says.
    busy_allowed: bool = false,
    /// How long a browser may take to end before the next one starts.
    end_limit: std.Io.Duration = .fromSeconds(10),
    /// A browser may still be running, so nothing more can be timed.
    unended: bool = false,
    /// What the machine says about itself; tests say something else.
    look: *const fn (std.mem.Allocator, std.Io) anyerror!machine.Reading = machine.Reading.take,
    launches: usize = 0,
    activity: std.ArrayList(report.Activity) = .empty,
    rounds: std.ArrayList(report.Round) = .empty,
    readings: std.ArrayList(report.Memory) = .empty,

    /// How long a wrong picture may still become the right one.
    const settle_limit: std.Io.Duration = .fromSeconds(1);

    pub fn expect(arena: std.mem.Allocator, pages: []const paired.benchmark.plan.Page, records: []const paired.report.SliceRecord) ![]const std.enums.EnumArray(Side, Expected) {
        const out = try arena.alloc(std.enums.EnumArray(Side, Expected), pages.len);
        for (out, pages) |*sides, page| {
            sides.* = .initFill(.{});
            for (records) |r| {
                if (!std.mem.eql(u8, r.page, page.page)) continue;
                sides.getPtr(.chrome).put(r.slice, r.chrome_evidence orelse return error.NoEvidence);
                sides.getPtr(.zig).put(r.slice, r.zig_evidence orelse return error.NoEvidence);
            }
        }
        return out;
    }

    pub fn run(self: *Bench) !void {
        try self.cold();
        try self.warm();
        try self.measureMemory();
        if (self.unended) return error.BrowserStillRunning;
    }

    fn cold(self: *Bench) !void {
        var starts: std.ArrayList(usize) = .empty;
        for (self.plan.pages, 0..) |page, i| if (page.kind == .static) try starts.append(self.arena, i);
        for (0..self.plan.cold_rounds / 2) |group| {
            if (starts.items.len == 0) return;
            const before = try self.whenQuiet();
            const order = try self.plan.order(self.arena, starts.items.len, group, null);
            for (order, 0..) |chosen, at| for (0..4) |i| {
                const block = (group * starts.items.len + at) * 4 + i;
                const page = starts.items[chosen];
                const browser = self.open(paired.benchmark.plan.turn(block).engine, null) catch |err| {
                    try self.keep(.cold, block, page, 0, .{ .outcome = .@"error", .detail = try self.why(err) });
                    continue;
                };
                defer self.close(browser);
                var timed = self.coldRound(browser, page) catch |err| Timed{ .outcome = .@"error", .detail = try self.why(err) };
                timed.start = browser.started;
                timed.first = browser.ready;
                try self.keep(.cold, block, page, 0, timed);
            };
            const first = group * starts.items.len * 4;
            try self.finished(before, .cold, first, first + starts.items.len * 4 - 1);
        }
    }

    fn coldRound(self: *Bench, browser: *Open, page: usize) !Timed {
        try setup.attach(&browser.session, browser.side);
        try setup.size(&browser.session);
        return self.visit(browser, page);
    }

    fn warm(self: *Bench) !void {
        for (0..self.plan.warm_blocks) |block| {
            const before = try self.whenQuiet();
            const started = self.openForAll(paired.benchmark.plan.turn(block).engine, null);
            defer if (started) |browser| self.close(browser) else |_| {};
            var previous: ?usize = null;
            for (0..self.plan.warmup_rounds + self.plan.warm_rounds) |round| {
                const order = try self.plan.order(self.arena, self.plan.pages.len, report.warmStream(block, round), previous);
                previous = order[order.len - 1];
                for (order) |page| try self.keep(.warm, block, page, round, if (started) |browser|
                    try self.visit(browser, page)
                else |err|
                    .{ .outcome = .@"error", .detail = try self.why(err) });
            }
            try self.finished(before, .warm, block, block);
        }
    }

    fn measureMemory(self: *Bench) !void {
        for (0..self.plan.memory_runs * 2) |block| {
            const first = self.readings.items.len;
            for (std.enums.values(report.Scenario)) |scenario| {
                try self.readings.append(self.arena, .{ .block = @intCast(block), .scenario = scenario, .outcome = .@"error" });
            }
            const readings = self.readings.items[first..];
            self.memoryRun(paired.benchmark.plan.turn(block).engine, readings) catch |err| {
                const reason = try self.why(err);
                for (readings) |*reading| {
                    if (reading.outcome == .@"error" and reading.detail.len == 0) reading.detail = reason;
                }
            };
            std.debug.print("memory run {d} of {d}\n", .{ block + 1, self.plan.memory_runs * 2 });
        }
    }

    fn memoryRun(self: *Bench, side: Side, readings: []report.Memory) !void {
        var watch: memory.Watch = .{ .io = self.io, .own_cgroup = try machine.cgroupOf(self.arena, self.io, .{}, "self") };
        defer watch.stop();
        const browser = try self.openForAll(side, &watch);
        defer self.close(browser);
        defer watch.stop();
        for (readings) |*reading| {
            if (reading.scenario == .ready_idle) try self.io.sleep(.fromSeconds(1), .awake);
            const bad: ?Timed = for (try self.plan.memoryVisits(self.arena, reading.scenario)) |page| {
                const timed = try self.visit(browser, page);
                if (timed.outcome != .exact) break timed;
            } else null;
            if (bad) |timed| {
                for (readings) |*rest| if (@backingInt(rest.scenario) >= @backingInt(reading.scenario)) {
                    rest.outcome = timed.outcome;
                    rest.detail = timed.detail;
                };
                return;
            }
            if (try watch.read(self.arena, reading)) |reason| reading.detail = reason else reading.outcome = .exact;
        }
    }

    fn openForAll(self: *Bench, side: Side, watch: ?*memory.Watch) !*Open {
        const browser = try self.open(side, watch);
        errdefer self.close(browser);
        try setup.attach(&browser.session, side);
        self.site.arena = browser.arena();
        try setup.serve(&browser.session, side, &self.site);
        try setup.size(&browser.session);
        return browser;
    }

    /// Starts a browser with a new profile and waits for its first reply. With a
    /// `watch` it gets a cgroup of its own.
    pub fn open(self: *Bench, side: Side, watch: ?*memory.Watch) !*Open {
        if (self.unended) return error.BrowserStillRunning;
        const prefix: []const []const u8 = if (watch) |w|
            try memory.scope(self.arena, w.own_cgroup, try std.fmt.allocPrint(self.arena, "{s}-{d}", .{ std.fs.path.basename(self.scratch), self.launches }))
        else
            &.{};
        self.launches += 1;
        const base = try std.fmt.allocPrint(self.arena, "{s}/{t}-{d}", .{ self.scratch, side, self.launches });
        const profile = try std.fmt.allocPrint(self.arena, "--user-data-dir={s}", .{base});
        const flags: []const []const u8 = switch (side) {
            .chrome => try std.mem.concat(self.arena, []const u8, &.{ &paired.chrome.flags, &.{profile} }),
            .zig => &.{},
        };
        const stderr = try std.Io.Dir.cwd().createFile(self.io, try std.mem.concat(self.arena, u8, &.{ base, ".stderr" }), .{});
        defer stderr.close(self.io);

        const browser = try self.arena.create(Open);
        const started: Timestamp = .now(self.io, .awake);
        const process: *launch.Process = try .startUnder(self.arena, self.io, prefix, self.exes.get(side).path, flags, stderr);
        browser.* = .{
            .side = side,
            .process = process,
            .watch = .{ .io = self.io, .inner = process.link() },
            .session = undefined,
            .arenas = @splat(.init(self.gpa)),
            .started = started,
            .profile = base,
        };
        browser.session = .init(browser.arena(), browser.watch.link());
        errdefer self.close(browser);
        if (watch) |w| try w.start(try std.fmt.allocPrint(self.arena, "{d}", .{process.child.id.?}));
        const version = try setup.version(&browser.session);
        browser.ready = browser.watch.last_receive.?;
        if (side == .chrome) try paired.chrome.requirePinned(version.product);
        return browser;
    }

    pub fn close(self: *Bench, browser: *Open) void {
        // Chrome would first write its profile to the disk, which nobody needs
        // and which can take many seconds. Its helpers end after it, and the
        // next browser must not run beside them.
        if (browser.side == .chrome or browser.lost != null) self.end(browser) catch |err| {
            std.debug.print("a browser may not have ended: {t}\n", .{err});
            self.unended = true;
        } else browser.process.stop();
        machine.removeTree(self.io, browser.profile);
        for (&browser.arenas) |*arena| arena.deinit();
    }

    fn end(self: *Bench, browser: *Open) !void {
        // Given back at once: a driver that grows would make every start after
        // this one slower.
        var scratch: std.heap.ArenaAllocator = .init(self.gpa);
        defer scratch.deinit();
        const main_pid = try std.fmt.allocPrint(scratch.allocator(), "{d}", .{browser.process.child.id.?});
        const pids = machine.family(scratch.allocator(), self.io, .{}, main_pid);
        browser.process.kill();
        try machine.awaitEnd(self.gpa, self.io, .{}, try pids, self.end_limit);
    }

    fn visit(self: *Bench, browser: *Open, page: usize) !Timed {
        if (browser.lost) |reason| return .{ .outcome = .@"error", .detail = reason };
        try browser.turnOver(&self.site);
        var c: Collector = .{ .arena = browser.arena(), .io = self.io, .s = &browser.session };
        const id = self.plan.pages[page].page;
        const expected = self.expected[page].get(browser.side);
        const timed = switch (self.plan.pages[page].kind) {
            .static => self.static(&c, browser, id, expected),
            .interaction => self.interaction(&c, browser, id, expected),
        } catch |err| {
            const detail = switch (try c.explain(err)) {
                .failed, .unsupported => |text| try self.arena.dupe(u8, text),
                else => unreachable,
            };
            if (c.lost) browser.lost = detail;
            return .{ .outcome = .@"error", .detail = detail };
        };
        return timed;
    }

    fn static(self: *Bench, c: *Collector, browser: *Open, id: []const u8, expected: Expected) !Timed {
        const page = paired.pages.find(id).?;
        const altered = browser.side == .zig and self.altered != null and std.mem.eql(u8, self.altered.?, id);
        const html = if (altered) try paired.pages.alter(c.arena, page.html) else page.html;
        const tree = try c.call("Page.getFrameTree", paired.session.NoParams{});
        const frame_id = paired.session.stringAt(tree, &.{ "frameTree", "frame", "id" }) orelse return error.BadReply;

        browser.watch.first_send = null;
        _ = try c.call("Page.setDocumentContent", .{ .frameId = frame_id, .html = html });
        var timed: Timed = .{ .outcome = .exact, .start = browser.watch.first_send.? };
        try self.provePixels(c, browser, expected, &timed);
        return timed;
    }

    fn interaction(self: *Bench, c: *Collector, browser: *Open, id: []const u8, expected: Expected) !Timed {
        const item = paired.interactions.find(id).?;
        var v: paired.interact.Visit = .{
            .c = c.*,
            .item = item,
            .pace = if (browser.side == .chrome) .{ .asynchronous = .fromSeconds(10) } else .synchronous,
        };
        defer c.* = v.c;
        try v.open();
        // A person sees the page before touching it, so both have painted it.
        _ = try v.c.call("Page.captureScreenshot", .{ .format = "png" });

        const question = try stateQuestion(c.arena, item.form);
        browser.watch.first_send = null;
        for (item.steps) |step| try v.send(step);
        var timed: Timed = .{ .outcome = .exact, .start = browser.watch.first_send.? };
        while (true) {
            const answer = try v.c.evaluate(question);
            timed.first = browser.watch.last_receive.?;
            const wrong = wrongSlice(answer, item.form, expected) orelse break;
            if (v.c.since(timed.start) > settle_limit.toNanoseconds()) {
                return .{ .outcome = .wrong, .detail = try std.fmt.allocPrint(self.arena, "{t} is not what it was in the comparison", .{wrong}), .retries = timed.retries };
            }
            timed.retries += 1;
        }
        try self.provePixels(&v.c, browser, expected, &timed);
        return timed;
    }

    fn provePixels(self: *Bench, c: *Collector, browser: *Open, expected: Expected, timed: *Timed) !void {
        _ = self;
        while (true) {
            const result = try c.call("Page.captureScreenshot", .{ .format = "png" });
            timed.last = browser.watch.last_receive.?;
            const seen = (try paired.collect.screenshot(c.arena, result)).sha256().?;
            if (std.mem.eql(u8, &seen, &expected.get(.pixels).?)) return;
            if (c.since(timed.start) > settle_limit.toNanoseconds()) {
                timed.outcome = .wrong;
                timed.detail = "pixels are not what they were in the comparison";
                return;
            }
            timed.retries += 1;
        }
    }

    fn keep(self: *Bench, section: paired.benchmark.plan.Section, block: usize, page: usize, round: usize, timed: Timed) !void {
        const exact = timed.outcome == .exact;
        try self.rounds.append(self.arena, .{
            .section = section,
            .block = @intCast(block),
            .page = self.plan.pages[page].page,
            .round = @intCast(round),
            .outcome = timed.outcome,
            .detail = timed.detail,
            .first_ns = if (!exact) null else if (timed.first) |first| between(timed.start, first) else null,
            .last_ns = if (exact) between(timed.start, timed.last) else null,
            .retries = timed.retries,
        });
    }

    fn why(self: *Bench, err: anyerror) ![]const u8 {
        // Another block would be timed beside the browser that is still there.
        if (err == error.OutOfMemory or err == error.BrowserStillRunning) return err;
        return std.fmt.allocPrint(self.arena, "the browser could not be used: {t}", .{err});
    }

    /// Waits for others to finish, but never makes them. The first look always
    /// takes its second; only what comes after it uses up the patience.
    pub fn whenQuiet(self: *Bench) !machine.Reading {
        const look_ns = std.time.ns_per_s;
        const between_looks_ns = 4 * std.time.ns_per_s;
        const patience = self.patience.toNanoseconds();
        var before = try self.look(self.gpa, self.io);
        try self.io.sleep(.fromNanoseconds(look_ns), .awake);
        const start: Timestamp = .now(self.io, .awake);
        while (true) {
            const after = try self.look(self.gpa, self.io);
            const left = patience - start.untilNow(self.io, .awake).toNanoseconds();
            self.patience = .fromNanoseconds(@max(0, left));
            if (after.since(before, .warm, 0, 0).isQuiet()) return after;
            // A shorter look would see too little to tell.
            if (left < look_ns) return if (self.busy_allowed) after else error.MachineBusy;
            try self.io.sleep(.fromNanoseconds(@min(between_looks_ns, left - look_ns)), .awake);
            before = try self.look(self.gpa, self.io);
            try self.io.sleep(.fromNanoseconds(look_ns), .awake);
        }
    }

    fn finished(self: *Bench, before: machine.Reading, section: paired.benchmark.plan.Section, first: usize, last: usize) !void {
        const after = try self.look(self.gpa, self.io);
        const activity = after.since(before, section, first, last);
        try self.activity.append(self.arena, activity);
        std.debug.print("{t} blocks {d}-{d} of {d}: {d:.1} s, others used {d:.2} CPUs, {d:.1}% waiting, {d:.1}% for the disk{s}\n", .{
            section,                                                       first,
            last,                                                          self.plan.blocks(section),
            @as(f64, @floatFromInt(activity.wall_ns)) / std.time.ns_per_s, activity.foreign_cores,
            activity.pressure * 100,                                       activity.io_pressure * 100,
            if (activity.isQuiet()) "" else ", NOT QUIET",
        });
    }
};

fn between(start: Timestamp, end: Timestamp) u64 {
    return @intCast(@max(0, start.durationTo(end).toNanoseconds()));
}

/// Cannot occur in the log, which holds text of the authored pages.
const separator = '\x01';
const state_slices = [_]paired.judge.Slice{ .events, .focus, .url, .form };

/// Asks for everything but the pixels at once.
fn stateQuestion(arena: std.mem.Allocator, form: bool) ![]const u8 {
    return std.mem.concat(arena, u8, &.{
        "[",                                                      paired.collect.events_expression, ",", paired.collect.focus_expression, ", location.href",
        if (form) ", " ++ paired.collect.form_expression else "", "].join(\"\\u0001\")",
    });
}

fn wrongSlice(answer: []const u8, form: bool, expected: Expected) ?paired.judge.Slice {
    var parts = std.mem.splitScalar(u8, answer, separator);
    for (state_slices[0 .. state_slices.len - @intFromBool(!form)]) |slice| {
        const text = parts.next() orelse return slice;
        const evidence: paired.judge.Evidence = switch (slice) {
            .events => .{ .events = text },
            .focus => .{ .focus = text },
            .url => .{ .url = text },
            .form => .{ .form = text },
            else => unreachable,
        };
        if (!std.mem.eql(u8, &evidence.sha256().?, &(expected.get(slice) orelse return slice))) return slice;
    }
    return if (parts.next() == null) null else .events;
}
