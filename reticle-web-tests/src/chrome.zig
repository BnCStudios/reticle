//! Runs tests in the pinned Chrome through the DevTools pipe. Every test gets
//! a browser context of its own. The sandbox stays on.

const std = @import("std");
const web_tests = @import("web_tests");
const paired = @import("paired");
const launch = @import("launch");

const results = web_tests.results;
const urls = web_tests.urls;
const Test = web_tests.plan.Test;
const Record = results.Record;
const Session = paired.session.Session;
const NoParams = paired.session.NoParams;
const stringAt = paired.session.stringAt;

pub const Chrome = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    /// Names the open, verified executable.
    exe: []const u8,
    /// For profiles and stderr, private to the calling worker.
    scratch: []const u8,
    /// Where fontconfig finds the installed fonts and Ahem.
    fonts_file: []const u8,
    ports: [2]u16,
    launches: usize = 0,
    process_arena: std.heap.ArenaAllocator,
    /// Holds the session between two tests.
    between: std.heap.ArenaAllocator,
    process: ?*launch.Process = null,
    session: Session = undefined,

    // State of the current test.
    printed: ?[]const u8 = null,
    crashed: bool = false,

    pub fn stop(self: *Chrome) void {
        self.end();
        self.process_arena.deinit();
        self.between.deinit();
    }

    fn end(self: *Chrome) void {
        if (self.process) |p| p.kill();
        self.process = null;
        _ = self.process_arena.reset(.free_all);
    }

    /// Between two calls the session lies in `between`, so that `arena` may be
    /// reset after each.
    pub fn run(self: *Chrome, arena: std.mem.Allocator, t: Test) !Record {
        if (self.process != null) try self.session.moveTo(arena);
        self.printed = null;
        self.crashed = false;
        const record = try self.outcomeOf(arena, t);
        if (self.process != null) {
            _ = self.between.reset(.retain_capacity);
            try self.session.moveTo(self.between.allocator());
        }
        return record;
    }

    fn outcomeOf(self: *Chrome, arena: std.mem.Allocator, t: Test) !Record {
        return self.attempt(arena, t) catch |err| {
            if (err == error.OutOfMemory or err == error.WrongChromeVersion or err == error.ChromeDidNotStart) return err;
            self.end();
            const timed_out = err == error.Timeout;
            return .{
                .url = t.url,
                .kind = t.kind,
                .outcome = if (timed_out) .timeout else if (self.crashed or err == error.PeerClosed) .crash else .fail,
                .reason = if (timed_out) "no answer from the page" else try std.fmt.allocPrint(arena, "runner: {s}", .{@errorName(err)}),
            };
        };
    }

    fn start(self: *Chrome, arena: std.mem.Allocator) !void {
        self.launches += 1;
        const stable = self.process_arena.allocator();
        const profile = try std.fmt.allocPrint(stable, "--user-data-dir={s}/profile-{d}", .{ self.scratch, self.launches });
        // Only the test server exists. Chrome sees upstream's port numbers.
        const rules = try std.fmt.allocPrint(stable, "--host-resolver-rules=MAP nonexistent.* ~NOTFOUND, MAP *:8000 127.0.0.1:{d}, MAP *:8001 127.0.0.1:{d}, MAP * ~NOTFOUND", .{ self.ports[0], self.ports[1] });
        const flags = try std.mem.concat(stable, []const u8, &.{ &paired.chrome.flags, &.{ "--disable-popup-blocking", "--autoplay-policy=no-user-gesture-required", profile, rules } });
        const stderr = try std.Io.Dir.cwd().createFile(self.io, try std.fmt.allocPrint(stable, "{s}/chrome.stderr", .{self.scratch}), .{});
        defer stderr.close(self.io);
        const prefix = [_][]const u8{ "/usr/bin/env", try std.fmt.allocPrint(stable, "FONTCONFIG_FILE={s}", .{self.fonts_file}) };
        self.process = try launch.Process.startUnder(stable, self.io, &prefix, self.exe, flags, stderr);
        self.session = .init(arena, self.process.?.link());
        self.session.listener = .{ .ctx = self, .eventFn = onEvent };
        const version = self.call("Browser.getVersion", NoParams{}) catch return error.ChromeDidNotStart;
        try paired.chrome.requirePinned(stringAt(version, &.{"product"}) orelse return error.BadReply);
    }

    fn call(self: *Chrome, method: []const u8, params: anytype) !std.json.Value {
        const reply = try self.session.call(method, params);
        if (self.crashed) return error.PageCrashed;
        return switch (reply) {
            .result => |value| value,
            .failure => error.RequestRefused,
        };
    }

    fn onEvent(ctx: *anyopaque, session: *Session, method: []const u8, params: std.json.Value) anyerror!void {
        const self: *Chrome = @ptrCast(@alignCast(ctx));
        if (std.mem.eql(u8, method, "Runtime.consoleAPICalled")) {
            const arguments = paired.session.field(params, "args") orelse return;
            if (arguments != .array or arguments.array.items.len == 0) return;
            const text = stringAt(arguments.array.items[0], &.{"value"}) orelse return;
            if (self.printed == null) self.printed = std.mem.cutPrefix(u8, text, results.console_prefix);
        } else if (std.mem.eql(u8, method, "Inspector.targetCrashed")) {
            self.crashed = true;
        } else if (std.mem.eql(u8, method, "Page.javascriptDialogOpening")) {
            _ = try session.send("Page.handleJavaScriptDialog", .{ .accept = true });
        }
    }

    fn attempt(self: *Chrome, arena: std.mem.Allocator, t: Test) !Record {
        if (self.process == null) try self.start(arena);
        const process = self.process.?;
        process.reply_timeout = .fromSeconds(30);
        self.session.session_id = null;
        const context = stringAt(try self.call("Target.createBrowserContext", .{ .disposeOnDetach = true }), &.{"browserContextId"}) orelse return error.BadReply;
        const target = stringAt(try self.call("Target.createTarget", .{ .url = "about:blank", .browserContextId = context }), &.{"targetId"}) orelse return error.BadReply;
        self.session.session_id = stringAt(try self.call("Target.attachToTarget", .{ .targetId = target, .flatten = true }), &.{"sessionId"}) orelse return error.BadReply;
        _ = try self.call("Page.enable", NoParams{});
        _ = try self.call("Runtime.enable", NoParams{});
        _ = try self.call("Inspector.enable", NoParams{});
        _ = try self.call("Emulation.setFocusEmulationEnabled", .{ .enabled = true });
        _ = try self.call("Emulation.setDeviceMetricsOverride", .{
            .width = web_tests.reference.viewport[0],
            .height = web_tests.reference.viewport[1],
            .deviceScaleFactor = 1,
            .mobile = false,
        });
        const seconds: i64 = if (t.long) 65 else 15;
        process.reply_timeout = .fromSeconds(seconds);
        const record = switch (t.kind) {
            .testharness => try self.runHarness(arena, t, seconds),
            .reftest => try self.runReference(arena, t),
            .crashtest => blk: {
                try self.settle(arena, t.url, .crashtest);
                break :blk Record{ .url = t.url, .kind = t.kind, .outcome = .pass };
            },
            .print, .manual => unreachable,
        };
        self.session.session_id = null;
        _ = try self.call("Target.disposeBrowserContext", .{ .browserContextId = context });
        return record;
    }

    fn runHarness(self: *Chrome, arena: std.mem.Allocator, t: Test, seconds: i64) !Record {
        try self.navigate(arena, t.url);
        const began: std.Io.Timestamp = .now(self.io, .awake);
        const text = while (true) {
            if (self.printed) |text| break text;
            if (began.untilNow(self.io, .awake).toMilliseconds() > seconds * 1000) return .{ .url = t.url, .kind = t.kind, .outcome = .timeout, .reason = "no result" };
            // Events arrive while a reply is awaited. The page may be between
            // two documents, which is no failure.
            _ = self.call("Runtime.evaluate", .{ .expression = "0" }) catch |err| if (err != error.RequestRefused) return err;
            if (self.printed == null) try self.io.sleep(.fromMilliseconds(5), .awake);
        };
        return results.fromHarness(arena, t, text);
    }

    fn runReference(self: *Chrome, arena: std.mem.Allocator, t: Test) !Record {
        var shots: Shots = .{ .chrome = self, .arena = arena };
        const pixels = try shots.take(t.url);
        const judgement = try web_tests.reference.judge(arena, pixels, t.references, &shots);
        return .{
            .url = t.url,
            .kind = t.kind,
            .outcome = if (judgement.pass) .pass else .fail,
            .reason = judgement.reason,
            .blank = judgement.pass and web_tests.reference.isPlain(pixels),
        };
    }

    const Shots = struct {
        chrome: *Chrome,
        arena: std.mem.Allocator,

        pub fn take(self: *Shots, url: []const u8) ![]const u8 {
            try self.chrome.settle(self.arena, url, .reftest);
            const reply = try self.chrome.call("Page.captureScreenshot", .{ .format = "png", .optimizeForSpeed = true });
            const encoded = stringAt(reply, &.{"data"}) orelse return error.BadReply;
            const decoder = std.base64.standard.Decoder;
            const bytes = try self.arena.alloc(u8, try decoder.calcSizeForSlice(encoded));
            try decoder.decode(bytes, encoded);
            const image = try paired.png.decode(self.arena, bytes);
            if (image.width != web_tests.reference.viewport[0] or image.height != web_tests.reference.viewport[1]) return error.WrongPictureSize;
            return image.rgba;
        }
    };

    fn navigate(self: *Chrome, arena: std.mem.Allocator, url: []const u8) !void {
        const address = if (url[0] == '/') try std.mem.concat(arena, u8, &.{ urls.origin, url }) else url;
        const reply = try self.call("Page.navigate", .{ .url = address });
        if (stringAt(reply, &.{"errorText"}) != null) return error.NavigationFailed;
    }

    /// Opens a page and waits until upstream's runner would take its picture.
    fn settle(self: *Chrome, arena: std.mem.Allocator, url: []const u8, kind: web_tests.plan.Kind) !void {
        try self.navigate(arena, url);
        const expression = try std.fmt.allocPrint(arena, "({s})({f})", .{ wait_script, std.json.fmt(kind.waitClasses(), .{}) });
        const reply = try self.call("Runtime.evaluate", .{ .expression = expression, .awaitPromise = true });
        if (paired.session.field(reply, "exceptionDetails") != null) return error.WaitScriptFailed;
    }
};

const wait_script =
    \\function (waitClasses) { return new Promise(function (resolve) {
    \\  var root = document.documentElement, observer = null;
    \\  function loaded() { document.fonts.ready.then(painted); }
    \\  function painted() { requestAnimationFrame(function () { requestAnimationFrame(check); }); }
    \\  function check() {
    \\    if (root && waitClasses.some(function (name) { return root.classList.contains(name); })) {
    \\      if (observer === null) {
    \\        observer = new MutationObserver(painted);
    \\        observer.observe(root, { attributes: true });
    \\        root.dispatchEvent(new Event("TestRendered", { bubbles: true }));
    \\      }
    \\      return;
    \\    }
    \\    if (observer !== null) observer.disconnect();
    \\    resolve();
    \\  }
    \\  if (document.readyState !== "complete") addEventListener("load", loaded, { once: true });
    \\  else loaded();
    \\}); }
;
