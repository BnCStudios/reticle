//! Runs every authored page through the pinned Chrome and the v2 engine and
//! writes one scoreboard.

const std = @import("std");
const paired = @import("paired");
const launch = @import("launch.zig");

const Session = paired.session.Session;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;

    var chrome_path: ?[]const u8 = null;
    var zig_path: ?[]const u8 = null;
    var out_path: ?[]const u8 = null;
    var altered: ?[]const u8 = null;
    var args = try init.minimal.args.iterateAllocator(arena);
    _ = args.next();
    while (args.next()) |arg| {
        const target = if (std.mem.eql(u8, arg, "--chrome"))
            &chrome_path
        else if (std.mem.eql(u8, arg, "--zig"))
            &zig_path
        else if (std.mem.eql(u8, arg, "--out"))
            &out_path
        else if (std.mem.eql(u8, arg, "--alter-zig"))
            &altered
        else
            std.process.fatal("unknown argument: {s}", .{arg});
        target.* = args.next() orelse std.process.fatal("{s} needs a value", .{arg});
    }
    const out = out_path orelse std.process.fatal("--out is required", .{});
    const chrome = chrome_path orelse std.process.fatal("--chrome is required", .{});
    const zig = zig_path orelse std.process.fatal("--zig is required", .{});
    if (altered) |id| if (paired.pages.find(id) == null) std.process.fatal("no page named {s}", .{id});

    // Everything temporary lives next to the report and is removed afterwards.
    var random: [8]u8 = undefined;
    io.random(&random);
    const scratch = try std.fmt.allocPrint(arena, "{s}.{s}.tmp", .{ out, &std.fmt.bytesToHex(random, .lower) });
    try std.Io.Dir.cwd().createDirPath(io, scratch);
    defer removeTree(io, scratch);

    var runner: Runner = .{
        .arena = arena,
        .io = io,
        .scratch = scratch,
        .chrome = .{ .name = "chrome", .exe = chrome },
        .zig = .{ .name = "zig", .exe = zig },
    };
    defer runner.chrome.stop();
    defer runner.zig.stop();
    return runner.run(out, altered) catch |err| switch (err) {
        error.WrongChromeVersion => {
            std.debug.print("refusing {s}: only Chrome for Testing {s} is accepted\n", .{ runner.chrome.product, paired.chrome.pinned_version });
            return 1;
        },
        else => |e| return e,
    };
}

