//! Drives the real window with OS-injected input and with agent commands, and
//! compares what each run left on the desktop and on the wire.
//! This is not a human gesture, and the GDI window is not GPU rendering.
//!   proof PILOT INPUT NOTO_REGULAR NOTO_BOLD REPORT
const std = @import("std");
const win32 = @import("win32");
const loopback = @import("loopback.zig");

const typed_text = "cafe & tea+?";
const patience_ms = 30_000;
const frame_width = 420;
const frame_height = 260;

const Box = struct { x: i32 = 0, y: i32 = 0, width: i32 = 0, height: i32 = 0 };

/// Union of every line the pilot and the input process print.
const Line = struct {
    kind: []const u8,
    operation: []const u8 = "",
    input_origin: []const u8 = "",
    revision: u64 = 0,
    surface_nonce: []const u8 = "",
    path: []const u8 = "",
    document_sha256: []const u8 = "",
    field_stable_id: ?[]const u8 = null,
    submitter_stable_id: ?[]const u8 = null,
    value: ?[]const u8 = null,
    focused: bool = false,
    frame_json_sha256: []const u8 = "",
    bgra_sha256: []const u8 = "",
    @"error": ?[]const u8 = null,
    capture_sha256: []const u8 = "",
    capture_attempts: u32 = 0,
    hwnd: usize = 0,
    dpi: u32 = 0,
    field: Box = .{},
    submitter: Box = .{},
    result: []const u8 = "",
};

