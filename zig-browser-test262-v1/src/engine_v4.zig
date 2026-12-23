//! Runs one request on the v4 engine.
//!
//! A v4 function dies with the script that defined it, so separate harness
//! scripts would leave nothing for the test to call. The harness files and the
//! test are therefore joined, unmodified, into one script.

const std = @import("std");
const test262 = @import("test262");
const vm = @import("js_v4");

const wire = test262.wire;
const plan = test262.plan;

const Printer = struct {
    arena: std.mem.Allocator,
    prints: std.ArrayList([]const u8) = .empty,

    /// Attaching any callback host makes v4 refuse regular expression
    /// literals, so it is attached only to files that need `print`.
    fn host(self: *Printer) vm.Host {
        return .{ .ctx = self, .call = call };
    }

    fn call(ctx: *anyopaque, name: []const u8, args: []const vm.Value) ?vm.Value {
        const self: *Printer = @ptrCast(@alignCast(ctx));
        if (!std.mem.eql(u8, name, "print")) return null;
        const text = if (args.len == 0) "undefined" else switch (args[0]) {
            .string => |*s| s.slice(),
            else => @tagName(args[0]),
        };
        if (self.prints.items.len >= wire.max_prints and !test262.judge.isFinal(text)) return .undefined;
        self.prints.append(self.arena, wire.clip(self.arena, text) catch return null) catch return null;
        return .undefined;
    }
};

const Attempt = struct {
    result: ?vm.Error,
    phase: ?vm.FailurePhase,
};

fn attempt(arena: std.mem.Allocator, source: []const u8, host: ?vm.Host) !Attempt {
    const state = try arena.create(vm.State);
    state.* = .{};
    var phase: ?vm.FailurePhase = null;
    _ = state.runBudgetWithPhase(source, host, vm.default_steps, &phase) catch |err| return .{ .result = err, .phase = phase };
    return .{ .result = null, .phase = null };
}

fn explain(a: Attempt, stage: ?wire.Stage, file: []const u8) wire.Response {
    const err = a.result.?;
    const at = stage orelse if (a.phase == .runtime) wire.Stage.runtime else wire.Stage.parse;
    const name: ?[]const u8 = switch (err) {
        error.InvalidSyntax => if (a.phase == .parse) "SyntaxError" else return refuse(err, at, file),
        error.DuplicateBinding => if (a.phase == .parse) "SyntaxError" else return refuse(err, at, file),
        // The errors that a v4 `catch` clause receives as exceptions.
        error.ScriptThrow => null,
        error.BigIntTypeError, error.SymbolTypeError => "TypeError",
        error.BigIntRangeError => "RangeError",
        else => return refuse(err, at, file),
    };
    return .{ .result = .{ .thrown = .{ .stage = at, .file = file, .type = name, .message = @errorName(err) } } };
}

fn refuse(err: vm.Error, stage: wire.Stage, file: []const u8) wire.Response {
    return .{ .result = .{ .refused = .{ .stage = stage, .file = file, .reason = @errorName(err) } } };
}

/// `arena` must outlive the response.
pub fn run(arena: std.mem.Allocator, request: wire.Request) !wire.Response {
    var joined: std.ArrayList(u8) = .empty;
    // Only the first directive prologue of a script counts, so a directive in
    // the test itself has to move in front of the harness.
    if (request.strict or (request.harness.len > 0 and plan.hasStrictDirective(request.test_file.text))) {
        try joined.appendSlice(arena, plan.strict_prefix);
    }
    var printer: Printer = .{ .arena = arena };
    const host: ?vm.Host = if (request.is_async) printer.host() else null;
    for (request.harness) |file| {
        try joined.appendSlice(arena, file.text);
        try joined.append(arena, '\n');
        const probe = try attempt(arena, joined.items, host);
        if (probe.result != null) return explain(probe, .harness, file.name);
    }
    const harness_len = joined.items.len;
    try joined.appendSlice(arena, request.test_file.text);

    printer.prints.clearRetainingCapacity();
    const outcome = try attempt(arena, joined.items, host);
    if (outcome.result == null) return .{ .result = .completed, .prints = printer.prints.items };
    var response = explain(outcome, null, "");
    response.prints = printer.prints.items;
    if (outcome.result.? == error.ScriptThrow) {
        if (try describe(arena, joined.items[0..harness_len], request.test_file.text)) |text| response.result.thrown.message = text;
    }
    return response;
}

/// v4 reports an uncaught exception without its value. A second run inside
/// `try` reads the message. It only adds text to a result already decided.
fn describe(arena: std.mem.Allocator, harness: []const u8, text: []const u8) !?[]const u8 {
    for ([_][]const u8{ "print(String(e));", "print(e.message);" }) |handler| {
        var printer: Printer = .{ .arena = arena };
        const source = try std.mem.concat(arena, u8, &.{ harness, "try{", text, "\n}catch(e){", handler, "}" });
        const again = try attempt(arena, source, printer.host());
        if (again.result == null and printer.prints.items.len > 0) return printer.prints.items[printer.prints.items.len - 1];
    }
    return null;
}