fn removeTree(io: std.Io, path: []const u8) void {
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

pub const Browser = struct {
    name: []const u8,
    exe: []const u8,
    product: []const u8 = "",
    optimize: ?[]const u8 = null,
    flags: []const []const u8 = &.{},
    process: ?*launch.Process = null,
    session: ?Session = null,
    launches: usize = 0,
    /// Set when it could not be started; it is not tried again.
    problem: ?[]const u8 = null,

    fn stop(self: *Browser) void {
        if (self.session) |*s| {
            // Chrome keeps running after its pipe closes unless told to exit.
            s.session_id = null;
            _ = s.send("Browser.close", paired.session.NoParams{}) catch {};
        }
        if (self.process) |p| p.stop();
        self.forget();
    }

    /// For a browser that broke the protocol or stopped answering.
    fn abandon(self: *Browser) void {
        if (self.process) |p| p.kill();
        self.forget();
    }

    fn forget(self: *Browser) void {
        self.process = null;
        self.session = null;
    }
};

pub const Runner = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    scratch: []const u8,
    chrome: Browser,
    zig: Browser,

    fn run(self: *Runner, out: []const u8, altered: ?[]const u8) !u8 {
        const report = try self.compare(altered);
        var json: std.Io.Writer.Allocating = .init(self.arena);
        try report.write(&json.writer);
        try std.Io.Dir.cwd().writeFile(self.io, .{ .sub_path = out, .data = json.written() });
        try self.printSummary(report);
        return if (report.failure() == null) 0 else 1;
    }

    pub fn compare(self: *Runner, altered: ?[]const u8) !paired.report.Report {
        const arena = self.arena;
        const load_before = try self.systemText("/proc/loadavg");
        const chrome_sha = try self.hashFile(self.chrome.exe);
        const zig_sha = try self.hashFile(self.zig.exe);

        var records: std.ArrayList(paired.report.SliceRecord) = .empty;
        for (&paired.pages.all) |*page| {
            const is_altered = altered != null and std.mem.eql(u8, altered.?, page.id);
            const zig_html = if (is_altered) try paired.pages.alter(arena, page.html) else page.html;
            const chrome = try self.visit(&self.chrome, page, page.html);
            const zig = try self.visit(&self.zig, page, zig_html);
            for (std.enums.values(paired.judge.Slice)) |slice| {
                const c = chrome.samples.get(slice);
                const z = zig.samples.get(slice);
                const verdict = try paired.judge.judge(arena, c.evidence, z.evidence);
                try records.append(arena, .{
                    .page = page.id,
                    .slice = slice,
                    .status = verdict.status,
                    .detail = verdict.detail,
                    .chrome_evidence = c.evidence.sha256(),
                    .zig_evidence = z.evidence.sha256(),
                    .chrome_ns = c.ns,
                    .zig_ns = z.ns,
                });
            }
        }

        const uts = std.posix.uname();
        const cpu = try self.cpuFacts();
        return .{
            .chrome = .{ .product = self.chrome.product, .sha256 = chrome_sha, .flags = self.chrome.flags },
            .zig = .{ .product = self.zig.product, .sha256 = zig_sha, .flags = self.zig.flags, .optimize = self.zig.optimize },
            .machine = .{
                .host = std.mem.sliceTo(&uts.nodename, 0),
                .os = try std.fmt.allocPrint(arena, "{s} {s}", .{ std.mem.sliceTo(&uts.sysname, 0), std.mem.sliceTo(&uts.release, 0) }),
                .arch = std.mem.sliceTo(&uts.machine, 0),
                .cpu = cpu.model,
                .logical_cpus = cpu.count,
                .load_before = load_before,
                .load_after = try self.systemText("/proc/loadavg"),
            },
            .viewport = paired.pages.viewport,
            .altered_zig_page = altered,
            .chrome_problem = self.chrome.problem,
            .zig_problem = self.zig.problem,
            .records = records.items,
        };
    }

    fn printSummary(self: *Runner, report: paired.report.Report) !void {
        var buf: [4096]u8 = undefined;
        var stdout = std.Io.File.stdout().writerStreaming(self.io, &buf);
        const w = &stdout.interface;
        for (report.records) |r| {
            if (r.status != .equal) try w.print("{t} {s}/{t}: {s}\n", .{ r.status, r.page, r.slice, r.detail });
        }
        for ([_]?paired.judge.Slice{ .dom, .style, .box, .pixels, null }) |slice| {
            const c: paired.report.Counts = .of(report.records, slice);
            try w.print("{s}: equal={d} different={d} unsupported={d} error={d}\n", .{
                if (slice) |s| @tagName(s) else "all", c.equal, c.different, c.unsupported, c.@"error",
            });
        }
        if (report.failure()) |reason| try w.print("failed: {s}\n", .{reason});
        try w.print("zig_evidence_sha256={s}\n", .{&report.evidenceHash(.zig)});
        try w.print("correctness_sha256={s}\n", .{if (report.correctnessHash()) |*hash| hash else "none (incomplete run, not comparable)"});
        try w.flush();
    }

    fn visit(self: *Runner, browser: *Browser, page: *const paired.pages.Page, html: []const u8) !paired.collect.Outcome {
        if (browser.session == null) {
            if (browser.problem) |problem| return paired.collect.unavailable(problem);
            const stderr_path = try std.fmt.allocPrint(self.arena, "{s}/{s}-{d}.stderr", .{ self.scratch, browser.name, browser.launches });
            self.start(browser, stderr_path) catch |err| switch (err) {
                error.OutOfMemory, error.WrongChromeVersion => |e| return e,
                else => {
                    browser.abandon();
                    // The launch error matters more than a problem reading its log.
                    const stderr = std.Io.Dir.cwd().readFileAlloc(self.io, stderr_path, self.arena, .limited(1 << 20)) catch |read_err| switch (read_err) {
                        error.OutOfMemory => |e| return e,
                        else => try std.fmt.allocPrint(self.arena, "(stderr unreadable: {t})", .{read_err}),
                    };
                    if (browser == &self.chrome) {
                        const restricted: ?[]const u8 = self.systemText("/proc/sys/kernel/apparmor_restrict_unprivileged_userns") catch null;
                        browser.problem = try paired.chrome.explainLaunchFailure(self.arena, stderr, restricted, @errorName(err));
                    } else {
                        const text = std.mem.trim(u8, stderr, " \n");
                        browser.problem = try std.fmt.allocPrint(self.arena, "the Zig engine did not start ({t}): {s}", .{ err, text[text.len -| 400..] });
                    }
                    return paired.collect.unavailable(browser.problem.?);
                },
            };
        }
        const outcome = try paired.collect.collect(self.arena, self.io, &browser.session.?, page, html);
        if (outcome.lost) browser.abandon();
        return outcome;
    }

    fn start(self: *Runner, browser: *Browser, stderr_path: []const u8) !void {
        const arena = self.arena;
        browser.launches += 1;
        const is_chrome = browser == &self.chrome;
        var flags = browser.flags;
        if (is_chrome) {
            browser.flags = &paired.chrome.flags;
            const profile = try std.fmt.allocPrint(arena, "--user-data-dir={s}/profile-{d}", .{ self.scratch, browser.launches });
            flags = try std.mem.concat(arena, []const u8, &.{ browser.flags, &.{profile} });
            browser.flags = flags;
        }

        const stderr = try std.Io.Dir.cwd().createFile(self.io, stderr_path, .{});
        defer stderr.close(self.io);
        browser.process = try launch.Process.start(arena, self.io, browser.exe, flags, stderr);
        browser.session = .init(arena, browser.process.?.link());
        const s = &browser.session.?;

        const version = try expect(try s.call("Browser.getVersion", paired.session.NoParams{}));
        browser.product = paired.session.stringAt(version, &.{"product"}) orelse return error.BadReply;
        browser.optimize = paired.session.stringAt(version, &.{"optimizeMode"});
        if (is_chrome) {
            try paired.chrome.requirePinned(browser.product);
            const target = try expect(try s.call("Target.createTarget", .{ .url = "about:blank" }));
            const target_id = paired.session.stringAt(target, &.{"targetId"}) orelse return error.BadReply;
            const attached = try expect(try s.call("Target.attachToTarget", .{ .targetId = target_id, .flatten = true }));
            s.session_id = paired.session.stringAt(attached, &.{"sessionId"}) orelse return error.BadReply;
            // Chrome omits whitespace-only text nodes unless asked for them.
            _ = try expect(try s.call("DOM.enable", .{ .includeWhitespace = "all" }));
        }
        _ = try expect(try s.call("Page.enable", paired.session.NoParams{}));
        _ = try expect(try s.call("Emulation.setDeviceMetricsOverride", .{
            .width = paired.pages.viewport[0],
            .height = paired.pages.viewport[1],
            .deviceScaleFactor = 1,
            .mobile = false,
        }));
    }

    fn expect(reply: paired.session.Reply) !std.json.Value {
        return switch (reply) {
            .result => |value| value,
            .failure => error.SetupRefused,
        };
    }

    fn systemText(self: *Runner, path: []const u8) ![]const u8 {
        // Kernel files report a size of zero, so read until the end instead.
        const file = try std.Io.Dir.cwd().openFile(self.io, path, .{});
        defer file.close(self.io);
        var text: std.ArrayList(u8) = .empty;
        var buf: [4096]u8 = undefined;
        while (true) {
            const n = file.readStreaming(self.io, &.{&buf}) catch |err| switch (err) {
                error.EndOfStream => break,
                else => |e| return e,
            };
            try text.appendSlice(self.arena, buf[0..n]);
        }
        const trimmed = std.mem.trim(u8, text.items, " \n");
        return if (trimmed.len > 0) trimmed else error.EmptySystemFile;
    }

    fn cpuFacts(self: *Runner) !struct { model: []const u8, count: usize } {
        const text = try self.systemText("/proc/cpuinfo");
        var model: []const u8 = "unknown";
        var count: usize = 0;
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |line| {
            const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
            const name = std.mem.trim(u8, line[0..colon], " \t");
            if (std.mem.eql(u8, name, "processor")) count += 1;
            if (std.mem.eql(u8, name, "model name")) model = std.mem.trim(u8, line[colon + 1 ..], " \t");
        }
        if (count == 0) return error.NoCpuFacts;
        return .{ .model = model, .count = count };
    }

    fn hashFile(self: *Runner, path: []const u8) ![64]u8 {
        const file = try std.Io.Dir.cwd().openFile(self.io, path, .{});
        defer file.close(self.io);
        var hasher: std.crypto.hash.sha2.Sha256 = .init(.{});
        const buf = try self.arena.alloc(u8, 1 << 20);
        while (true) {
            const n = file.readStreaming(self.io, &.{buf}) catch |err| switch (err) {
                error.EndOfStream => break,
                else => |e| return e,
            };
            hasher.update(buf[0..n]);
        }
        return std.fmt.bytesToHex(hasher.finalResult(), .lower);
    }
};
