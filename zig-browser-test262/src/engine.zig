//! Runs one request on our engine.

const std = @import("std");
const test262 = @import("test262");
const js = @import("js");

const wire = test262.wire;

/// Sizes stay at the engine's defaults. The work budgets are raised so that a
/// long but finite file is not cut off before the runner's own deadline.
pub const limits: js.Limits = .{
    .max_instructions = 20_000_000,
    .max_microtasks = 100_000,
    .heap = .{ .max_heap_objects = 1_000_000, .max_string_bytes = 128 * 1024 * 1024 },
};

const Host = struct {
    arena: std.mem.Allocator,
    engine: js.Engine,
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

/// `arena` must outlive the response.
pub fn run(arena: std.mem.Allocator, request: wire.Request) !wire.Response {
    const host = try arena.create(Host);
    host.* = .{ .arena = arena, .engine = try .init(arena, limits) };
    host.engine.setCodePolicy(.always);
    try host.engine.defineHostFn("print", host, Host.print);
    const object = try host.engine.makeObject();
    const eval_script = try host.engine.inner.heap.newNativeFn("evalScript", Host.evalScript, host);
    try object.object.set(host.engine.inner.heap.alloc(), "evalScript", .{ .native_fn = eval_script });
    try object.object.set(host.engine.inner.heap.alloc(), "global", .{ .object = host.engine.inner.global_object });
    try host.engine.setGlobal("$262", object);

    for (request.harness) |file| {
        if (try host.script(.harness, file.name, file.text)) |response| return response;
    }
    const text = if (request.strict)
        try std.mem.concat(arena, u8, &.{ test262.plan.strict_prefix, request.test_file.text })
    else
        request.test_file.text;
    var response: wire.Response = .{ .result = .completed };
    if (try host.script(null, "", text)) |early| {
        response = early;
    } else {
        host.engine.drainMicrotasks() catch |err| {
            response = try host.failed(err, .runtime, "");
        };
    }
    response.prints = host.prints.items;
    return response;
}