const Peer = struct {
    io: std.Io,
    arena: std.mem.Allocator,
    child: std.process.Child,
    slots: [256][]const u8 = undefined,
    lines: std.Io.Queue([]const u8) = undefined,

    fn start(io: std.Io, arena: std.mem.Allocator, argv: []const []const u8) !*Peer {
        return startWith(io, arena, argv, .pipe);
    }

    fn startWith(io: std.Io, arena: std.mem.Allocator, argv: []const []const u8, stdin: std.process.SpawnOptions.StdIo) !*Peer {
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
        var buffer: [8192]u8 = undefined;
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

    /// End of input is the only normal way for either process to finish.
    fn finish(self: *Peer) !bool {
        self.closeInput();
        while (self.next(patience_ms)) |_| {} else |err| if (err != error.Closed) return err;
        return (try self.child.wait(self.io)).success();
    }

    fn closeInput(self: *Peer) void {
        if (self.child.stdin) |file| file.close(self.io);
        self.child.stdin = null;
    }
};

const Milestone = struct {
    name: []const u8,
    revision: u64,
    path: []const u8,
    document_sha256: []const u8,
    frame_json_sha256: []const u8,
    bgra_sha256: []const u8,
    desktop_sha256: []const u8,
    requests: usize,

    fn agrees(a: Milestone, b: Milestone) bool {
        inline for (.{ "name", "path", "document_sha256", "frame_json_sha256", "bgra_sha256", "desktop_sha256" }) |name|
            if (!std.mem.eql(u8, @field(a, name), @field(b, name))) return false;
        return a.revision == b.revision and a.requests == b.requests;
    }
};

const RunReport = struct {
    name: []const u8,
    complete: bool = false,
    failure: ?[]const u8 = null,
    activation: []const u8 = "none",
    injected_actions: u32 = 0,
    agent_commands: u32 = 0,
    wrong_targets: u32 = 0,
    retries: u32 = 0,
    confirmed_frames: u32 = 0,
    capture_attempts: u32 = 0,
    dpi: u32 = 0,
    stale_agent_command: ?[]const u8 = null,
    checks: []const []const u8 = &.{},
    milestones: []const Milestone = &.{},
    port: u16 = 0,
    requests: []const []const u8 = &.{},
};

const Paths = struct { pilot: []const u8, input: []const u8, regular: []const u8, bold: []const u8, report: []const u8 };

const Run = struct {
    io: std.Io,
    arena: std.mem.Allocator,
    paths: Paths,
    server: *loopback.Server,
    report: RunReport,
    pilot: *Peer = undefined,
    input: *Peer = undefined,
    window: win32.HWND = undefined,
    field: Box = .{},
    submitter: Box = .{},
    now: Line = .{ .kind = "" },
    confirmed: u64 = 0,
    button_held: bool = false,
    milestones: std.ArrayList(Milestone) = .empty,
    checks: std.ArrayList([]const u8) = .empty,

    fn need(self: *Run, held: bool, what: []const u8) !void {
        if (held) return;
        self.report.failure = what;
        return error.ProofFailed;
    }

    fn open(self: *Run) !void {
        const port = try std.fmt.allocPrint(self.arena, "{d}", .{self.server.port});
        self.pilot = try .start(self.io, self.arena, &.{ self.paths.pilot, port, self.paths.regular, self.paths.bold });
        errdefer self.pilot.child.kill(self.io);
        const opened = try self.pilot.next(patience_ms);
        try self.need(std.mem.eql(u8, opened.kind, "window"), "pilot did not open its window");
        try self.need(opened.dpi == 96, "display scale is not 100%");
        self.report.dpi = opened.dpi;
        self.window = @ptrFromInt(opened.hwnd);
        self.field = opened.field;
        self.submitter = opened.submitter;
        const handle = try std.fmt.allocPrint(self.arena, "{d}", .{opened.hwnd});
        self.input = try .start(self.io, self.arena, &.{ self.paths.input, "drive", handle });
        errdefer self.input.child.kill(self.io);
        try self.record("initial", "semantic-api", null);
        try self.settle();
    }

    fn close(self: *Run) !void {
        try self.need(try self.input.finish(), "input process failed");
        try self.need(try self.pilot.finish(), "pilot did not exit cleanly");
    }

    fn abandon(self: *Run) void {
        // The input process goes first, so it cannot press after the release.
        self.input.child.kill(self.io);
        if (self.button_held) win32.releaseButton() catch {};
        self.pilot.child.kill(self.io);
    }

    fn noteConfirmed(self: *Run, line: Line) !void {
        self.confirmed = line.revision;
        self.report.confirmed_frames += 1;
        self.report.capture_attempts += line.capture_attempts;
        try self.need(std.mem.eql(u8, line.capture_sha256, self.now.bgra_sha256), "confirmed capture differs from the frame");
    }

    /// Takes exactly one state line and insists on its cause and outcome.
    fn record(self: *Run, operation: []const u8, origin: []const u8, refusal: ?[]const u8) !void {
        while (true) {
            const line = try self.pilot.next(patience_ms);
            if (std.mem.eql(u8, line.kind, "confirmed")) {
                try self.noteConfirmed(line);
                continue;
            }
            try self.need(std.mem.eql(u8, line.kind, "state"), "pilot stopped");
            self.now = line;
            try self.need(std.mem.eql(u8, line.operation, operation) and std.mem.eql(u8, line.input_origin, origin), "input from an unexpected source");
            const same = if (refusal) |wanted| (if (line.@"error") |got| std.mem.eql(u8, wanted, got) else false) else line.@"error" == null;
            return self.need(same, if (refusal == null) "input was refused" else "input was not refused as expected");
        }
    }

    /// Waits for the pilot's own confirmation, then reads the desktop again
    /// from this process.
    fn settle(self: *Run) !void {
        while (self.confirmed != self.now.revision) {
            const line = try self.pilot.next(patience_ms);
            try self.need(std.mem.eql(u8, line.kind, "confirmed"), "unexpected pilot output while waiting for the frame");
            try self.noteConfirmed(line);
        }
        try self.need(std.mem.eql(u8, try self.desktop(null), self.now.bgra_sha256), "desktop differs from the confirmed frame");
    }

    fn desktop(self: *Run, save_as: ?[]const u8) ![]const u8 {
        const pixels = try self.arena.alloc(win32.Pixel, frame_width * frame_height);
        try win32.captureClient(self.window, frame_width, frame_height, pixels);
        if (save_as) |name| try self.saveBitmap(name, pixels);
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(std.mem.sliceAsBytes(pixels), &digest, .{});
        return self.arena.dupe(u8, &std.fmt.bytesToHex(digest, .lower));
    }

    fn saveBitmap(self: *Run, name: []const u8, pixels: []const win32.Pixel) !void {
        var header: [54]u8 = @splat(0);
        header[0..2].* = "BM".*;
        const bytes = std.mem.sliceAsBytes(pixels);
        inline for (.{ .{ 2, 54 + bytes.len }, .{ 10, 54 }, .{ 14, 40 }, .{ 18, frame_width } }) |field|
            std.mem.writeInt(u32, header[field[0]..][0..4], @intCast(field[1]), .little);
        std.mem.writeInt(i32, header[22..26], -frame_height, .little);
        header[26] = 1;
        header[28] = 32;
        const path = try std.fmt.allocPrint(self.arena, "{s}.{s}-{s}.bmp", .{ self.paths.report, self.report.name, name });
        try std.Io.Dir.cwd().writeFile(self.io, .{ .sub_path = path, .data = try std.mem.concat(self.arena, u8, &.{ &header, bytes }) });
    }

    /// Nothing is sent when another window owns the target, so a retry cannot
    /// repeat an action. A misplaced release is the exception: it ends the run.
    fn inject(self: *Run, order: []const u8, operation: []const u8, refusal: ?[]const u8) !void {
        const down = std.mem.startsWith(u8, order, "down");
        var tries: u32 = 0;
        while (true) : (tries += 1) {
            // Set before sending, so a lost reply still releases the button.
            if (down) self.button_held = true;
            try self.input.send(order);
            const reply = try self.input.next(patience_ms);
            if (std.mem.eql(u8, reply.result, "sent")) break;
            if (down) self.button_held = false;
            self.report.wrong_targets += 1;
            try self.need(tries < 5 and !self.button_held, "another window owned the input target");
            self.report.retries += 1;
            try std.Io.sleep(self.io, .fromMilliseconds(200), .awake);
        }
        self.report.injected_actions += 1;
        if (std.mem.startsWith(u8, order, "up")) self.button_held = false;
        try self.record(operation, "os-injected-input", refusal);
    }

    fn point(self: *Run, verb: []const u8, x: i32, y: i32, refusal: ?[]const u8) !void {
        const operation = if (std.mem.eql(u8, verb, "down")) "pointer_down" else "pointer_up";
        try self.inject(try std.fmt.allocPrint(self.arena, "{s} {d} {d}", .{ verb, x, y }), operation, refusal);
    }

    fn press(self: *Run, verb: []const u8, box: Box, refusal: ?[]const u8) !void {
        try self.point(verb, box.x + @divTrunc(box.width, 2), box.y + @divTrunc(box.height, 2), refusal);
    }

    fn click(self: *Run, box: Box) !void {
        try self.press("down", box, null);
        try self.press("up", box, null);
        try self.settle();
    }

    fn key(self: *Run, order: []const u8, operation: []const u8) !void {
        try self.inject(order, operation, null);
        try self.settle();
    }

    fn character(self: *Run, byte: u8, refusal: ?[]const u8) !void {
        try self.inject(try std.fmt.allocPrint(self.arena, "character {d}", .{byte}), "text", refusal);
    }

    /// A click on empty page area is the fallback when Windows will not hand
    /// the foreground to a background process.
    fn takeKeyboard(self: *Run) !void {
        try self.input.send("activate");
        const reply = try self.input.next(patience_ms);
        self.report.activation = "foreground request";
        if (std.mem.eql(u8, reply.result, "sent")) return;
        self.report.activation = "click on empty page area";
        try self.point("down", frame_width - 20, frame_height - 20, null);
        try self.point("up", frame_width - 20, frame_height - 20, null);
        try self.need(self.now.revision == 1, "activation changed the page");
    }

    const Lease = struct { command: []const u8, revision: u64, nonce: []const u8, stable_id: ?[]const u8 = null, value: ?[]const u8 = null };

    fn agent(self: *Run, lease: Lease, refusal: ?[]const u8) !void {
        try self.pilot.send(try std.json.Stringify.valueAlloc(self.arena, lease, .{ .emit_null_optional_fields = false }));
        self.report.agent_commands += 1;
        try self.record("agent", "semantic-api", refusal);
    }

    fn command(self: *Run, name: []const u8, id: ?[]const u8, value: ?[]const u8) !void {
        try self.agent(.{ .command = name, .revision = self.now.revision, .nonce = self.now.surface_nonce, .stable_id = id, .value = value }, null);
        try self.settle();
    }

    fn milestone(self: *Run, name: []const u8, path: []const u8, value: ?[]const u8, requests: usize) !void {
        const same_value = if (value) |wanted| (if (self.now.value) |got| std.mem.eql(u8, wanted, got) else false) else self.now.value == null;
        try self.need(same_value and std.mem.eql(u8, self.now.path, path), "page or field value is wrong");
        try self.need(self.server.exact(requests), "requests differ from the expected GETs");
        try self.milestones.append(self.arena, .{
            .name = name,
            .revision = self.now.revision,
            .path = self.now.path,
            .document_sha256 = self.now.document_sha256,
            .frame_json_sha256 = self.now.frame_json_sha256,
            .bgra_sha256 = self.now.bgra_sha256,
            .desktop_sha256 = try self.desktop(name),
            .requests = requests,
        });
    }

    fn passed(self: *Run, what: []const u8) !void {
        try self.checks.append(self.arena, what);
    }

    /// Submits with the lease from before the text was typed.
    fn staleAgent(self: *Run, old: Line) !void {
        const before = self.now;
        const desktop_before = try self.desktop(null);
        const requests = self.server.seen();
        try self.agent(.{ .command = "submit", .revision = old.revision, .nonce = old.surface_nonce, .stable_id = old.submitter_stable_id }, "StaleReference");
        inline for (.{ "path", "document_sha256", "frame_json_sha256", "bgra_sha256" }) |name|
            try self.need(std.mem.eql(u8, @field(before, name), @field(self.now, name)), "stale command changed the page");
        try self.need(before.revision == self.now.revision and before.focused == self.now.focused and
            std.mem.eql(u8, before.value.?, self.now.value.?), "stale command changed state");
        if (self.pilot.next(300)) |_| try self.need(false, "stale command published a frame") else |err| if (err != error.Timeout) return err;
        try self.need(std.mem.eql(u8, desktop_before, try self.desktop(null)), "stale command changed the desktop");
        try self.need(self.server.seen() == requests, "stale command sent a request");
        self.report.stale_agent_command = "refused: StaleReference; state, frame, desktop and requests unchanged";
    }

    fn journey(self: *Run, mode: enum { pointer, keyboard, agent }) !void {
        try self.milestone("loaded", "/start", "", 2);
        switch (mode) {
            .pointer => try self.click(self.field),
            .keyboard => {
                try self.takeKeyboard();
                try self.key("tab", "focus_next");
            },
            .agent => try self.command("focus", self.now.field_stable_id, null),
        }
        try self.need(self.now.focused and self.now.revision == 2, "field did not take focus");
        const old = self.now;
        for (typed_text, 1..) |byte, length| {
            if (mode == .agent) {
                try self.command("fill", self.now.field_stable_id, typed_text[0..length]);
            } else {
                try self.character(byte, null);
                try self.settle();
            }
            try self.need(std.mem.eql(u8, self.now.value.?, typed_text[0..length]), "typed text is wrong");
        }
        try self.milestone("typed", "/start", typed_text, 2);
        try self.staleAgent(old);
        switch (mode) {
            .pointer => try self.click(self.submitter),
            .keyboard => try self.key("enter", "enter"),
            .agent => try self.command("submit", self.now.submitter_stable_id, null),
        }
        try self.milestone("submitted", loopback.result_target, null, 4);
        if (mode == .agent) try self.command("back", null, null) else try self.key("back", "back");
        try self.milestone("back", "/start", typed_text, 6);
        if (mode == .agent) try self.command("forward", null, null) else try self.key("forward", "forward");
        try self.milestone("forward", loopback.result_target, null, 8);
    }

    fn refusals(self: *Run) !void {
        try self.press("down", self.field, null);
        try self.press("up", self.submitter, null);
        try self.need(self.now.revision == 1 and !self.now.focused, "release on another control activated it");
        try self.passed("press on the field, release on the button: nothing activated");

        try self.press("down", self.field, null);
        try self.command("focus", self.now.field_stable_id, null);
        try self.press("up", self.field, "StaleReference");
        try self.need(self.now.revision == 2, "release after an agent change was applied");
        try self.passed("agent change between press and release: release refused");

        {
            const layered = try self.cover("layered");
            errdefer layered.child.kill(self.io);
            try self.coveredAgent();
            try self.need(self.now.revision == 2 and self.now.value.?.len == 0, "agent command was applied under a layered window");
            try self.need(try layered.finish(), "layered cover process failed");
            try self.settle();
            try self.passed("layered cover, frame confirmed earlier: agent command refused");
        }

        const cover_window = try self.cover("cover");
        errdefer cover_window.child.kill(self.io);
        try self.coveredAgent();
        try self.need(self.now.revision == 2 and self.now.value.?.len == 0, "agent command was applied to a covered frame");
        // A person can still type into a covered window that has the keyboard.
        try self.character('x', null);
        try self.need(self.now.revision == 3, "input stamped with the last confirmed frame was not applied");
        if (self.pilot.next(1000)) |_| try self.need(false, "a covered frame was reported as confirmed") else |err| if (err != error.Timeout) return err;
        try self.character('y', "StaleReference");
        try self.need(self.now.revision == 3 and std.mem.eql(u8, self.now.value.?, "x"), "input for an unconfirmed frame was applied");
        try self.coveredAgent();
        try self.need(self.now.revision == 3 and std.mem.eql(u8, self.now.value.?, "x"), "agent command was applied to an unconfirmed frame");
        try self.need(try cover_window.finish(), "cover process failed");
        try self.settle();
        try self.key("backspace", "backspace");
        try self.need(self.now.revision == 4 and self.now.value.?.len == 0, "input did not resume after uncovering");
        try self.command("fill", self.now.field_stable_id, "z");
        try self.need(self.now.revision == 5 and std.mem.eql(u8, self.now.value.?, "z"), "agent did not resume after uncovering");
        // A bare WM_CHAR, with no key press behind it.
        try self.need(win32.PostMessageW(self.window, 0x0102, '!', 0) != 0, "could not post a character");
        try self.record("text", "untagged-window-input", null);
        try self.settle();
        try self.need(self.server.exact(2), "refusal checks sent a request");
        try self.passed("character with no key press: not labelled as injected");
        try self.passed("covered window, frame confirmed earlier: agent command refused, typed key accepted");
        try self.passed("covered window, frame never confirmed: agent command and typed key refused, both resumed once visible");
    }

    fn cover(self: *Run, kind: []const u8) !*Peer {
        const at = try win32.clientOrigin(self.window);
        var words: [4][]const u8 = undefined;
        for (&words, [_]i32{ at.x, at.y, frame_width, frame_height }) |*word, value| word.* = try std.fmt.allocPrint(self.arena, "{d}", .{value});
        const hiding = try Peer.start(self.io, self.arena, &.{ self.paths.input, kind, words[0], words[1], words[2], words[3] });
        errdefer hiding.child.kill(self.io);
        try self.need(std.mem.eql(u8, (try hiding.next(patience_ms)).kind, "covered"), "cover window did not appear");
        return hiding;
    }

    /// The pilot's command input is a file this process keeps locked, so its
    /// first read fails.
    fn unreadable(self: *Run) !void {
        const path = try std.fmt.allocPrint(self.arena, "{s}.unreadable", .{self.paths.report});
        const file = try std.Io.Dir.cwd().createFile(self.io, path, .{ .lock = .exclusive });
        defer std.Io.Dir.cwd().deleteFile(self.io, path) catch {};
        defer file.close(self.io);
        try file.writeStreamingAll(self.io, "\n");
        const port = try std.fmt.allocPrint(self.arena, "{d}", .{self.server.port});
        const pilot = try Peer.startWith(self.io, self.arena, &.{ self.paths.pilot, port, self.paths.regular, self.paths.bold }, .{ .file = file });
        errdefer pilot.child.kill(self.io);
        var reason: ?[]const u8 = null;
        while (pilot.next(patience_ms)) |line| {
            if (std.mem.eql(u8, line.kind, "failed")) reason = line.@"error";
        } else |err| if (err != error.Closed) return err;
        try self.need(!(try pilot.child.wait(self.io)).success(), "pilot exited as success after a failed read");
        try self.need(reason != null, "pilot gave no reason for a failed read");
        try self.passed(try std.fmt.allocPrint(self.arena, "unreadable command input: nonzero exit, reason {s}", .{reason.?}));
    }

    /// The lease is current, so only the cover can cause this refusal.
    fn coveredAgent(self: *Run) !void {
        try self.agent(.{ .command = "fill", .revision = self.now.revision, .nonce = self.now.surface_nonce, .stable_id = self.now.field_stable_id, .value = "agent" }, "FrameNotVisible");
    }
};

const Mode = enum { pointer, keyboard, agent, refusals, unreadable };

fn perform(run: *Run, mode: Mode) !void {
    if (mode == .unreadable) return run.unreadable();
    try run.open();
    errdefer run.abandon();
    switch (mode) {
        .pointer => try run.journey(.pointer),
        .keyboard => try run.journey(.keyboard),
        .agent => try run.journey(.agent),
        .refusals => try run.refusals(),
        .unreadable => unreachable,
    }
    try run.close();
}

fn execute(init: std.process.Init, paths: Paths, mode: Mode) !RunReport {
    const arena = init.arena.allocator();
    const server = try arena.create(loopback.Server);
    try server.start(init.io);
    var run: Run = .{ .io = init.io, .arena = arena, .paths = paths, .server = server, .report = .{ .name = @tagName(mode), .port = server.port } };
    if (perform(&run, mode)) |_| {
        run.report.complete = true;
    } else |err| if (run.report.failure == null) {
        run.report.failure = @errorName(err);
    }
    server.stop();
    // Counted again now that nothing more can arrive.
    if (run.report.complete and !server.exact(switch (mode) {
        .pointer, .keyboard, .agent => loopback.expected_targets.len,
        .refusals, .unreadable => 2,
    })) {
        run.report.complete = false;
        run.report.failure = "requests at the end differ from the expected GETs";
    }
    const requests = try arena.alloc([]const u8, server.count);
    for (requests, server.requests[0..server.count]) |*out, *request| out.* = request.raw();
    run.report.requests = requests;
    run.report.milestones = run.milestones.items;
    run.report.checks = run.checks.items;
    return run.report;
}

fn agreement(a: RunReport, b: RunReport) bool {
    if (!a.complete or !b.complete or a.milestones.len != 5 or b.milestones.len != 5) return false;
    for (a.milestones, b.milestones) |x, y| if (!x.agrees(y)) return false;
    if (a.requests.len != b.requests.len) return false;
    for (a.requests, b.requests) |x, y| if (!loopback.sameRequest(x, a.port, y, b.port)) return false;
    return true;
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 6) return error.BadArguments;
    const paths: Paths = .{ .pilot = args[1], .input = args[2], .regular = args[3], .bold = args[4], .report = args[5] };
    // A crash must not leave an earlier pass behind.
    std.Io.Dir.cwd().deleteFile(init.io, paths.report) catch |err| if (err != error.FileNotFound) return err;
    win32.usePhysicalPixels();
    var runs: [5]RunReport = undefined;
    for (&runs, [_]Mode{ .pointer, .keyboard, .agent, .refusals, .unreadable }) |*run, mode| run.* = try execute(init, paths, mode);
    const agree = agreement(runs[0], runs[1]) and agreement(runs[1], runs[2]);
    const pass = agree and runs[3].complete and runs[4].complete;
    var out: std.Io.Writer.Allocating = .init(arena);
    try std.json.Stringify.value(.{
        .evidence = "OS-injected input",
        .human_gesture = false,
        .presentation = "GDI window read back from the desktop; not GPU rendering",
        .pass = pass,
        .pointer_keyboard_agent_agree = agree,
        .runs = runs,
    }, .{ .whitespace = .indent_2 }, &out.writer);
    try out.writer.writeByte('\n');
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = paths.report, .data = out.written() });
    std.process.exit(if (pass) 0 else 1);
}
