//! Runs one test in our engine. Time is the engine's own clock, so a result
//! does not depend on how fast the machine is.
//!
//! As the host of the engine, this answers what a page and its frames ask for. `@import` and
//! fonts get nothing.

const std = @import("std");
const web_tests = @import("web_tests");
const engine_mod = @import("engine");
const dom_runtime = @import("dom_runtime");

const results = web_tests.results;
const urls = web_tests.urls;
const Test = web_tests.plan.Test;
const Record = results.Record;

/// Whatever limits a page in the browser limits it here. Only the console takes
/// longer messages, because the results come through it.
const limits: engine_mod.EngineLimits = .{ .max_console_message_bytes = 64 << 20 };

const step_ms = 16;
/// What testharness.js and upstream's runner allow a page.
const usual_ms = 10_000;
const long_ms = 60_000;

/// An answer that upstream sends slowly.
const Late = struct {
    due: u32,
    answer: union(enum) {
        load: struct { id: u64, answer: engine_mod.loads.Answer },
        /// Null when there is none.
        fetch: struct { id: u64, answer: ?engine_mod.FetchAnswer },
    },
};

pub const Host = struct {
    gpa: std.mem.Allocator,
    /// Holds results and what pages are made of.
    arena: std.mem.Allocator,
    files: web_tests.Files,
    fonts: ?*engine_mod.FontLibrary = null,
    serial: u64 = 0,
    /// For the page that runs now.
    late: std.ArrayList(Late) = .empty,
    clock: u32 = 0,
    /// Of the test page itself, not of a reference.
    url: []const u8 = "",
    wait_classes: []const []const u8 = &.{},
    first_error: ?[]const u8 = null,
    time_ms: u32 = usual_ms,
    random: std.Random.Xoshiro256 = .init(0),

    pub fn run(self: *Host, t: Test) !Record {
        self.time_ms = if (t.long) long_ms else usual_ms;
        self.url = t.url;
        self.wait_classes = t.kind.waitClasses();
        var record = switch (t.kind) {
            .testharness => try self.runHarness(t),
            .reftest => try self.runReference(t),
            .crashtest => try self.runCrash(t),
            .print, .manual => unreachable,
        };
        record.uncaught = self.first_error;
        return record;
    }

    fn failed(self: *Host, t: Test, comptime what: []const u8, err: anyerror) !Record {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return .{ .url = t.url, .kind = t.kind, .outcome = .fail, .reason = try std.fmt.allocPrint(self.arena, what ++ ": {s}", .{@errorName(err)}) };
    }

    fn runHarness(self: *Host, t: Test) !Record {
        self.serial = 0;
        var engine = self.open(t.url) catch |err| return self.failed(t, "load", err);
        defer engine.deinit();
        var waited: u32 = 0;
        // A little more than the page's own limit, which should end it first.
        const text = while (true) : (waited += step_ms) {
            if (printed(&engine)) |text| break text;
            if (waited > self.time_ms + 1000 or isIdle(&engine)) break null;
            self.step(&engine) catch |err| return self.failed(t, "run", err);
        };
        const counts = !t.allows_uncaught or text == null;
        var record: Record = if (text) |found|
            try results.fromHarness(self.arena, t, found)
        else
            .{ .url = t.url, .kind = t.kind, .outcome = .timeout, .reason = "no result" };
        // testharness.js learns of such an error from the window's `error`
        // event and then counts the page as failed.
        if (counts) if (uncaught(&engine)) |message| {
            if (!t.allows_uncaught) record.outcome = .fail;
            record.reason = try std.fmt.allocPrint(self.arena, "uncaught: {s}", .{try results.clip(self.arena, message)});
        };
        return record;
    }

    fn runReference(self: *Host, t: Test) !Record {
        const pixels = self.take(t.url) catch |err| return self.unfinished(t, err);
        const judgement = web_tests.reference.judge(self.arena, pixels, t.references, self) catch |err| return self.unfinished(t, err);
        return .{
            .url = t.url,
            .kind = t.kind,
            .outcome = if (judgement.pass) .pass else .fail,
            .reason = judgement.reason,
            .blank = judgement.pass and web_tests.reference.isPlain(pixels),
        };
    }

    fn runCrash(self: *Host, t: Test) !Record {
        _ = self.take(t.url) catch |err| return self.unfinished(t, err);
        return .{ .url = t.url, .kind = t.kind, .outcome = .pass };
    }

    fn unfinished(self: *Host, t: Test, err: anyerror) !Record {
        if (err != error.StillWaiting) return self.failed(t, "page", err);
        return .{ .url = t.url, .kind = t.kind, .outcome = .timeout, .reason = "the page still asks to wait" };
    }

    /// The picture of a page once it no longer asks to wait.
    pub fn take(self: *Host, url: []const u8) ![]const u8 {
        var engine = try self.open(url);
        defer engine.deinit();
        defer if (std.mem.eql(u8, url, self.url)) if (uncaught(&engine)) |message| {
            self.first_error = results.clip(self.arena, message) catch null;
        };
        // Chrome's picture is taken two frames after loading.
        _ = try engine.tickTimers(2 * step_ms);
        var waited: u32 = 0;
        while (self.isWaiting(&engine) or self.late.items.len > 0) : (waited += step_ms) {
            if (waited == 0) _ = engine.evalJs("document.documentElement.dispatchEvent(new Event('TestRendered', { bubbles: true }))") catch |err| if (err == error.OutOfMemory) return err;
            if (waited > self.time_ms) return error.StillWaiting;
            try self.step(&engine);
        }
        const pixels = try engine.renderRgba(self.gpa);
        defer self.gpa.free(pixels);
        return self.arena.dupe(u8, pixels);
    }

    fn open(self: *Host, url: []const u8) !engine_mod.BrowserEngine {
        var text: []const u8 = "<!doctype html>";
        var kind: dom_runtime.documents.Type = .html;
        var policy: ?[]const u8 = null;
        var encoding: @FieldType(engine_mod.DocumentText, "encoding") = .utf8;
        if (!std.mem.eql(u8, url, "about:blank")) {
            const response = try self.request(url) orelse return error.NotFound;
            policy = response.header("content-security-policy");
            const content_type = response.header("content-type");
            kind = .ofContentType(content_type);
            const read: engine_mod.DocumentText = try .read(self.arena, response.body, content_type orelse "", .windows1252);
            text = read.text;
            encoding = read.encoding;
        }
        const Dom = dom_runtime.Dom;
        var dom = if (kind == .html) try Dom.loadHtml(self.gpa, text, limits.dom) else try Dom.loadXml(self.gpa, text, kind, limits.dom);
        var given = false;
        errdefer if (!given) dom.deinit();

        var engine: engine_mod.BrowserEngine = try .init(self.gpa, .{
            .viewport_width = web_tests.reference.viewport[0],
            .viewport_height = web_tests.reference.viewport[1],
            .fonts = self.fonts,
            .loader = .{ .ctx = self, .load = load },
            .fetcher = .{ .ctx = self, .start = fetch },
            .entropy = .{ .ctx = self, .fill = fillRandomly },
            .limits = limits,
        });
        errdefer engine.deinit();
        given = true;
        const address = if (url[0] == '/') try std.mem.concat(self.arena, u8, &.{ urls.origin, url }) else url;
        self.late.clearRetainingCapacity();
        self.random = .init(0);
        self.clock = 0;
        try engine.loadDocumentFromDom(address, dom, text.len, policy, encoding);
        try engine.flushPendingNavigation();
        return engine;
    }

    /// The same for every run, so that results do not change by themselves.
    fn fillRandomly(ctx: *anyopaque, out: []u8) anyerror!void {
        const self: *Host = @ptrCast(@alignCast(ctx));
        self.random.random().bytes(out);
    }

    /// Gives the engine what the page asks for while it runs.
    fn load(ctx: ?*anyopaque, asked: engine_mod.loads.Request) anyerror!engine_mod.loads.Reply {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        const response = try self.answerTo(.{ .target = asked.url, .method = @tagName(asked.method) }) orelse return .failed;
        const answer: engine_mod.loads.Answer = .{ .status = response.status, .headers = try self.headersOf(response), .body = response.body };
        if (response.delay_ms == 0 or asked.is_blocking) return .{ .answer = answer };
        try self.late.append(self.arena, .{ .due = self.clock + response.delay_ms, .answer = .{ .load = .{ .id = asked.id, .answer = answer } } });
        return .later;
    }

    /// The same for `fetch` and `XMLHttpRequest`, which always wait.
    fn fetch(ctx: ?*anyopaque, asked: engine_mod.FetchRequest) anyerror!void {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        const headers = try self.arena.alloc(web_tests.respond.Header, asked.headers.len);
        for (asked.headers, headers) |from, *to| to.* = .{ .name = try self.arena.dupe(u8, from.name), .value = try self.arena.dupe(u8, from.value) };
        const url = try self.arena.dupe(u8, asked.url);
        const response = try self.answerTo(.{ .target = url, .method = asked.method, .headers = headers });
        try self.late.append(self.arena, .{
            .due = self.clock + if (response) |known| known.delay_ms else 0,
            .answer = .{ .fetch = .{ .id = asked.id, .answer = if (response) |known| .{
                .status = known.status,
                .status_text = known.reason,
                .headers = try self.headersOf(known),
                .body = known.body,
            } else null } },
        });
    }

    fn headersOf(self: *Host, response: Response) ![]const engine_mod.FetchHeader {
        const headers = try self.arena.alloc(engine_mod.FetchHeader, response.headers.len);
        for (response.headers, headers) |from, *to| to.* = .{ .name = from.name, .value = from.value };
        return headers;
    }

    /// Lets time pass, and what upstream sends slowly come.
    fn step(self: *Host, engine: *engine_mod.BrowserEngine) !void {
        self.clock += step_ms;
        var i: usize = 0;
        while (i < self.late.items.len) {
            if (self.late.items[i].due > self.clock) {
                i += 1;
                continue;
            }
            const late = self.late.orderedRemove(i);
            switch (late.answer) {
                .load => |known| try engine.finishLoad(known.id, known.answer),
                .fetch => |known| try engine.finishFetch(known.id, known.answer),
            }
        }
        _ = try engine.tickTimers(step_ms);
    }

    fn isWaiting(self: *const Host, engine: *engine_mod.BrowserEngine) bool {
        const dom = engine.dom();
        var root = dom.get(dom.root).?.first_child;
        while (dom.get(root)) |n| : (root = n.next_sibling) if (n.kind == .element) break;
        var words = std.mem.tokenizeAny(u8, dom.getAttribute(root, "class") orelse return false, " \t\r\n");
        while (words.next()) |word| for (self.wait_classes) |class| if (std.mem.eql(u8, word, class)) return true;
        return false;
    }

    const Response = web_tests.respond.Response;

    /// Null when the server has no such file.
    fn request(self: *Host, url: []const u8) !?Response {
        const response = try self.answerTo(.{ .target = url }) orelse return null;
        return if (response.status == 200) response else null;
    }

    /// Null when no server of the test listens at the target, or the answer needs something that this
    /// one lacks.
    fn answerTo(self: *Host, asked: web_tests.respond.Request) !?Response {
        const url = asked.target;
        var known = asked;
        if (url.len == 0 or url[0] != '/' or std.mem.startsWith(u8, url, "//")) {
            const rest = std.mem.cutPrefix(u8, url, "http://") orelse std.mem.cutPrefix(u8, url, "//") orelse return null;
            const slash = std.mem.indexOfScalar(u8, rest, '/') orelse return null;
            known.host = rest[0..slash];
            known.target = rest[slash..];
            if (std.mem.indexOf(u8, known.host, urls.host) == null) return null;
        }
        const response = try web_tests.respond.respond(self.arena, self.files, &self.serial, known);
        return if (response.missing != null) null else response;
    }
};

fn isIdle(engine: *const engine_mod.BrowserEngine) bool {
    const st = engine.state;
    return st.timers.activeCount() == 0 and st.timers.activeRafCount() == 0 and engine.openFetches() == 0 and engine.openLoads() == 0;
}

fn printed(engine: *const engine_mod.BrowserEngine) ?[]const u8 {
    const ring = engine.consoleRing();
    for (0..ring.len()) |i| {
        const entry = ring.get(i) orelse continue;
        if (entry.level == .log) if (std.mem.cutPrefix(u8, entry.message, results.console_prefix)) |text| return text;
    }
    return null;
}

/// The first error of the page that no script caught.
fn uncaught(engine: *const engine_mod.BrowserEngine) ?[]const u8 {
    const ring = engine.consoleRing();
    for (0..ring.len()) |i| {
        const entry = ring.get(i) orelse continue;
        if (entry.level != .err) continue;
        for ([_][]const u8{ "script error: ", "timer error: ", "rAF error: ", "microtask error: ", "DOMContentLoaded error: ", "load error: ", "module error: " }) |start| {
            if (std.mem.cutPrefix(u8, entry.message, start)) |message| return message;
        }
    }
    return null;
}
