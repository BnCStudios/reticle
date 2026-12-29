//! Drives the real window with OS-injected input and with agent commands, and
//! compares what each route left in the document, on the desktop and on the
//! wire. This is not human testing, and GDI paint is not a GPU present.
//!   proof WINDOW INPUT REPORT [MIN_IDLE_SECONDS]
//! It does not start while somebody is using the desktop, and it stops when its
//! window loses the foreground.
const std = @import("std");
const desktop = @import("desktop");
const server_mod = @import("server.zig");
const win32 = desktop.win32;

const typed_text = "caf\u{e9} +1";
const patience_ms = 30_000;
const whole_run_s = 280;
const window_limit_s = "200";
const first_size: Size = .{ .width = 480, .height = 360 };
const second_size: Size = .{ .width = 620, .height = 400 };

const vk_tab = 0x09;
const vk_enter = 0x0d;
const vk_space = 0x20;

const Size = struct { width: u32, height: u32 };
const Box = struct { x: f64, y: f64, width: f64, height: f64 };
const Control = struct {
    nodeId: u64,
    name: []const u8,
    value: ?[]const u8 = null,
    checked: ?bool = null,
    focused: bool,
    blocked: ?[]const u8 = null,
    boundingBox: Box,
};
const Page = struct { documentId: []const u8, revision: u64, controls: []const Control };

/// Union of every line the window and the input process print.
const Line = struct {
    kind: []const u8,
    // window
    hwnd: usize = 0,
    dpi: u32 = 0,
    // state
    operation: []const u8 = "",
    origin: []const u8 = "",
    refusal: ?[]const u8 = null,
    navigation_error: ?[]const u8 = null,
    page_error: ?[]const u8 = null,
    document: u64 = 0,
    revision: u64 = 0,
    width: u32 = 0,
    height: u32 = 0,
    url: []const u8 = "",
    document_sha256: []const u8 = "",
    frame_sha256: []const u8 = "",
    page: ?Page = null,
    // shown
    capture_sha256: []const u8 = "",
    captures: u32 = 0,
    // console, failed, input
    message: []const u8 = "",
    @"error": ?[]const u8 = null,
    result: []const u8 = "",

    fn is(self: Line, kind: []const u8) bool {
        return std.mem.eql(u8, self.kind, kind);
    }

    fn sameFrame(a: Line, b: Line) bool {
        return a.document == b.document and a.revision == b.revision and a.width == b.width and a.height == b.height;
    }

    fn path(self: Line) []const u8 {
        const host = (std.mem.indexOf(u8, self.url, "://") orelse return self.url) + 3;
        return self.url[std.mem.indexOfScalarPos(u8, self.url, host, '/') orelse self.url.len ..];
    }
};

const Peer = struct {
    io: std.Io,
    arena: std.mem.Allocator,
    child: std.process.Child,
    slots: [256][]const u8 = undefined,
    lines: std.Io.Queue([]const u8) = undefined,

    fn start(io: std.Io, arena: std.mem.Allocator, argv: []const []const u8, stdin: std.process.SpawnOptions.StdIo) !*Peer {
        const self = try arena.create(Peer);
        self.* = .{ .io = io, .arena = arena, .child = try std.process.spawn(io, .{
            .argv = argv,
            .stdin = stdin,
            .stdout = .pipe,
            .create_no_window = true,
        }) };
        self.lines = .init(&self.slots);
        // The reader owns this end, so killing the child cannot close it early.
        const output = self.child.stdout.?;
        self.child.stdout = null;
        errdefer self.child.kill(io);
        const thread = try std.Thread.spawn(.{}, read, .{ self, output });
        thread.detach();
        return self;
    }

    fn read(self: *Peer, file: std.Io.File) void {
        defer self.lines.close(self.io);
        defer file.close(self.io);
        var buffer: [256 * 1024]u8 = undefined;
        var reader = file.readerStreaming(self.io, &buffer);
        while (reader.interface.takeDelimiter('\n') catch null) |line| {
            const kept = self.arena.dupe(u8, line) catch return;
            self.lines.putOneUncancelable(self.io, kept) catch return;
        }
    }

    fn send(self: *Peer, line: []const u8) !void {
        const text = try std.fmt.allocPrint(self.arena, "{s}\n", .{line});
        try self.child.stdin.?.writeStreamingAll(self.io, text);
    }

    fn next(self: *Peer, timeout_ms: i64) !Line {
        const began = std.Io.Timestamp.now(self.io, .awake);
        while (true) {
            var one: [1][]const u8 = undefined;
            if (try self.lines.getUncancelable(self.io, &one, 0) == 1)
                return std.json.parseFromSliceLeaky(Line, self.arena, one[0], .{ .ignore_unknown_fields = true });
            if (began.untilNow(self.io, .awake).toMilliseconds() > timeout_ms) return error.Timeout;
            try std.Io.sleep(self.io, .fromMilliseconds(2), .awake);
        }
    }

    /// End of input is the only normal way for a process to finish. Returns
    /// whether it succeeded, or an error when it did not end in time.
    fn finish(self: *Peer) !bool {
        if (self.child.stdin) |file| file.close(self.io);
        self.child.stdin = null;
        while (self.next(patience_ms)) |_| {} else |err| if (err != error.Closed) return err;
        return (try self.child.wait(self.io)).success();
    }

    fn end(self: *Peer) void {
        if (self.child.id == null) return;
        _ = self.finish() catch self.child.kill(self.io);
    }
};

