//! Runs one test in our engine. Time is the engine's own clock, so a result
//! does not depend on how fast the machine is.
//!
//! The engine asks for scripts itself. As its host, this also gives it what it
//! does not ask for: style sheets with `<link>`, images with `<img>`, and answers
//! to `fetch`. Frames, `@import` and fonts get nothing.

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

const max_attempts = 8;

/// An answer that upstream sends slowly.
const Late = struct { id: u64, due: u32, answer: engine_mod.loads.Answer };

const Answer = struct { url: []const u8, response: web_tests.respond.Response };

pub const Host = struct {
    gpa: std.mem.Allocator,
    /// Holds results and what pages are made of.
    arena: std.mem.Allocator,
    files: web_tests.Files,
    fonts: ?*engine_mod.FontLibrary = null,
    serial: u64 = 0,
    /// Answers to what the page fetched in an earlier attempt.
    answers: std.ArrayList(Answer) = .empty,
    /// For the page that runs now.
    late: std.ArrayList(Late) = .empty,
    clock: u32 = 0,
    /// Of the test page itself, not of a reference.
    url: []const u8 = "",
    wait_classes: []const []const u8 = &.{},
    is_xml: bool = false,
    first_error: ?[]const u8 = null,
    time_ms: u32 = usual_ms,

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
        // Nothing that HTML rules made of an XML document is a result of the test.
        return if (self.is_xml) .{ .url = t.url, .kind = t.kind, .outcome = .fail, .reason = "XML document", .as_html = record.outcome } else record;
    }

    fn failed(self: *Host, t: Test, comptime what: []const u8, err: anyerror) !Record {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return .{ .url = t.url, .kind = t.kind, .outcome = .fail, .reason = try std.fmt.allocPrint(self.arena, what ++ ": {s}", .{@errorName(err)}) };
    }

    /// The engine takes answers to `fetch` in advance only, so a page that
    /// fetched something unknown runs again from the start with the answer.
    fn runHarness(self: *Host, t: Test) !Record {
        for (0..max_attempts) |_| {
            const before = self.answers.items.len;
            const record = try self.attempt(t);
            if (self.answers.items.len == before) return record;
        }
        return self.attempt(t);
    }

    fn attempt(self: *Host, t: Test) !Record {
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
        try self.learn(&engine);
        // testharness.js learns of such an error from the window's `error`
        // event and then counts the page as failed.
        if (counts) if (uncaught(&engine)) |message| {
            if (!t.allows_uncaught) record.outcome = .fail;
            record.reason = try std.fmt.allocPrint(self.arena, "uncaught: {s}", .{try results.clip(self.arena, message)});
        };
        return record;
    }

    fn learn(self: *Host, engine: *const engine_mod.BrowserEngine) !void {
        entries: for (engine.fetchLogs()) |entry| {
            if (entry.outcome != .network_error or entry.is_preflight or !std.ascii.eqlIgnoreCase(entry.method, "GET")) continue;
            for (self.answers.items) |answer| if (std.mem.eql(u8, answer.url, entry.url)) continue :entries;
            // The log goes away with the engine; the answer stays.
            const url = try self.arena.dupe(u8, entry.url);
            const response = try self.answerTo(url) orelse continue;
            if (response.raw or response.missing != null) continue;
            try self.answers.append(self.arena, .{ .url = url, .response = response });
        }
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
        var html: []const u8 = "<!doctype html>";
        var policy: ?[]const u8 = null;
        if (!std.mem.eql(u8, url, "about:blank")) {
            const response = try self.request(url) orelse return error.NotFound;
            html = response.body;
            policy = response.header("content-security-policy");
            const kind = response.header("content-type") orelse "";
            if (!std.ascii.startsWithIgnoreCase(kind, "text/html") and std.mem.eql(u8, url, self.url)) self.is_xml = true;
        }
        var dom = try dom_runtime.Dom.loadHtml(self.gpa, html, limits.dom);
        var given = false;
        errdefer if (!given) dom.deinit();
        const base = try self.baseOf(&dom, url);
        const resources = try self.images(&dom, base);
        const sheets = try self.styleSheets(&dom, base);

        var engine: engine_mod.BrowserEngine = try .init(self.gpa, .{
            .viewport_width = web_tests.reference.viewport[0],
            .viewport_height = web_tests.reference.viewport[1],
            .fonts = self.fonts,
            .loader = .{ .ctx = self, .load = load },
            .resources = resources,
            .external_stylesheets = sheets,
            .limits = limits,
        });
        errdefer engine.deinit();
        given = true;
        const address = if (url[0] == '/') try std.mem.concat(self.arena, u8, &.{ urls.origin, url }) else url;
        for (self.answers.items) |answer| {
            const headers = try self.arena.alloc(engine_mod.FetchHeader, answer.response.headers.len);
            for (answer.response.headers, headers) |from, *to| to.* = .{ .name = from.name, .value = from.value };
            try engine.addFetchRoute(.{
                .url = answer.url,
                .method = "GET",
                .status = answer.response.status,
                .status_text = answer.response.reason,
                .body = answer.response.body,
                .headers = headers,
                .delay_ms = answer.response.delay_ms,
            });
        }
        self.late.clearRetainingCapacity();
        self.clock = 0;
        try engine.loadDocumentFromDom(address, dom, html.len, policy);
        try engine.flushPendingNavigation();
        return engine;
    }

    /// Gives the engine what the page asks for while it runs.
    fn load(ctx: ?*anyopaque, asked: engine_mod.loads.Request) anyerror!engine_mod.loads.Reply {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        const response = try self.answerTo(asked.url) orelse return .failed;
        if (response.raw or response.missing != null) return .failed;
        const headers = try self.arena.alloc(engine_mod.FetchHeader, response.headers.len);
        for (response.headers, headers) |from, *to| to.* = .{ .name = from.name, .value = from.value };
        const answer: engine_mod.loads.Answer = .{ .status = response.status, .headers = headers, .body = response.body };
        if (response.delay_ms == 0 or asked.is_blocking) return .{ .answer = answer };
        try self.late.append(self.arena, .{ .id = asked.id, .due = self.clock + response.delay_ms, .answer = answer });
        return .later;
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
            try engine.finishLoad(late.id, late.answer);
        }
        _ = try engine.tickTimers(step_ms);
    }

    fn isWaiting(self: *const Host, engine: *engine_mod.BrowserEngine) bool {
        const dom = engine.dom();
        if (dom.html_id == dom_runtime.none) return false;
        var words = std.mem.tokenizeAny(u8, dom.getAttribute(dom.html_id, "class") orelse return false, " \t\r\n");
        while (words.next()) |word| for (self.wait_classes) |class| if (std.mem.eql(u8, word, class)) return true;
        return false;
    }

    const Response = web_tests.respond.Response;

    /// Null when the server has no such file.
    fn request(self: *Host, url: []const u8) !?Response {
        const response = try self.answerTo(url) orelse return null;
        return if (response.status == 200 and !response.raw) response else null;
    }

    /// Null when no server of the test listens there.
    fn answerTo(self: *Host, url: []const u8) !?Response {
        var target = url;
        var host: []const u8 = urls.host ++ ":8000";
        if (url.len == 0 or url[0] != '/' or std.mem.startsWith(u8, url, "//")) {
            const rest = std.mem.cutPrefix(u8, url, "http://") orelse std.mem.cutPrefix(u8, url, "//") orelse return null;
            const slash = std.mem.indexOfScalar(u8, rest, '/') orelse return null;
            host = rest[0..slash];
            target = rest[slash..];
            if (std.mem.indexOf(u8, host, urls.host) == null) return null;
        }
        return try web_tests.respond.respond(self.arena, self.files, &self.serial, .{ .target = target, .host = host });
    }

    fn baseOf(self: *Host, dom: *dom_runtime.Dom, url: []const u8) ![]const u8 {
        const found = try dom.getElementsByTagName(self.arena, "base");
        for (found) |id| if (dom.getAttribute(id, "href")) |href| {
            const base = try self.absolute(url, href);
            return if (base[0] == '/') base else url;
        };
        return url;
    }

    fn absolute(self: *Host, base: []const u8, reference: []const u8) ![]const u8 {
        if (base[0] != '/') return "about:blank";
        const out = try urls.resolve(self.arena, base, reference);
        return if (out.len == 0) base else out;
    }

    fn styleSheets(self: *Host, dom: *dom_runtime.Dom, base: []const u8) ![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        for (try dom.getElementsByTagName(self.arena, "link")) |id| {
            const href = dom.getAttribute(id, "href") orelse continue;
            var is_sheet = false;
            var words = std.mem.tokenizeAny(u8, dom.getAttribute(id, "rel") orelse "", " \t\r\n");
            while (words.next()) |word| {
                if (std.ascii.eqlIgnoreCase(word, "stylesheet")) is_sheet = true;
                if (std.ascii.eqlIgnoreCase(word, "alternate")) break;
            } else if (is_sheet) {
                const response = try self.request(try self.absolute(base, href)) orelse continue;
                const media = std.mem.trim(u8, dom.getAttribute(id, "media") orelse "", " \t\r\n");
                try out.append(self.arena, if (media.len == 0) response.body else try std.fmt.allocPrint(self.arena, "@media {s} {{\n{s}\n}}", .{ media, response.body }));
            }
        }
        return out.items;
    }

    const Resource = std.meta.Elem(@FieldType(engine_mod.engine.EngineOptions, "resources"));

    fn images(self: *Host, dom: *dom_runtime.Dom, base: []const u8) ![]const Resource {
        var out: std.ArrayList(Resource) = .empty;
        for (try dom.getElementsByTagName(self.arena, "img")) |id| {
            // The engine looks an image up by the trimmed attribute.
            const src = std.mem.trim(u8, dom.getAttribute(id, "src") orelse continue, " \t\r\n");
            if (src.len == 0 or std.ascii.startsWithIgnoreCase(src, "data:")) continue;
            for (out.items) |known| {
                if (std.mem.eql(u8, known.url, src)) break;
            } else {
                const response = try self.request(try self.absolute(base, src)) orelse continue;
                try out.append(self.arena, .{ .url = try self.arena.dupe(u8, src), .bytes = response.body });
            }
        }
        return out.items;
    }
};

fn isIdle(engine: *const engine_mod.BrowserEngine) bool {
    const st = engine.state;
    return st.timers.activeCount() == 0 and st.timers.activeRafCount() == 0 and st.fetch.in_flight.items.len == 0 and engine.openLoads() == 0;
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
