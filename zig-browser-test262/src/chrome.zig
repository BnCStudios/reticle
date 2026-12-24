//! Runs files in the pinned Chrome through the DevTools pipe, one page and
//! therefore one realm per file and variant. The sandbox stays on.

const std = @import("std");
const test262 = @import("test262");

const cdp = test262.cdp;
const wire = test262.wire;
const Observation = test262.judge.Observation;
const Value = std.json.Value;

/// Requests to this origin never leave the browser: every one is answered
/// from the checkout.
const origin = "https://test262.invalid/";
const page_name = "__test262_page__.html";
/// A module with the text of the job, not of a file.
pub const probe_path = "test/__test262_probe__.js";

pub const flags = [_][]const u8{
    "--remote-debugging-pipe",
    "--disable-gpu",
    "--disable-background-networking",
    "--disable-component-update",
    "--no-first-run",
};

/// Moves the pipes from stdin/stdout to descriptors 3 and 4, where
/// `--remote-debugging-pipe` expects them. Without a session bus Chrome cannot
/// ask systemd to move its main process out of the cgroup it was started in,
/// where a memory limit would not cover it.
pub const pipe_script = "export DBUS_SESSION_BUS_ADDRESS=disabled:; exec \"$0\" \"$@\" 3<&0 4>&1 </dev/null >/dev/null";

/// Defines `print` and `$262`, and evaluates to a module loader.
const host_script =
    \\(() => {
    \\  const send = globalThis.__test262_print;
    \\  const text = String, clone = structuredClone, apply = Reflect.apply;
    \\  const detached = Object.getOwnPropertyDescriptor(ArrayBuffer.prototype, "detached").get;
    \\  delete globalThis.__test262_print;
    \\  const define = (object, name, value) => Object.defineProperty(object, name,
    \\    { value, writable: true, configurable: true, enumerable: false });
    \\  const install = (win) => {
    \\    const doc = win.document;
    \\    const host = {
    \\      global: win,
    \\      IsHTMLDDA: doc.all,
    \\      evalScript(source) {
    \\        let failed = false, error;
    \\        const script = doc.createElement("script");
    \\        script.text = text(source);
    \\        const listen = (event) => {
    \\          failed = true;
    \\          error = event.error;
    \\          event.preventDefault();
    \\          event.stopImmediatePropagation();
    \\        };
    \\        win.addEventListener("error", listen, true);
    \\        doc.documentElement.appendChild(script);
    \\        win.removeEventListener("error", listen, true);
    \\        script.remove();
    \\        if (failed) throw error;
    \\      },
    \\      detachArrayBuffer(buffer) {
    \\        if (!apply(detached, buffer, [])) clone(buffer, { transfer: [buffer] });
    \\        return null;
    \\      },
    \\      createRealm() {
    \\        const frame = document.createElement("iframe");
    \\        document.documentElement.appendChild(frame);
    \\        return install(frame.contentWindow);
    \\      },
    \\    };
    \\    define(win, "print", (value) => send(text(value)));
    \\    define(win, "$262", host);
    \\    return host;
    \\  };
    \\  install(globalThis);
    \\  return (url) => import(url);
    \\})()
;

pub const Job = struct {
    /// Path below the checkout, e.g. `test/language/x.js`.
    path: []const u8,
    harness: []const wire.Source,
    /// The complete script text, directive included. Modules come from the
    /// checkout instead, except the one at `probe_path`.
    text: []const u8,
    is_module: bool,
    is_async: bool,
};

const Process = struct {
    child: std.process.Child,
    splitter: cdp.Splitter,
    next_id: i64 = 1,
    session: ?[]const u8 = null,
    /// Target of the only page, which is also the ID of its main frame.
    frame: []const u8 = "",
};