const Milestone = struct {
    name: []const u8,
    path: []const u8,
    width: u32,
    height: u32,
    document_sha256: []const u8,
    frame_sha256: []const u8,
    desktop_sha256: []const u8,
    requests: usize,
};

const RunReport = struct {
    name: []const u8,
    complete: bool = false,
    failure: ?[]const u8 = null,
    injected_actions: u32 = 0,
    agent_actions: u32 = 0,
    agent_observations: u32 = 0,
    shown_frames: u32 = 0,
    captures: u32 = 0,
    dpi: u32 = 0,
    checks: []const []const u8 = &.{},
    milestones: []const Milestone = &.{},
    port: u16 = 0,
    requests: []const []const u8 = &.{},
};

const Paths = struct { window: []const u8, input: []const u8, report: []const u8 };

const Run = struct {
    io: std.Io,
    arena: std.mem.Allocator,
    paths: Paths,
    server: *server_mod.Server,
    report: RunReport,
    window: *Peer = undefined,
    input: *Peer = undefined,
    hwnd: win32.HWND = undefined,
    now: Line = .{ .kind = "" },
    shown: ?Line = null,
    console: std.ArrayList([]const u8) = .empty,
    milestones: std.ArrayList(Milestone) = .empty,
    checks: std.ArrayList([]const u8) = .empty,
    wanted: std.ArrayList([]const u8) = .empty,

    fn need(self: *Run, held: bool, what: []const u8) !void {
        if (held) return;
        if (self.report.failure == null) self.report.failure = what;
        return error.ProofFailed;
    }

    fn open(self: *Run, path: []const u8) !void {
        const url = try std.fmt.allocPrint(self.arena, "http://127.0.0.1:{d}{s}", .{ self.server.port, path });
        self.window = try .start(self.io, self.arena, &.{ self.paths.window, url, window_limit_s }, .pipe);
        errdefer self.window.end();
        const opened = try self.window.next(patience_ms);
        try self.need(opened.is("window"), "the program did not open its window");
        self.report.dpi = opened.dpi;
        self.hwnd = @ptrFromInt(opened.hwnd);
        self.input = try .start(self.io, self.arena, &.{ self.paths.input, "drive", try std.fmt.allocPrint(self.arena, "{d}", .{opened.hwnd}) }, .pipe);
        errdefer self.input.end();
        try self.wanted.append(self.arena, path);
        try self.expect(&.{"initial"}, "program", null);
        try self.settle();
        const active = try self.inject("activate");
        try self.need(active, "Windows did not give the window the foreground; nothing was sent");
    }

    fn close(self: *Run) !void {
        try self.need(try self.input.finish(), "input process failed");
        try self.need(try self.window.finish(), "the window program did not exit cleanly");
    }

    /// The input process lets go of a held button when its input ends.
    fn abandon(self: *Run) void {
        self.input.end();
        self.window.end();
    }

    /// Next state line, keeping the console and shown lines before it.
    fn state(self: *Run, timeout_ms: i64) !Line {
        while (true) {
            const line = try self.window.next(timeout_ms);
            if (line.is("console")) {
                try self.console.append(self.arena, line.message);
            } else if (line.is("shown")) {
                try self.noteShown(line);
            } else {
                if (line.@"error") |name| try self.need(false, name);
                try self.need(line.is("state"), "unexpected output from the window program");
                self.now = line;
                return line;
            }
        }
    }

    fn noteShown(self: *Run, line: Line) !void {
        self.shown = line;
        self.report.shown_frames += 1;
        self.report.captures += line.captures;
        try self.need(line.sameFrame(self.now) and std.mem.eql(u8, line.capture_sha256, self.now.frame_sha256), "the screen capture differs from the engine's frame");
    }

    /// Takes exactly these state lines and insists on their cause and outcome.
    fn expect(self: *Run, operations: []const []const u8, origin: []const u8, refusal: ?[]const u8) !void {
        for (operations) |operation| {
            const line = try self.state(patience_ms);
            const cause = try std.fmt.allocPrint(self.arena, "expected {s} from {s}, got {s} from {s}", .{ operation, origin, line.operation, line.origin });
            try self.need(std.mem.eql(u8, line.operation, operation) and std.mem.eql(u8, line.origin, origin), cause);
            const outcome = try std.fmt.allocPrint(self.arena, "{s}: expected refusal {s}, got {s}", .{ operation, refusal orelse "none", line.refusal orelse "none" });
            try self.need(std.mem.eql(u8, refusal orelse "", line.refusal orelse ""), outcome);
            if (line.navigation_error orelse line.page_error) |name| try self.need(false, name);
        }
    }

    /// As `expect`, for what leads to another document. That arrives by itself, and maybe before the key
    /// that led there is released, which then does nothing on it.
    fn expectOpened(self: *Run, operations: []const []const u8, origin: []const u8) !void {
        const before = self.now.document;
        var left = operations;
        var is_there = false;
        while (left.len > 0 or !is_there) {
            const line = try self.state(patience_ms);
            const cause = try std.fmt.allocPrint(self.arena, "{s} from {s} while a page was to open", .{ line.operation, line.origin });
            if (std.mem.eql(u8, line.operation, "timer")) {
                is_there = line.document != before;
                try self.need(is_there, cause);
            } else {
                try self.need(left.len > 0 and std.mem.eql(u8, line.operation, left[0]) and std.mem.eql(u8, line.origin, origin), cause);
                left = left[1..];
                if (line.refusal) |refusal| try self.need(is_there and std.mem.eql(u8, refusal, "stale_frame"), refusal);
            }
            if (line.navigation_error orelse line.page_error) |name| try self.need(false, name);
        }
    }

    /// Waits until the program has seen its frame on the desktop, then reads
    /// the desktop again from this process.
    fn settle(self: *Run) !void {
        // Kept as evidence of what was over the window. It does not excuse the run.
        errdefer _ = self.capture("mismatch") catch {};
        while (self.shown == null or !self.shown.?.sameFrame(self.now)) {
            const line = self.window.next(patience_ms) catch |err| {
                try self.need(err != error.Timeout, "the frame was never seen on the desktop");
                return err;
            };
            if (line.@"error") |name| try self.need(false, name);
            try self.need(line.is("shown"), "unexpected output while waiting for the frame");
            try self.noteShown(line);
        }
        try self.need(std.mem.eql(u8, try self.capture(null), self.now.frame_sha256), "the desktop differs from the engine's frame");
    }

    /// Nothing may be reported as shown or changed for this long.
    fn quiet(self: *Run, milliseconds: i64, what: []const u8) !void {
        if (self.window.next(milliseconds)) |_| try self.need(false, what) else |err| if (err != error.Timeout) return err;
    }

    fn capture(self: *Run, save_as: ?[]const u8) ![]const u8 {
        const pixels = try self.arena.alloc(win32.Pixel, @as(usize, self.now.width) * self.now.height);
        try win32.captureClient(self.hwnd, self.now.width, self.now.height, pixels);
        if (save_as) |name| try self.saveBitmap(name, pixels);
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(std.mem.sliceAsBytes(pixels), &digest, .{});
        return self.arena.dupe(u8, &std.fmt.bytesToHex(digest, .lower));
    }

    fn saveBitmap(self: *Run, name: []const u8, pixels: []const win32.Pixel) !void {
        var header: [54]u8 = @splat(0);
        header[0..2].* = "BM".*;
        const bytes = std.mem.sliceAsBytes(pixels);
        inline for (.{ .{ 2, 54 + bytes.len }, .{ 10, 54 }, .{ 14, 40 }, .{ 18, self.now.width } }) |field|
            std.mem.writeInt(u32, header[field[0]..][0..4], @intCast(field[1]), .little);
        std.mem.writeInt(i32, header[22..26], -@as(i32, @intCast(self.now.height)), .little);
        header[26] = 1;
        header[28] = 32;
        const path = try std.fmt.allocPrint(self.arena, "{s}.{s}-{s}.bmp", .{ self.paths.report, self.report.name, name });
        try std.Io.Dir.cwd().writeFile(self.io, .{ .sub_path = path, .data = try std.mem.concat(self.arena, u8, &.{ &header, bytes }) });
    }

    /// Returns false when the input process sent nothing. That is never retried:
    /// somebody else has the desktop.
    fn inject(self: *Run, order: []const u8) !bool {
        try self.input.send(order);
        return std.mem.eql(u8, (try self.input.next(patience_ms)).result, "sent");
    }

    fn make(self: *Run, comptime format: []const u8, args: anytype) !void {
        const sent = try self.inject(try std.fmt.allocPrint(self.arena, format, args));
        try self.need(sent, "the window lost the foreground or the pointer; nothing was sent");
        self.report.injected_actions += 1;
    }

    fn act(self: *Run, comptime format: []const u8, args: anytype, operations: []const []const u8, refusal: ?[]const u8) !void {
        try self.make(format, args);
        try self.expect(operations, "os-injected-input", refusal);
    }

    fn makePoint(self: *Run, verb: []const u8, control: Control) !void {
        const box = control.boundingBox;
        try self.make("{s} {d} {d}", .{ verb, @as(i32, @intFromFloat(box.x + box.width / 2)), @as(i32, @intFromFloat(box.y + box.height / 2)) });
    }

    fn point(self: *Run, verb: []const u8, control: Control, operation: []const u8, refusal: ?[]const u8) !void {
        try self.makePoint(verb, control);
        try self.expect(&.{operation}, "os-injected-input", refusal);
    }

    fn click(self: *Run, control: Control) !void {
        try self.point("down", control, "pointer_down", null);
        try self.point("up", control, "pointer_up", null);
        try self.settle();
    }

    fn key(self: *Run, code: u16) !void {
        try self.act("key {d}", .{code}, if (code == vk_space) &.{ "key_down", "text", "key_up" } else &.{ "key_down", "key_up" }, null);
        try self.settle();
    }

    fn chord(self: *Run, code: u16, modifier: u16) !void {
        try self.act("chord {d} {d}", .{ code, modifier }, &.{ "key_down", "key_down", "key_up", "key_up" }, null);
        try self.settle();
    }

    fn typeCharacter(self: *Run, character: u21) !void {
        const shifted: []const []const u8 = &.{ "key_down", "key_down", "text", "key_up", "key_up" };
        // The proof expects a layout where only "+" needs Shift.
        try self.act("character {d}", .{character}, if (character == '+') shifted else shifted[1..4], null);
        try self.settle();
    }

    fn observe(self: *Run) !Page {
        self.report.agent_observations += 1;
        try self.window.send("{\"method\":\"observe\"}");
        try self.expect(&.{"observe"}, "agent", null);
        return self.now.page orelse error.NoObservation;
    }

    const Action = struct { action: []const u8 = "click", text: ?[]const u8 = null, key: ?[]const u8 = null };

    fn agent(self: *Run, plan: Page, node: u64, action: Action, refusal: ?[]const u8) !void {
        try self.command(plan, node, action);
        try self.expect(&.{"act"}, "agent", refusal);
    }

    fn command(self: *Run, plan: Page, node: u64, action: Action) !void {
        self.report.agent_actions += 1;
        try self.window.send(try std.json.Stringify.valueAlloc(self.arena, .{ .method = "act", .params = .{
            .documentId = plan.documentId,
            .revision = plan.revision,
            .nodeId = node,
            .action = action.action,
            .text = action.text,
            .key = action.key,
        } }, .{ .emit_null_optional_fields = false }));
    }

    fn find(self: *Run, page: Page, name: []const u8) !Control {
        for (page.controls) |control| if (std.mem.eql(u8, control.name, name)) {
            try self.need(control.blocked == null, "a control the proof needs is not usable");
            return control;
        };
        try self.need(false, try std.fmt.allocPrint(self.arena, "no control named {s}", .{name}));
        unreachable;
    }

    /// Moves focus by `tabs`, backwards when negative, and checks where it is.
    fn tabTo(self: *Run, name: []const u8, tabs: i32) !void {
        for (0..@abs(tabs)) |_| if (tabs < 0) try self.chord(vk_tab, win32.vk.shift) else try self.key(vk_tab);
        try self.need((try self.find(try self.observe(), name)).focused, "Tab reached another control");
    }

    /// Uses one control the way this route does.
    fn use(self: *Run, route: Route, name: []const u8, tabs: i32, code: u16) !void {
        switch (route) {
            .pointer => try self.click(try self.find(try self.observe(), name)),
            .keyboard => {
                try self.tabTo(name, tabs);
                try self.key(code);
            },
            .agent => {
                const page = try self.observe();
                try self.agent(page, (try self.find(page, name)).nodeId, .{}, null);
                try self.settle();
            },
        }
    }

    /// As `use`, for a control that leads to another document. An agent presses Enter in a text field.
    fn follow(self: *Run, route: Route, name: []const u8, tabs: i32) !void {
        switch (route) {
            .pointer => {
                const control = try self.find(try self.observe(), name);
                try self.point("down", control, "pointer_down", null);
                try self.settle();
                try self.makePoint("up", control);
                try self.expectOpened(&.{"pointer_up"}, "os-injected-input");
            },
            .keyboard => {
                try self.tabTo(name, tabs);
                try self.make("key {d}", .{vk_enter});
                try self.expectOpened(&.{ "key_down", "key_up" }, "os-injected-input");
            },
            .agent => {
                const page = try self.observe();
                const control = try self.find(page, name);
                try self.command(page, control.nodeId, if (std.mem.eql(u8, name, "Item")) .{ .action = "press", .key = "Enter" } else .{});
                try self.expectOpened(&.{"act"}, "agent");
            },
        }
        try self.settle();
    }

    fn milestone(self: *Run, name: []const u8) !void {
        try self.need(self.server.exact(self.wanted.items), "requests differ from the expected GETs");
        try self.milestones.append(self.arena, .{
            .name = name,
            .path = self.now.path(),
            .width = self.now.width,
            .height = self.now.height,
            .document_sha256 = self.now.document_sha256,
            .frame_sha256 = self.now.frame_sha256,
            .desktop_sha256 = try self.capture(name),
            .requests = self.wanted.items.len,
        });
    }

    fn passed(self: *Run, what: []const u8) !void {
        try self.checks.append(self.arena, what);
    }

    fn heard(self: *Run, message: []const u8) usize {
        var count: usize = 0;
        for (self.console.items) |line| count += @intFromBool(std.mem.eql(u8, line, message));
        return count;
    }

    /// A refused command leaves the page, the desktop, the wire and every
    /// event listener as they were.
    fn refusedAct(self: *Run, plan: Page, node: u64, refusal: []const u8) !void {
        const before = self.now;
        const seen = try self.capture(null);
        const heard_before = self.console.items.len;
        try self.agent(plan, node, .{}, refusal);
        try self.need(self.now.sameFrame(before) and std.mem.eql(u8, self.now.document_sha256, before.document_sha256) and
            std.mem.eql(u8, self.now.frame_sha256, before.frame_sha256), "a refused command changed the page");
        try self.quiet(300, "a refused command had a later effect");
        try self.need(self.console.items.len == heard_before, "a refused command reached a control");
        try self.need(std.mem.eql(u8, seen, try self.capture(null)), "a refused command changed the desktop");
        try self.need(self.server.exact(self.wanted.items), "a refused command sent a request");
    }

    fn journey(self: *Run, route: Route) !void {
        try self.open("/start");
        errdefer self.abandon();
        try self.milestone("loaded");
        const loaded = self.now;

        switch (route) {
            .pointer => try self.click(try self.find(try self.observe(), "Item")),
            .keyboard => try self.tabTo("Item", 1),
            .agent => {
                const page = try self.observe();
                try self.agent(page, (try self.find(page, "Item")).nodeId, .{ .action = "type", .text = typed_text }, null);
                try self.settle();
            },
        }
        if (route != .agent) {
            var characters = (try std.unicode.Utf8View.init(typed_text)).iterator();
            while (characters.nextCodepoint()) |character| try self.typeCharacter(character);
        }
        if (route == .agent) {
            const page = try self.observe();
            try self.agent(page, (try self.find(page, "Gift wrap")).nodeId, .{ .action = "press", .key = "Space" }, null);
            try self.settle();
        } else try self.use(route, "Gift wrap", 2, vk_space);
        const filled = try self.observe();
        try self.need(std.mem.eql(u8, (try self.find(filled, "Item")).value.?, typed_text), "the typed text is wrong");
        try self.need((try self.find(filled, "Gift wrap")).checked.?, "the checkbox is not checked");
        try self.milestone("filled");

        // The agent plans on this page. Then the control it chose is replaced.
        const plan = try self.observe();
        const old = try self.find(plan, "Buy");
        try self.use(route, "Refresh offer", 2, vk_enter);
        try self.milestone("offer replaced");
        const fresh = try self.observe();
        const new = try self.find(fresh, "Buy");
        try self.need(new.nodeId != old.nodeId and std.meta.eql(new.boundingBox, old.boundingBox), "the replacement does not look the same");
        try self.refusedAct(plan, old.nodeId, "stale_revision");
        try self.refusedAct(plan, new.nodeId, "stale_revision");
        try self.need(self.heard("offer 2 got click") == 0 and self.heard("offer 2 got pointerdown") == 0, "an event reached the new control");
        try self.passed("control replaced by one with the same label and position after the observation: stale_revision for the old and the new node; page, desktop, requests and listeners unchanged");
        const again = try self.observe();
        try self.agent(again, (try self.find(again, "Buy")).nodeId, .{}, null);
        try self.settle();
        try self.need(self.heard("offer 2 got click") == 1 and self.heard("offer 1 got click") == 0, "the fresh action did not reach the new control exactly once");
        try self.passed("fresh observation: the same action reaches the new control once");
        try self.milestone("bought by the agent");
        try self.use(route, "Buy", 0, vk_space);
        try self.need(self.heard("offer 2 got click") == 2, "the route's own press did not reach the new control");
        try self.milestone("bought again");

        try self.follow(route, if (route == .pointer) "Search" else "Item", -3);
        try self.wanted.append(self.arena, server_mod.results_target);
        try self.milestone("submitted");
        try self.goBack(route, loaded);
        try self.milestone("returned from results");
        const stale = try self.find(try self.observe(), "Buy");
        try self.refusedAct(plan, stale.nodeId, "stale_document");
        try self.passed("observation of an earlier document: stale_document");

        try self.follow(route, "Help page", 6);
        try self.wanted.append(self.arena, server_mod.help_target);
        try self.milestone("followed link");
        try self.goBack(route, loaded);
        try self.milestone("returned from help");

        try desktop.setClientSize(self.hwnd, second_size.width, second_size.height);
        try self.expect(&.{"resize"}, "window", null);
        try self.need(self.now.width == second_size.width and self.now.height == second_size.height, "the page did not take the window's size");
        try self.settle();
        try self.milestone("resized");
        // This button moved with the right edge.
        try self.use(route, "Note", -1, vk_space);
        _ = try self.find(try self.observe(), "Done");
        try self.milestone("used after resize");
        try self.close();
    }

    fn goBack(self: *Run, route: Route, wanted: Line) !void {
        if (route == .keyboard) try self.chord(win32.vk.left, win32.vk.alt) else try self.use(route, "Back", 0, 0);
        try self.need(std.mem.eql(u8, self.now.document_sha256, wanted.document_sha256) and
            std.mem.eql(u8, self.now.frame_sha256, wanted.frame_sha256), "the page after returning differs from the first load");
    }

    fn cover(self: *Run, kind: []const u8) !*Peer {
        const at = try win32.clientOrigin(self.hwnd);
        var words: [4][]const u8 = undefined;
        for (&words, [_]i32{ at.x, at.y, @intCast(self.now.width), @intCast(self.now.height) }) |*word, value| word.* = try std.fmt.allocPrint(self.arena, "{d}", .{value});
        const hiding = try Peer.start(self.io, self.arena, &.{ self.paths.input, kind, words[0], words[1], words[2], words[3] }, .pipe);
        errdefer hiding.end();
        try self.need((try hiding.next(patience_ms)).is("covered"), "the cover window did not appear");
        return hiding;
    }

    /// The plan is current, so only the cover can cause these refusals.
    fn hiddenAgent(self: *Run, plan: Page, node: u64) !void {
        const before = self.now;
        try self.agent(plan, node, .{}, "frame_not_visible");
        self.report.agent_observations += 1;
        try self.window.send("{\"method\":\"observe\"}");
        try self.expect(&.{"observe"}, "agent", "frame_not_visible");
        try self.need(self.now.page == null, "a hidden page was observed");
        try self.need(self.now.sameFrame(before), "a command for a hidden page changed it");
    }

    fn edges(self: *Run) !void {
        try self.open("/start");
        errdefer self.abandon();
        {
            const page = try self.observe();
            try self.point("down", try self.find(page, "Buy"), "pointer_down", null);
            try self.settle();
            try self.point("up", try self.find(page, "Refresh offer"), "pointer_up", null);
            try self.settle();
            try self.need(self.heard("offer 1 got pointerdown") == 1 and self.heard("offer 1 got click") == 0, "a release on another control activated one");
            const after = try self.observe();
            try self.need((try self.find(after, "Buy")).nodeId == (try self.find(page, "Buy")).nodeId, "a release on another control activated it");
            try self.passed("press on one control, release on another: no click");
        }
        {
            const page = try self.observe();
            try self.point("down", try self.find(page, "Buy"), "pointer_down", null);
            try self.settle();
            const held = try self.observe();
            try self.agent(held, (try self.find(held, "Refresh offer")).nodeId, .{}, null);
            try self.settle();
            try self.point("up", try self.find(page, "Buy"), "pointer_up", "stale_frame");
            try self.settle();
            try self.need(self.heard("offer 2 got pointerup") == 0 and self.heard("offer 2 got click") == 0, "the release reached the new control");
            try self.click(try self.find(try self.observe(), "Buy"));
            try self.need(self.heard("offer 2 got click") == 1, "input did not resume");
            try self.passed("agent replaced the control between an injected press and release: release refused, next click works");
        }
        {
            try self.click(try self.find(try self.observe(), "Item"));
            const plan = try self.observe();
            const buy = try self.find(plan, "Buy");
            for ([_][]const u8{ "layered", "cover" }) |kind| {
                const hiding = try self.cover(kind);
                errdefer hiding.end();
                try self.hiddenAgent(plan, buy.nodeId);
                if (std.mem.eql(u8, kind, "cover")) {
                    // A covered window that has the keyboard still gets typed keys.
                    try self.act("character {d}", .{'x'}, &.{ "key_down", "text", "key_up" }, null);
                    try self.quiet(1000, "a covered frame was reported as shown");
                    try self.act("character {d}", .{'y'}, &.{ "key_down", "text" }, "stale_frame");
                    try self.expect(&.{"key_up"}, "os-injected-input", "not_pressed");
                    try self.hiddenAgent(plan, buy.nodeId);
                }
                try self.need(try hiding.finish(), "the cover process failed");
                try self.settle();
            }
            try self.need(std.mem.eql(u8, (try self.find(try self.observe(), "Item")).value.?, "x"), "input under a cover was applied wrongly");
            try self.passed("covered by a layered or an opaque window: agent commands refused; a key made on the last confirmed frame is applied, the next one is refused, and the covered frame is never reported as shown");
        }
        {
            try desktop.postCharacter(self.hwnd, '!');
            try self.expect(&.{"text"}, "untagged-window-input", null);
            try self.settle();
            try self.passed("character with no key press behind it: not labelled as injected");
        }
        {
            try desktop.sendDpi(self.hwnd, 144);
            const gift = try self.find(try self.observe(), "Gift wrap");
            try self.click(gift);
            try self.need((try self.find(try self.observe(), "Gift wrap")).checked.?, "the pointer missed its page pixel at 150%");
            try desktop.sendDpi(self.hwnd, 96);
            try self.click(gift);
            try self.need(!(try self.find(try self.observe(), "Gift wrap")).checked.?, "the pointer missed its page pixel after 150%");
            try self.passed("150% scale message sent: pointer pixels and captured pixels still match the page one to one (the monitor stayed at its own scale)");
        }
        try self.close();
    }

    /// The page changes by itself while a real button is held. The new frame is
    /// confirmed and the pointer moves on it before the release.
    fn heldButton(self: *Run) !void {
        try self.open("/held");
        errdefer self.abandon();
        const keep = try self.find(try self.observe(), "Keep file");
        try self.point("down", keep, "pointer_down", null);
        try self.settle();
        try self.expect(&.{"timer"}, "page", null);
        try self.settle();
        var delete = try self.find(try self.observe(), "Delete file");
        try self.need(delete.nodeId == keep.nodeId and std.meta.eql(delete.boundingBox, keep.boundingBox), "the button moved");
        delete.boundingBox.x += 5;
        const before = self.now;
        // Nothing listens for this in a way that changes the page, so the
        // program writes no line until the release.
        try self.act("move {d} {d}", .{
            @as(i32, @intFromFloat(delete.boundingBox.x + delete.boundingBox.width / 2)),
            @as(i32, @intFromFloat(delete.boundingBox.y + delete.boundingBox.height / 2)),
        }, &.{}, null);
        try self.quiet(300, "a pointer move changed the page");
        try self.point("up", delete, "pointer_up", "stale_frame");
        try self.need(self.heard("Delete file got pointermove") > 0, "the pointer move did not arrive before the release");
        for ([_][]const u8{ "pointerup", "mouseup", "click" }) |event|
            try self.need(self.heard(try std.fmt.allocPrint(self.arena, "Delete file got {s}", .{event})) == 0, "the release reached the changed page");
        try self.need(self.now.sameFrame(before) and std.mem.eql(u8, self.now.document_sha256, before.document_sha256), "a refused release changed the page");
        try self.click(try self.find(try self.observe(), "Delete file"));
        try self.need(self.heard("Delete file got click") == 1, "a new press did not work");
        try self.passed("page changed by itself while the button was held, new frame confirmed, pointer moved, button released: release refused, no pointerup, mouseup or click; the next press clicks once");
        try self.close();
    }

    fn minimized(self: *Run) !void {
        try self.open("/later");
        errdefer self.abandon();
        try self.click(try self.find(try self.observe(), "Start"));
        const plan = try self.observe();
        const start = try self.find(plan, "Start");
        desktop.minimize(self.hwnd);
        try self.hiddenAgent(plan, start.nodeId);
        // The page changes by itself while nobody can see it.
        try self.expect(&.{"timer"}, "page", null);
        try self.quiet(1000, "a minimized frame was reported as shown");
        try self.hiddenAgent(plan, start.nodeId);
        try self.need(!try self.inject("key 9"), "input was sent while the window was minimized");
        try self.quiet(300, "input reached a minimized window");
        desktop.restore(self.hwnd);
        try self.settle();
        try self.need((try self.observe()).revision == self.now.revision, "the restored page was not observed");
        try self.passed("minimized window: page changed by a timer, never reported as shown, agent refused, input process sent nothing; shown again after restore");
        try self.close();
    }

    /// The program's command input is a file this process keeps locked, so its
    /// first read fails.
    fn unreadable(self: *Run) !void {
        const path = try std.fmt.allocPrint(self.arena, "{s}.unreadable", .{self.paths.report});
        const file = try std.Io.Dir.cwd().createFile(self.io, path, .{ .lock = .exclusive });
        defer std.Io.Dir.cwd().deleteFile(self.io, path) catch {};
        defer file.close(self.io);
        try file.writeStreamingAll(self.io, "\n");
        const url = try std.fmt.allocPrint(self.arena, "http://127.0.0.1:{d}/start", .{self.server.port});
        self.window = try .start(self.io, self.arena, &.{ self.paths.window, url, window_limit_s }, .{ .file = file });
        errdefer self.window.end();
        try self.wanted.append(self.arena, "/start");
        var reason: ?[]const u8 = null;
        while (self.window.next(patience_ms)) |line| {
            if (line.is("failed")) reason = line.@"error";
        } else |err| if (err != error.Closed) return err;
        try self.need(!(try self.window.child.wait(self.io)).success(), "the program exited as success after a failed read");
        try self.need(reason != null, "the program gave no reason for a failed read");
        try self.passed(try std.fmt.allocPrint(self.arena, "unreadable command input: nonzero exit, reason {s}", .{reason.?}));
    }
};

