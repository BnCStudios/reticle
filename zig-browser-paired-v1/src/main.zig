//! Runs every authored page through the pinned Chrome and the v2 engine and
//! writes one scoreboard. The v2 engine also repeats the interactions as its
//! own agent, and a build of the styled runtime (v4 line) can be added for the
//! static pages; both go into members of their own.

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
    var styled_path: ?[]const u8 = null;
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
        else if (std.mem.eql(u8, arg, "--styled"))
            &styled_path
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
        .styled = styled_path,
    };
    defer runner.chrome.stop();
    defer runner.zig.stop();
    return runner.run(out, altered) catch |err| switch (err) {
        error.WrongChromeVersion => {
            std.debug.print("refusing {s}: only Chrome for Testing {s} is accepted\n", .{ runner.chrome.product, paired.chrome.pinned_version });
            return 1;
        },
        error.WrongChromeExecutable => {
            std.debug.print("refusing {s}: its SHA-256 is {s}, not the {s} of Chrome for Testing {s}\n", .{
                chrome, &runner.chrome.sha256.?, runner.chrome_sha256, paired.chrome.pinned_version,
            });
            return 1;
        },
        // `start` has said which file and why.
        error.ChromeUnreadable => return 1,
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
    /// Of the file that was last opened to be started; only kept for Chrome.
    sha256: ?[64]u8 = null,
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
    /// Only a file with this hash is started as Chrome.
    chrome_sha256: []const u8 = paired.chrome.executable_sha256,
    /// Executable of the styled runtime, when it takes part.
    styled: ?[]const u8 = null,
    site: ?paired.site.Site = null,

    fn run(self: *Runner, out: []const u8, altered: ?[]const u8) !u8 {
        const report = try self.compare(altered);
        var json: std.Io.Writer.Allocating = .init(self.arena);
        try report.write(&json.writer);
        try std.Io.Dir.cwd().writeFile(self.io, .{ .sub_path = out, .data = json.written() });
        try self.printSummary(report);
        return if (report.succeeded()) 0 else 1;
    }

    pub fn compare(self: *Runner, altered: ?[]const u8) !paired.report.Report {
        const arena = self.arena;
        const load_before = try self.systemText("/proc/loadavg");
        const zig_sha = try self.hashFile(self.zig.exe);

        self.site = .{ .arena = arena, .documents = try paired.interactions.documents(arena) };

        var records: std.ArrayList(paired.report.SliceRecord) = .empty;
        var chrome_static: std.ArrayList(paired.collect.Outcome) = .empty;
        for (&paired.pages.all) |*page| {
            const is_altered = altered != null and std.mem.eql(u8, altered.?, page.id);
            const zig_html = if (is_altered) try paired.pages.alter(arena, page.html) else page.html;
            const chrome = try self.visit(&self.chrome, .{ .static = .{ .page = page, .html = page.html } });
            const zig = try self.visit(&self.zig, .{ .static = .{ .page = page, .html = zig_html } });
            try chrome_static.append(arena, chrome);
            try record(arena, &records, page.id, &paired.judge.static_slices, chrome, zig, null);
        }
        // A pass of its own: right after a visit to the same page, Chrome could
        // restore what the input did there.
        var idle: [paired.interactions.all.len][2]paired.collect.Outcome = undefined;
        for (&paired.interactions.all, &idle) |*item, *outcomes| {
            outcomes.* = .{ try self.visit(&self.chrome, .{ .idle = item }), try self.visit(&self.zig, .{ .idle = item }) };
        }
        for (&paired.interactions.all, idle) |*item, outcomes| {
            const chrome = try self.visit(&self.chrome, .{ .interaction = item });
            const zig = try self.visit(&self.zig, .{ .interaction = item });
            try record(arena, &records, item.id, item.slices(), chrome, zig, outcomes);
        }

        // The other comparisons use the engine again. What happens to it there
        // must not change the comparison with Chrome, which is finished.
        const chrome_side = self.chrome;
        const zig_side = self.zig;

        var comparisons: std.ArrayList(paired.report.Comparison) = .empty;
        try comparisons.append(arena, try self.compareActors(&idle));
        if (self.styled) |exe| try comparisons.append(arena, try self.compareStyled(exe, chrome_static.items));

        const uts = std.posix.uname();
        const cpu = try self.cpuFacts();
        return .{
            .chrome = .{ .product = chrome_side.product, .sha256 = chrome_side.sha256.?, .flags = chrome_side.flags },
            .zig = .{ .product = zig_side.product, .sha256 = zig_sha, .flags = zig_side.flags, .optimize = zig_side.optimize },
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
            .chrome_problem = chrome_side.problem,
            .zig_problem = zig_side.problem,
            .records = records.items,
            .comparisons = comparisons.items,
        };
    }

    /// `idle` holds the visits without input, for a page that gets some.
    pub fn record(
        arena: std.mem.Allocator,
        records: *std.ArrayList(paired.report.SliceRecord),
        page: []const u8,
        slices: []const paired.judge.Slice,
        chrome: paired.collect.Outcome,
        zig: paired.collect.Outcome,
        idle: ?[2]paired.collect.Outcome,
    ) !void {
        for (slices) |slice| {
            const c = chrome.samples.get(slice).?;
            const z = zig.samples.get(slice).?;
            var verdict = try paired.judge.judge(arena, c.evidence, z.evidence);
            var control: [2]?[64]u8 = .{ null, null };
            if (idle) |outcomes| {
                const without = evidenceOf(outcomes, slice);
                verdict = try paired.judge.requireInput(arena, .{ "chrome", "zig" }, verdict, .{ c.evidence, z.evidence }, without);
                for (&control, without) |*hash, evidence| hash.* = evidence.sha256();
            }
            try records.append(arena, .{
                .page = page,
                .slice = slice,
                .status = verdict.status,
                .detail = verdict.detail,
                .chrome_evidence = c.evidence.sha256(),
                .zig_evidence = z.evidence.sha256(),
                .chrome_control = control[0],
                .zig_control = control[1],
                .chrome_ns = c.ns,
                .zig_ns = z.ns,
            });
        }
    }

    fn evidenceOf(outcomes: [2]paired.collect.Outcome, slice: paired.judge.Slice) [2]paired.judge.Evidence {
        return .{ outcomes[0].samples.get(slice).?.evidence, outcomes[1].samples.get(slice).?.evidence };
    }

    /// The same tasks in the v2 engine by CDP input and by its agent actions.
    fn compareActors(self: *Runner, idle: []const [2]paired.collect.Outcome) !paired.report.Comparison {
        const arena = self.arena;
        const sides: paired.judge.Names = .{ "human", "agent" };
        var rows: std.ArrayList(paired.report.Comparison.Row) = .empty;
        var left_out: std.ArrayList(paired.report.Comparison.LeftOut) = .empty;
        for (&paired.interactions.all, idle) |*item, outcomes| {
            if (item.agent == null) {
                try left_out.append(arena, .{ .page = item.id, .reason = item.no_agent });
                continue;
            }
            const human = try self.visit(&self.zig, .{ .actor = .{ .item = item, .actor = .human } });
            const agent = try self.visit(&self.zig, .{ .actor = .{ .item = item, .actor = .agent } });
            for (item.slices()) |slice| {
                const seen = evidenceOf(.{ human, agent }, slice);
                // Both sides are the v2 engine, so they share its visit without input.
                const without = outcomes[1].samples.get(slice).?.evidence;
                var compared = try row(arena, sides, item.id, slice, seen[0], seen[1]);
                const verdict = try paired.judge.requireInput(arena, sides, .{ .status = compared.status, .detail = compared.detail }, seen, .{ without, without });
                compared.status = verdict.status;
                compared.detail = verdict.detail;
                compared.control = @splat(without.sha256());
                try rows.append(arena, compared);
            }
        }
        return .{
            .member = "human_agent",
            .what = "human/agent, same engine: CDP pointer and keyboard input against agent actions in the v2 engine, without Chrome",
            .sides = sides,
            .left_out = left_out.items,
            .problem = self.zig.problem,
            .rows = rows.items,
        };
    }

    fn row(arena: std.mem.Allocator, sides: paired.judge.Names, page: []const u8, slice: paired.judge.Slice, a: paired.judge.Evidence, b: paired.judge.Evidence) !paired.report.Comparison.Row {
        const verdict = try paired.judge.judgeNamed(arena, sides, a, b);
        return .{ .page = page, .slice = slice, .status = verdict.status, .detail = verdict.detail, .evidence = .{ a.sha256(), b.sha256() } };
    }

    /// Static pages in the styled runtime, whose command line shows the parsed
    /// document but neither styles nor boxes nor a raster image.
    fn compareStyled(self: *Runner, exe: []const u8, chrome: []const paired.collect.Outcome) !paired.report.Comparison {
        const arena = self.arena;
        const sides: paired.judge.Names = .{ "chrome", "styled" };
        var second: ?paired.report.Executable = null;
        var problem: ?[]const u8 = null;
        if (self.hashFile(exe)) |sha256| {
            second = .{ .product = "zig-styled-browser", .sha256 = sha256, .flags = &.{} };
        } else |err| {
            problem = try std.fmt.allocPrint(arena, "the styled executable could not be read ({t}): {s}", .{ err, exe });
        }
        var rows: std.ArrayList(paired.report.Comparison.Row) = .empty;
        for (&paired.pages.all, chrome) |*page, reference| {
            if (problem) |why| {
                for (paired.judge.static_slices) |slice| try rows.append(arena, try row(arena, sides, page.id, slice, reference.samples.get(slice).?.evidence, .{ .failed = why }));
                continue;
            }
            const input = try std.fmt.allocPrint(arena, "{s}/styled-{s}.html", .{ self.scratch, page.id });
            try std.Io.Dir.cwd().writeFile(self.io, .{ .sub_path = input, .data = page.html });
            const width = try std.fmt.allocPrint(arena, "{d}", .{paired.pages.viewport[0]});
            const height = try std.fmt.allocPrint(arena, "{d}", .{paired.pages.viewport[1]});
            const document = try self.runStyled(&.{ exe, "inspect-document", "inert" }, input);
            const frame = try self.runStyled(&.{ exe, "snapshot", "--viewport", width, height }, input);
            for (paired.judge.static_slices) |slice| {
                const evidence = try paired.styled.observe(arena, slice, page.html, document, frame);
                try rows.append(arena, try row(arena, sides, page.id, slice, reference.samples.get(slice).?.evidence, evidence));
            }
        }
        return .{
            .member = "chrome_styled",
            .what = "Chrome against the styled runtime (v4 line), static pages through its command line",
            .sides = sides,
            .second = second,
            .problem = problem,
            .rows = rows.items,
        };
    }

    fn runStyled(self: *Runner, argv: []const []const u8, input: []const u8) !paired.styled.Run {
        const script = "in=$1; shift; exec \"$@\" <\"$in\"";
        const result = std.process.run(self.arena, self.io, .{
            .argv = try std.mem.concat(self.arena, []const u8, &.{ &.{ "/bin/sh", "-c", script, "sh", input }, argv }),
            .stdout_limit = .limited(16 << 20),
            .stderr_limit = .limited(1 << 20),
            .timeout = .{ .duration = .{ .raw = .fromSeconds(30), .clock = .awake } },
        }) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => |e| return .{ .broken = @errorName(e) },
        };
        if (result.term != .exited) return .{ .broken = "it was killed by a signal" };
        return paired.styled.classify(self.arena, result.term.exited, result.stdout, result.stderr);
    }

    fn printSummary(self: *Runner, report: paired.report.Report) !void {
        var buf: [4096]u8 = undefined;
        var stdout = std.Io.File.stdout().writerStreaming(self.io, &buf);
        const w = &stdout.interface;
        for (report.records) |r| {
            if (r.status != .equal) try w.print("{t} {s}/{t}: {s}\n", .{ r.status, r.page, r.slice, r.detail });
        }
        const every = std.enums.values(paired.judge.Slice);
        for (0..every.len + 1) |i| {
            const slice: ?paired.judge.Slice = if (i < every.len) every[i] else null;
            const c: paired.report.Counts = .of(report.records, slice);
            try w.print("{s}: equal={d} different={d} input_independent={d} unsupported={d} error={d}\n", .{
                if (slice) |s| @tagName(s) else "all", c.equal, c.different, c.input_independent, c.unsupported, c.@"error",
            });
        }
        for (report.comparisons) |comparison| {
            for (comparison.rows) |r| {
                if (r.status == .different or r.status == .@"error") try w.print("{s}: {t} {s}/{t}: {s}\n", .{ comparison.member, r.status, r.page, r.slice, r.detail });
            }
            const c = comparison.counts();
            try w.print("{s}: equal={d} different={d} input_independent={d} unsupported={d} error={d} correctness_sha256={s}\n", .{
                comparison.member, c.equal, c.different, c.input_independent, c.unsupported, c.@"error", if (comparison.hash()) |*hash| hash else "none",
            });
            if (comparison.failure()) |reason| try w.print("failed: {s}: {s}\n", .{ comparison.member, reason });
        }
        if (report.failure()) |reason| try w.print("failed: {s}\n", .{reason});
        try w.print("zig_evidence_sha256={s}\n", .{&report.evidenceHash(.zig)});
        try w.print("correctness_sha256={s}\n", .{if (report.correctnessHash()) |*hash| hash else "none (incomplete run, not comparable)"});
        try w.flush();
    }

    const Task = union(enum) {
        static: struct { page: *const paired.pages.Page, html: []const u8 },
        interaction: *const paired.interactions.Interaction,
        /// The page of an interaction without its input.
        idle: *const paired.interactions.Interaction,
        actor: struct { item: *const paired.interactions.Interaction, actor: paired.interact.Actor },

        fn slices(self: Task) []const paired.judge.Slice {
            return switch (self) {
                .static => &paired.judge.static_slices,
                .interaction, .idle => |item| item.slices(),
                .actor => |a| a.item.slices(),
            };
        }
    };

    fn visit(self: *Runner, browser: *Browser, task: Task) !paired.collect.Outcome {
        if (browser.session == null) {
            if (browser.problem) |problem| return paired.collect.unavailable(task.slices(), problem);
            const stderr_path = try std.fmt.allocPrint(self.arena, "{s}/{s}-{d}.stderr", .{ self.scratch, browser.name, browser.launches });
            self.start(browser, stderr_path) catch |err| switch (err) {
                error.OutOfMemory, error.WrongChromeVersion, error.WrongChromeExecutable, error.ChromeUnreadable => |e| return e,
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
                    return paired.collect.unavailable(task.slices(), browser.problem.?);
                },
            };
        }
        const s = &browser.session.?;
        const pace: paired.interact.Pace = if (browser == &self.chrome) .{ .asynchronous = .fromSeconds(10) } else .synchronous;
        const outcome = switch (task) {
            .static => |t| try paired.collect.collect(self.arena, self.io, s, t.page, t.html),
            .interaction => |item| try paired.interact.collect(self.arena, self.io, s, item, pace),
            .idle => |item| try paired.interact.collectIdle(self.arena, self.io, s, item, pace),
            .actor => |a| try paired.interact.collectAs(self.arena, self.io, s, a.item, a.actor),
        };
        if (outcome.lost) browser.abandon();
        return outcome;
    }

    fn start(self: *Runner, browser: *Browser, stderr_path: []const u8) !void {
        const arena = self.arena;
        browser.launches += 1;
        const is_chrome = browser == &self.chrome;
        var exe = browser.exe;
        var checked: ?launch.Executable = null;
        defer if (checked) |file| file.close(self.io);
        if (is_chrome) {
            checked = launch.Executable.open(arena, self.io, browser.exe) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    std.debug.print("cannot read {s}: {t}\n", .{ browser.exe, err });
                    return error.ChromeUnreadable;
                },
            };
            browser.sha256 = checked.?.sha256;
            if (!std.mem.eql(u8, &checked.?.sha256, self.chrome_sha256)) return error.WrongChromeExecutable;
            exe = checked.?.path;
        }
        var flags = browser.flags;
        if (is_chrome) {
            browser.flags = &paired.chrome.flags;
            const profile = try std.fmt.allocPrint(arena, "--user-data-dir={s}/profile-{d}", .{ self.scratch, browser.launches });
            flags = try std.mem.concat(arena, []const u8, &.{ browser.flags, &.{profile} });
            browser.flags = flags;
        }

        const stderr = try std.Io.Dir.cwd().createFile(self.io, stderr_path, .{});
        defer stderr.close(self.io);
        browser.process = try launch.Process.start(arena, self.io, exe, flags, stderr);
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
            // Without it, focus events depend on whether the window has focus.
            _ = try expect(try s.call("Emulation.setFocusEmulationEnabled", .{ .enabled = true }));
            s.listener = self.site.?.listener();
            _ = try expect(try s.call("Fetch.enable", paired.site.Site.enable));
        } else for (self.site.?.documents) |document| {
            _ = try expect(try s.call("Fixture.addDocument", document));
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
        return launch.hashFile(self.io, file);
    }
};