pub const Chrome = struct {
    /// Lives as long as the browser process.
    gpa: std.mem.Allocator,
    io: std.Io,
    exe: []const u8,
    checkout: []const u8,
    /// Directory for profiles and stderr, private to the calling worker.
    scratch: []const u8,
    deadline_ms: u32,
    launches: usize = 0,
    process: ?Process = null,

    // State of the current file.
    arena: std.mem.Allocator = undefined,
    deadline: std.Io.Timeout = .none,
    page: cdp.Page = .{ .session = "", .frame = "" },
    probe: []const u8 = "",

    pub fn observe(self: *Chrome, arena: std.mem.Allocator, job: Job) !Observation {
        self.arena = arena;
        self.probe = job.text;
        self.prepare(job.path) catch |first| {
            // A page left behind by the previous file may be unusable.
            if (first == error.OutOfMemory or first == error.WrongChromeVersion) return first;
            self.kill();
            try self.prepare(job.path);
        };
        self.setDeadline(self.deadline_ms);
        const response = self.runJob(job) catch |err| {
            self.kill();
            return switch (err) {
                error.Timeout => .{ .timeout = try std.fmt.allocPrint(arena, "no result within {d} ms", .{self.deadline_ms}) },
                error.PageCrashed, error.PipeClosed => .{ .crash = @errorName(err) },
                else => err,
            };
        };
        return .{ .response = response };
    }

    /// Closes the browser and waits for it to leave.
    pub fn stop(self: *Chrome) void {
        const p = if (self.process) |*p| p else return;
        var scratch_arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer scratch_arena.deinit();
        self.arena = scratch_arena.allocator();
        p.session = null;
        self.setDeadline(5_000);
        // The reply may be lost when the pipe closes first; both mean success.
        _ = self.call("Browser.close", struct {}{}) catch {};
        while (true) _ = self.receive() catch break;
        self.kill();
    }

    fn kill(self: *Chrome) void {
        const p = if (self.process) |*p| p else return;
        p.child.kill(self.io);
        p.splitter.deinit();
        if (p.session) |s| self.gpa.free(s);
        self.gpa.free(p.frame);
        self.process = null;
    }

    fn setDeadline(self: *Chrome, ms: u32) void {
        const timeout: std.Io.Timeout = .{ .duration = .{ .raw = .fromMilliseconds(ms), .clock = .awake } };
        self.deadline = timeout.toDeadline(self.io);
    }

    fn prepare(self: *Chrome, path: []const u8) !void {
        self.setDeadline(60_000);
        if (self.process == null) try self.start();
        self.page = .{ .session = self.process.?.session.?, .frame = self.process.?.frame };
        const dir = std.fs.path.dirnamePosix(path) orelse "";
        const reply = try self.call("Page.navigate", .{ .url = try std.fmt.allocPrint(self.arena, "{s}{s}/{s}", .{ origin, dir, page_name }) });
        if (cdp.field(reply, &.{"errorText"}) != null) return error.NavigationFailed;
        const loader = cdp.string(reply, &.{"loaderId"}) orelse return error.BadReply;
        while (!std.mem.eql(u8, self.page.loaded, loader)) _ = try self.receive();
        if (self.page.context == null) return error.BadReply;
    }

    fn start(self: *Chrome) !void {
        self.launches += 1;
        const stderr_path = try std.fmt.allocPrint(self.arena, "{s}/chrome.stderr", .{self.scratch});
        const profile = try std.fmt.allocPrint(self.arena, "--user-data-dir={s}/profile-{d}", .{ self.scratch, self.launches });
        const stderr = try std.Io.Dir.cwd().createFile(self.io, stderr_path, .{});
        defer stderr.close(self.io);
        self.process = .{
            .child = try std.process.spawn(self.io, .{
                .argv = &(.{ "/bin/sh", "-c", pipe_script, self.exe } ++ flags ++ .{profile}),
                .stdin = .pipe,
                .stdout = .pipe,
                .stderr = .{ .file = stderr },
            }),
            .splitter = .{ .gpa = self.gpa },
        };
        errdefer self.kill();

        const version = try self.call("Browser.getVersion", struct {}{});
        if (!cdp.isPinned(cdp.string(version, &.{"product"}) orelse return error.BadReply)) return error.WrongChromeVersion;
        const target = try self.call("Target.createTarget", .{ .url = "about:blank" });
        self.process.?.frame = try self.gpa.dupe(u8, cdp.string(target, &.{"targetId"}) orelse return error.BadReply);
        const attached = try self.call("Target.attachToTarget", .{ .targetId = self.process.?.frame, .flatten = true });
        self.process.?.session = try self.gpa.dupe(u8, cdp.string(attached, &.{"sessionId"}) orelse return error.BadReply);
        _ = try self.call("Page.enable", struct {}{});
        _ = try self.call("Page.setLifecycleEventsEnabled", .{ .enabled = true });
        _ = try self.call("Runtime.enable", struct {}{});
        _ = try self.call("Inspector.enable", struct {}{});
        _ = try self.call("Runtime.addBinding", .{ .name = cdp.binding });
        _ = try self.call("Fetch.enable", .{ .patterns = &.{.{ .urlPattern = "*" }} });
    }

    fn runJob(self: *Chrome, job: Job) !wire.Response {
        const host = try self.call("Runtime.evaluate", .{ .expression = host_script, .contextId = self.page.context });
        if (cdp.exception(host) != null) return error.HostScriptFailed;
        const loader = cdp.string(host, &.{ "result", "objectId" }) orelse return error.BadReply;

        for (job.harness) |file| {
            const url = try std.fmt.allocPrint(self.arena, "{s}harness/{s}", .{ origin, file.name });
            if (try self.script(url, file.text)) |failure| {
                return .{ .result = .{ .thrown = try self.thrown(.harness, file.name, failure.exception) } };
            }
        }
        const url = try std.fmt.allocPrint(self.arena, "{s}{s}", .{ origin, job.path });
        const failure = if (job.is_module) try self.module(loader, url) else try self.script(url, job.text);
        if (failure) |f| return .{
            .result = .{ .thrown = try self.thrown(f.stage, "", f.exception) },
            .prints = self.page.prints.items,
        };
        if (job.is_async) while (!self.page.finished) {
            _ = try self.receive();
        };
        return .{ .result = .completed, .prints = self.page.prints.items };
    }

    const Failure = struct { stage: wire.Stage, exception: cdp.Exception };

    fn script(self: *Chrome, url: []const u8, text: []const u8) !?Failure {
        const compiled = try self.call("Runtime.compileScript", .{ .expression = text, .sourceURL = url, .persistScript = true, .executionContextId = self.page.context });
        if (cdp.exception(compiled)) |e| return .{ .stage = .parse, .exception = e };
        const id = cdp.string(compiled, &.{"scriptId"}) orelse return error.BadReply;
        const ran = try self.call("Runtime.runScript", .{ .scriptId = id, .executionContextId = self.page.context });
        if (cdp.exception(ran)) |e| return .{ .stage = .runtime, .exception = e };
        return null;
    }

    fn module(self: *Chrome, loader: []const u8, url: []const u8) !?Failure {
        // The debugger is what reports which module failed to parse. It is on
        // only here, because it would also stop at `debugger` statements.
        self.page.module_url = url;
        _ = try self.call("Debugger.enable", struct {}{});
        _ = try self.call("Debugger.setSkipAllPauses", .{ .skip = true });
        const result = try self.call("Runtime.callFunctionOn", .{
            .objectId = loader,
            .functionDeclaration = "function (url) { return this(url); }",
            .arguments = &.{.{ .value = url }},
            .awaitPromise = true,
        });
        _ = try self.call("Debugger.disable", struct {}{});
        const e = cdp.exception(result) orelse return null;
        // A linking error is a SyntaxError that no script frame threw.
        const stage: wire.Stage = if (self.page.module_rejected)
            .parse
        else if (!e.has_frame and std.mem.eql(u8, e.type, "SyntaxError"))
            .resolution
        else
            .runtime;
        return .{ .stage = stage, .exception = e };
    }

    fn thrown(self: *Chrome, stage: wire.Stage, file: []const u8, e: cdp.Exception) !wire.Thrown {
        var message = e.message;
        // V8 describes an object that is not an Error by its class name only.
        if (e.object_id) |id| if (std.mem.eql(u8, message, e.type)) {
            const reply = try self.call("Runtime.callFunctionOn", .{
                .objectId = id,
                .functionDeclaration = "function () { return this.message; }",
                .silent = true,
            });
            if (cdp.exception(reply) == null) message = cdp.string(reply, &.{ "result", "value" }) orelse message;
        };
        return .{
            .stage = stage,
            .file = file,
            .type = try wire.clip(self.arena, e.type),
            .message = try wire.clip(self.arena, message),
        };
    }

    fn send(self: *Chrome, method: []const u8, params: anytype) !i64 {
        const p = &self.process.?;
        const id = p.next_id;
        p.next_id += 1;
        var out: std.Io.Writer.Allocating = .init(self.arena);
        try std.json.Stringify.value(.{ .id = id, .method = method, .params = params, .sessionId = p.session }, .{ .emit_null_optional_fields = false }, &out.writer);
        try out.writer.writeByte(0);
        p.child.stdin.?.writeStreamingAll(self.io, out.written()) catch return error.PipeClosed;
        return id;
    }

    fn call(self: *Chrome, method: []const u8, params: anytype) !Value {
        const id = try self.send(method, params);
        while (true) {
            const message = try self.receive();
            const got = cdp.field(message, &.{"id"}) orelse continue;
            if (got != .integer or got.integer != id) continue;
            return cdp.field(message, &.{"result"}) orelse {
                std.debug.print("{s}: {s}\n", .{ method, cdp.string(message, &.{ "error", "message" }) orelse "" });
                return error.RequestRefused;
            };
        }
    }

    /// Returns the next message after acting on it if it is an event.
    fn receive(self: *Chrome) !Value {
        const p = &self.process.?;
        const bytes = while (true) {
            if (p.splitter.next()) |bytes| break bytes;
            var buf: [64 * 1024]u8 = undefined;
            const result = try self.io.operateTimeout(
                .{ .file_read_streaming = .{ .file = p.child.stdout.?, .data = &.{&buf} } },
                self.deadline,
            );
            const n = result.file_read_streaming catch return error.PipeClosed;
            if (n == 0) return error.PipeClosed;
            try p.splitter.push(buf[0..n]);
        };
        const message = std.json.parseFromSliceLeaky(Value, self.arena, bytes, .{ .allocate = .alloc_always }) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.BadReply,
        };
        switch (try self.page.accept(self.arena, message)) {
            .none => {},
            .crashed => return error.PageCrashed,
            // Answered from the checkout by URL, whichever page asked.
            .request => |params| try self.fulfill(params),
        }
        return message;
    }

    fn fulfill(self: *Chrome, params: Value) !void {
        const id = cdp.string(params, &.{"requestId"}) orelse return error.BadReply;
        const url = cdp.string(params, &.{ "request", "url" }) orelse return error.BadReply;
        const Header = struct { name: []const u8, value: []const u8 };
        var body: []const u8 = "";
        var code: u16 = 404;
        var kind: []const u8 = "text/plain";
        if (std.mem.startsWith(u8, url, origin)) {
            const rest = url[origin.len..];
            const path = rest[0 .. std.mem.indexOfAny(u8, rest, "?#") orelse rest.len];
            if (std.mem.endsWith(u8, path, page_name)) {
                body = "<!doctype html><title></title>";
                code = 200;
                kind = "text/html";
            } else if (std.mem.eql(u8, path, probe_path)) {
                body = self.probe;
                code = 200;
                kind = "text/javascript";
            } else if (std.mem.startsWith(u8, path, "test/") and std.mem.indexOf(u8, path, "..") == null) {
                const file = try std.fs.path.join(self.arena, &.{ self.checkout, path });
                if (std.Io.Dir.cwd().readFileAlloc(self.io, file, self.arena, .limited(16 << 20))) |data| {
                    body = data;
                    code = 200;
                    kind = if (std.mem.endsWith(u8, path, ".js")) "text/javascript" else if (std.mem.endsWith(u8, path, ".json")) "application/json" else "text/plain";
                } else |err| if (err != error.FileNotFound) return err;
            }
        }
        const encoder = std.base64.standard.Encoder;
        const encoded = try self.arena.alloc(u8, encoder.calcSize(body.len));
        _ = try self.send("Fetch.fulfillRequest", .{
            .requestId = id,
            .responseCode = code,
            // Cross-origin isolation gives the page SharedArrayBuffer.
            .responseHeaders = &[_]Header{
                .{ .name = "Content-Type", .value = kind },
                .{ .name = "Cross-Origin-Opener-Policy", .value = "same-origin" },
                .{ .name = "Cross-Origin-Embedder-Policy", .value = "require-corp" },
            },
            .body = encoder.encode(encoded, body),
        });
    }
};