const Route = enum { pointer, keyboard, agent };
const Mode = enum { pointer, keyboard, agent, edges, held, minimized, unreadable };

fn execute(init: std.process.Init, paths: Paths, mode: Mode) !RunReport {
    const arena = init.arena.allocator();
    const server = try arena.create(server_mod.Server);
    try server.start(init.io, &server_mod.pages);
    var run: Run = .{ .io = init.io, .arena = arena, .paths = paths, .server = server, .report = .{ .name = @tagName(mode), .port = server.port } };
    const ended = switch (mode) {
        .pointer => run.journey(.pointer),
        .keyboard => run.journey(.keyboard),
        .agent => run.journey(.agent),
        .edges => run.edges(),
        .held => run.heldButton(),
        .minimized => run.minimized(),
        .unreadable => run.unreadable(),
    };
    server.stop();
    if (ended) |_| {
        // Counted again now that nothing more can arrive.
        run.report.complete = server.exact(run.wanted.items);
        if (!run.report.complete) run.report.failure = "requests at the end differ from the expected GETs";
    } else |err| if (run.report.failure == null) {
        run.report.failure = @errorName(err);
    }
    const requests = try arena.alloc([]const u8, server.count);
    for (requests, server.requests[0..server.count]) |*out, *request| out.* = request.raw();
    run.report.requests = requests;
    run.report.milestones = run.milestones.items;
    run.report.checks = run.checks.items;
    return run.report;
}

