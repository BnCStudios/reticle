//! Runs one request on our engine.

const std = @import("std");
const test262 = @import("test262");
const js = @import("js");

pub const Clock = js.Clock;

const wire = test262.wire;

/// Sizes are limited here. The runner's deadline is what stops a file that runs for
/// long, as it ends the whole process.
pub const limits: js.Limits = .{
    .max_instructions = std.math.maxInt(usize),
    .max_microtasks = 100_000,
    .shared_memory = true,
    .heap = .{ .max_heap_objects = 1_000_000, .max_string_bytes = 128 * 1024 * 1024 },
};

/// Reads a file of the checkout by its path in there.
pub const Files = struct {
    ctx: *anyopaque,
    read: *const fn (ctx: *anyopaque, path: []const u8) anyerror![]const u8,
};

const Host = struct {
    arena: std.mem.Allocator,
    engine: js.Engine,
    files: Files,
    /// The directory of the test file, to which all specifiers are relative.
    dir: []const u8,
    /// Modules by path and `type` attribute.
    modules: std.StringHashMapUnmanaged(*js.modules.Module) = .empty,
    /// Set when the test file needs a module that cannot be read.
    missing: ?[]const u8 = null,
    /// Why a file that is there cannot be read. Script cannot catch that.
    unreadable: ?[]const u8 = null,
    prints: std.ArrayList([]const u8) = .empty,

    fn print(_: *anyopaque, ctx: ?*anyopaque, _: js.Value, args: []const js.Value) anyerror!js.Value {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        const text = try self.engine.inner.valueToString(if (args.len > 0) args[0] else .undefined);
        if (self.prints.items.len >= wire.max_prints and !test262.judge.isFinal(text.bytes)) return .undefined;
        try self.prints.append(self.arena, try wire.clip(self.arena, text.bytes));
        return .undefined;
    }

    fn evalScript(_: *anyopaque, ctx: ?*anyopaque, _: js.Value, args: []const js.Value) anyerror!js.Value {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        const text = try self.engine.inner.valueToString(if (args.len > 0) args[0] else .undefined);
        return self.engine.eval(text.bytes) catch |err| switch (err) {
            error.InvalidSyntax, error.CompileError => self.engine.inner.throwJsError("SyntaxError", "Invalid script"),
            else => err,
        };
    }

    fn detachArrayBuffer(_: *anyopaque, ctx: ?*anyopaque, _: js.Value, args: []const js.Value) anyerror!js.Value {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        if (args.len == 0 or args[0] != .array_buffer) return self.engine.inner.throwJsError("TypeError", "Not an ArrayBuffer");
        if (args[0].array_buffer.is_shared) return self.engine.inner.throwJsError("TypeError", "A SharedArrayBuffer cannot be detached");
        args[0].array_buffer.detach();
        return .null_val;
    }

    /// The name of the thrown value's constructor, as INTERPRETING.md asks.
    fn thrown(self: *Host, stage: wire.Stage, file: []const u8) !wire.Thrown {
        const vm = &self.engine.inner;
        const value = vm.thrown orelse return .{ .stage = stage, .file = file, .type = "(none)" };
        vm.thrown = null;
        var name: []const u8 = @tagName(value);
        var message: []const u8 = "";
        if (value == .err) {
            name = value.err.name;
            message = value.err.message;
        } else if (value.isObjectLike()) {
            if (self.textOf(value, "message")) |text| message = text;
            const constructor = vm.getProperty(value, try self.engine.makeString("constructor")) catch js.Value.undefined;
            if (!constructor.isNullish()) if (self.textOf(constructor, "name")) |text| {
                name = text;
            };
        } else if (vm.valueToString(value)) |text| {
            message = text.bytes;
        } else |_| {}
        return .{
            .stage = stage,
            .file = file,
            .type = try wire.clip(self.arena, name),
            .message = try wire.clip(self.arena, message),
        };
    }

    fn textOf(self: *Host, object: js.Value, key: []const u8) ?[]const u8 {
        const name = self.engine.makeString(key) catch return null;
        const value = self.engine.inner.getProperty(object, name) catch return null;
        return if (value == .string) value.string.bytes else null;
    }

    /// Null when the script finished normally.
    fn script(self: *Host, stage: ?wire.Stage, file: []const u8, text: []const u8) !?wire.Response {
        checkSyntax(self.arena, text) catch |err| switch (err) {
            // The two errors with which the engine rejects a program's syntax.
            error.InvalidSyntax, error.CompileError => return .{ .result = .{ .thrown = .{
                .stage = stage orelse .parse,
                .file = file,
                .type = "SyntaxError",
                .message = @errorName(err),
            } } },
            else => return try self.failed(err, stage orelse .parse, file),
        };
        _ = self.engine.eval(text) catch |err| return try self.failed(err, stage orelse .runtime, file);
        return null;
    }

    fn module(self: *Host, path: []const u8, text: []const u8) !wire.Response {
        const main = self.engine.makeModule(text, 0) catch |err| return try self.failed(err, .parse, "");
        try self.modules.put(self.arena, path, main);
        const loading = self.engine.loadRequested(main) catch |err| return try self.failed(err, .resolution, "");
        if (self.missing) |name| {
            const reason = try wire.clip(self.arena, try std.fmt.allocPrint(self.arena, "cannot load {s}", .{name}));
            return .{ .result = .{ .refused = .{ .stage = .resolution, .reason = reason } } };
        }
        if (try self.rejection(loading, .resolution)) |response| return response;
        self.engine.linkModule(main) catch |err| return try self.failed(err, .resolution, "");
        const done = self.engine.evaluateModule(main) catch |err| return try self.failed(err, .runtime, "");
        done.handled = true;
        self.engine.drainMicrotasks() catch |err| return try self.failed(err, .runtime, "");
        return try self.rejection(done, .runtime) orelse .{ .result = .completed };
    }

    /// Null when `promise` was fulfilled.
    fn rejection(self: *Host, promise: anytype, stage: wire.Stage) !?wire.Response {
        switch (promise.state) {
            .fulfilled => return null,
            .pending => return .{ .result = .{ .refused = .{ .stage = stage, .reason = "the module never finishes" } } },
            .rejected => {
                promise.handled = true;
                self.engine.inner.thrown = promise.result;
                return try self.failed(error.JsException, stage, "");
            },
        }
    }

    fn load(ctx: *anyopaque, request: *js.modules.Load) js.Error!void {
        const self: *Host = @ptrCast(@alignCast(ctx));
        try self.engine.finishLoad(request, .{ .module = try self.find(request) });
    }

    fn find(self: *Host, request: *const js.modules.Load) js.Error!*js.modules.Module {
        const vm = &self.engine.inner;
        // INTERPRETING.md: every specifier names a file next to the test.
        if (!std.mem.startsWith(u8, request.specifier, "./")) return vm.throwJsError("TypeError", "Unknown module");
        const path = try std.mem.concat(self.arena, u8, &.{ self.dir, request.specifier[2..] });
        const key = if (request.type) |kind| try std.mem.concat(self.arena, u8, &.{ path, "\x00", kind }) else path;
        if (self.modules.get(key)) |known| return known;
        const text = self.files.read(self.files.ctx, path) catch |err| {
            if (err != error.FileNotFound and self.unreadable == null) {
                self.unreadable = try std.fmt.allocPrint(self.arena, "cannot read {s}: {t}", .{ path, err });
            }
            if (request.waiting == .graph) self.missing = path;
            return vm.throwJsError("TypeError", "Cannot load module");
        };
        const kind = request.type orelse "javascript";
        const made = if (request.type == null)
            try self.engine.makeModule(text, 0)
        else if (std.mem.eql(u8, kind, "json"))
            try self.engine.makeJsonModule(text, 0)
        else if (std.mem.eql(u8, kind, "text"))
            try self.engine.makeTextModule(text, 0)
        else
            return vm.throwJsError("TypeError", "Unknown module type");
        try self.modules.put(self.arena, key, made);
        return made;
    }

    fn failed(self: *Host, err: anyerror, stage: wire.Stage, file: []const u8) !wire.Response {
        return switch (err) {
            error.JsException => .{ .result = .{ .thrown = try self.thrown(stage, file) } },
            else => .{ .result = .{ .refused = .{ .stage = stage, .file = file, .reason = @errorName(err) } } },
        };
    }
};