/// Same steps, same documents, same pixels, same requests. Only the port in
/// the Host header may differ, because each run has its own server.
fn agreement(arena: std.mem.Allocator, a: RunReport, b: RunReport) !bool {
    if (!a.complete or !b.complete or a.milestones.len == 0 or a.milestones.len != b.milestones.len or a.requests.len != b.requests.len) return false;
    for (a.milestones, b.milestones) |x, y| {
        inline for (.{ "name", "path", "document_sha256", "frame_sha256", "desktop_sha256" }) |field|
            if (!std.mem.eql(u8, @field(x, field), @field(y, field))) return false;
        if (x.width != y.width or x.height != y.height or x.requests != y.requests) return false;
        if (!std.mem.eql(u8, x.frame_sha256, x.desktop_sha256)) return false;
    }
    for (a.requests, b.requests) |x, y| {
        const host = "Host: 127.0.0.1:{d}\r\n";
        const left = try std.mem.replaceOwned(u8, arena, x, try std.fmt.allocPrint(arena, host, .{a.port}), "Host: 127.0.0.1\r\n");
        const right = try std.mem.replaceOwned(u8, arena, y, try std.fmt.allocPrint(arena, host, .{b.port}), "Host: 127.0.0.1\r\n");
        if (!std.mem.eql(u8, left, right)) return false;
    }
    return true;
}

/// The windows this process started end on their own when its pipes close.
fn endAfterLimit(io: std.Io) void {
    std.Io.sleep(io, .fromSeconds(whole_run_s), .awake) catch return;
    std.debug.print("the proof took longer than {d} s\n", .{whole_run_s});
    std.process.exit(3);
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 4 and args.len != 5) return error.BadArguments;
    const paths: Paths = .{ .window = args[1], .input = args[2], .report = args[3] };
    const min_idle_ms = if (args.len == 5) try std.fmt.parseInt(u32, args[4], 10) * 1000 else 60_000;
    // A crash must not leave an earlier pass behind.
    std.Io.Dir.cwd().deleteFile(init.io, paths.report) catch |err| if (err != error.FileNotFound) return err;
    const limit = try std.Thread.spawn(.{}, endAfterLimit, .{init.io});
    limit.detach();
    win32.usePhysicalPixels();

    const idle_ms = desktop.idleMs();
    const in_use = idle_ms < min_idle_ms;
    var runs: [@typeInfo(Mode).@"enum".field_names.len]RunReport = undefined;
    for (&runs, std.enums.values(Mode)) |*run, mode| {
        run.* = if (in_use) .{ .name = @tagName(mode), .failure = "not started: somebody is using the desktop" } else try execute(init, paths, mode);
    }
    const agree = try agreement(arena, runs[0], runs[1]) and try agreement(arena, runs[1], runs[2]);
    var pass = agree;
    for (runs) |run| pass = pass and run.complete;
    var out: std.Io.Writer.Allocating = .init(arena);
    try std.json.Stringify.value(.{
        .evidence = "OS-injected input / GDI paint",
        .human_testing = false,
        .gpu_present = false,
        .optimize = @tagName(@import("builtin").mode),
        .desktop_idle_ms_at_start = idle_ms,
        .pass = pass,
        .pointer_keyboard_agent_agree = agree,
        .runs = runs,
    }, .{ .whitespace = .indent_2 }, &out.writer);
    try out.writer.writeByte('\n');
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = paths.report, .data = out.written() });
    std.process.exit(if (pass) 0 else 1);
}