/// Everything the engine checks before it executes a script.
fn checkSyntax(arena: std.mem.Allocator, text: []const u8) !void {
    var program = try js.parser.parse(arena, text, limits.parser);
    defer program.deinit();
    var unit = try js.compiler.compile(arena, &program);
    unit.deinit();
}

/// `arena` must outlive the response. Time stands still.
pub fn run(arena: std.mem.Allocator, request: wire.Request, files: Files) !wire.Response {
    return runWithClock(arena, request, files, null);
}

/// Some files wait for `Date.now()` to change.
pub fn runWithClock(arena: std.mem.Allocator, request: wire.Request, files: Files, clock: ?js.Clock) !wire.Response {
    var own_limits = limits;
    own_limits.clock = clock;
    if (clock) |c| own_limits.initial_now_ms = c.epochMs();
    const host = try arena.create(Host);
    const path = request.test_file.name;
    host.* = .{
        .arena = arena,
        .engine = try .init(arena, own_limits),
        .files = files,
        .dir = path[0 .. path.len - std.fs.path.basenamePosix(path).len],
    };
    host.engine.setModuleLoader(.{ .ctx = host, .load = Host.load });
    host.engine.setCodePolicy(.always);
    try host.engine.defineHostFn("print", host, Host.print);
    const object = try host.engine.makeObject();
    const heap = &host.engine.inner.heap;
    const eval_script = try heap.newNativeFn("evalScript", Host.evalScript, host);
    try object.object.set(heap.alloc(), "evalScript", .{ .native_fn = eval_script });
    try object.object.set(heap.alloc(), "global", .{ .object = host.engine.inner.realm.global_object });
    const detach = try heap.newNativeFn("detachArrayBuffer", Host.detachArrayBuffer, host);
    try object.object.set(heap.alloc(), "detachArrayBuffer", .{ .native_fn = detach });
    try host.engine.setGlobal("$262", object);

    for (request.harness) |file| {
        if (try host.script(.harness, file.name, file.text)) |response| return response;
    }
    const text = if (request.strict)
        try std.mem.concat(arena, u8, &.{ test262.plan.strict_prefix, request.test_file.text })
    else
        request.test_file.text;
    var response: wire.Response = .{ .result = .completed };
    if (request.is_module) {
        response = try host.module(path, text);
    } else if (try host.script(null, "", text)) |early| {
        response = early;
    } else {
        host.engine.drainMicrotasks() catch |err| {
            response = try host.failed(err, .runtime, "");
        };
    }
    if (host.unreadable) |reason| {
        response = .{ .result = .{ .refused = .{ .stage = .resolution, .reason = try wire.clip(arena, reason) } } };
    }
    response.prints = host.prints.items;
    return response;
}
