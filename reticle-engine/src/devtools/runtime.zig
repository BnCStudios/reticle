//! Scripts of a client: `Runtime.evaluate` and `Runtime.callFunctionOn`.

const std = @import("std");
const js_mod = @import("js");
const devtools_mod = @import("devtools");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const arguments = @import("arguments.zig");
const awaited = @import("awaited.zig");
const contexts = @import("contexts.zig");
const dialogs = @import("../engine/dialogs.zig");
const exceptions = @import("exceptions.zig");
const mirror = @import("mirror.zig");
const Request = @import("request.zig").Request;

const json_rpc = devtools_mod.json_rpc;
const JsPromise = js_mod.value.JsPromise;
const Value = js_mod.Value;

pub const Outcome = union(enum) { value: Value, failure: exceptions.Failure };

/// What the collector has to find while a script of a client runs.
const Held = struct {
    this: Value = .undefined,
    args: []const Value = &.{},
    result: Value = .undefined,
    promise: ?*JsPromise = null,
};

pub fn evaluate(it: Request) ![]u8 {
    const bridge = contexts.find(it, "contextId") orelse return it.refuse(contexts.not_found);
    const source = it.string("expression") orelse return it.invalid("expression: a string is required");
    if (it.boolean("throwOnSideEffect") orelse false) return it.refuse("throwOnSideEffect is not supported");

    const st = it.engine.state;
    const vm = &st.js.inner;
    try it.engine.fireTextEvents();
    try st.devtools.trace.record(st.epoch_s, st.timers.now_ms, .script, "eval", st.current_url);
    if (it.boolean("userGesture") orelse false) dialogs.noteGesture(.of(bridge));

    var held: Held = .{};
    const record = vm.hold(&held);
    vm.holds = &record;
    var is_held = true;
    defer if (is_held) {
        vm.holds = record.outer;
    };
    st.js.resetInstructionCount();
    const text = text: {
        const before = bridge.enter();
        defer bridge.leave(before);
        break :text try finish(it, &held, st.js.evalFrom(source, .{}));
    };
    errdefer it.allocator.free(text);
    // What follows can put another document in the place of this one.
    vm.holds = record.outer;
    is_held = false;
    try leave(it.engine);
    return text;
}

pub fn callFunctionOn(it: Request) ![]u8 {
    var bridge = contexts.find(it, "executionContextId") orelse return it.refuse(contexts.not_found);
    const source = it.string("functionDeclaration") orelse return it.invalid("functionDeclaration: a string is required");
    if (it.boolean("throwOnSideEffect") orelse false) return it.refuse("throwOnSideEffect is not supported");

    const st = it.engine.state;
    const vm = &st.js.inner;
    var held: Held = .{};
    if (it.string("objectId")) |id| switch (st.devtools.findRemoteObject(id)) {
        .value => |val| {
            held.this = val;
            if (contexts.ofValue(vm, val)) |own| bridge = own;
        },
        .missing => |why| return it.refuse(why),
    } else if (bridge.window_obj) |window| held.this = .{ .object = window };
    if (bridge.dom.is_closed) return it.refuse(contexts.not_found);
    if (it.boolean("userGesture") orelse false) dialogs.noteGesture(.of(bridge));

    var list: std.ArrayList(Value) = .empty;
    defer list.deinit(it.allocator);
    const before = bridge.enter();
    var is_entered = true;
    defer if (is_entered) bridge.leave(before);
    if (arguments.read(it, bridge, &list) catch |err| return refusal(it, err)) |why| return it.refuse(why);
    held.args = list.items;

    const record = vm.hold(&held);
    vm.holds = &record;
    var is_held = true;
    defer if (is_held) {
        vm.holds = record.outer;
    };
    const text = try finish(it, &held, call(it, source, &held));
    errdefer it.allocator.free(text);
    // What follows can put another document in the place of this one.
    bridge.leave(before);
    is_entered = false;
    vm.holds = record.outer;
    is_held = false;
    try leave(it.engine);
    return text;
}

fn call(it: Request, source: []const u8, held: *const Held) !Value {
    const st = it.engine.state;
    // A comment can end the source.
    const wrapped = try std.fmt.allocPrint(it.allocator, "({s}\n)", .{source});
    defer it.allocator.free(wrapped);
    st.js.resetInstructionCount();
    const function = try st.js.eval(wrapped);
    if (!function.isCallable()) return error.NotAFunction;
    st.js.resetInstructionCount();
    return st.js.inner.callVisible(function, held.this, held.args);
}

/// Runs the microtasks of a script and writes what it came to. The answer is empty when it has to
/// wait for a promise.
fn finish(it: Request, held: *Held, first: anyerror!Value) ![]u8 {
    const js = it.engine.state.js;
    const mode: mirror.Mode = if (it.boolean("returnByValue") orelse false) .by_value else .handle;
    if (first == error.NotAFunction) return it.refuse("Given expression does not evaluate to a function");
    const outcome = outcome: {
        held.result = first catch |err| break :outcome try failed(it, held, err);
        if ((it.boolean("awaitPromise") orelse false) and held.result.isObjectLike()) {
            const promise = js.inner.promiseFor(held.result) catch |err| break :outcome try failed(it, held, err);
            // The client looks after it, so that nobody reports it as unhandled.
            promise.handled = true;
            held.promise = promise;
        }
        js.drainMicrotasks() catch |err| break :outcome try failed(it, held, err);
        const promise = held.promise orelse break :outcome Outcome{ .value = held.result };
        break :outcome outcomeOf(promise) orelse {
            awaited.add(it.engine, .{ .id = it.id, .promise = promise, .mode = mode }) catch |err| return refusal(it, err);
            return it.allocator.dupe(u8, "");
        };
    };
    // In the words of Chrome.
    if (outcome == .failure and outcome.failure == .stopped and js.inner.was_stopped) return it.refuse("Execution was terminated");
    return report(it, outcome, mode);
}

/// The jobs that a script left run even if it failed.
fn failed(it: Request, held: *Held, err: anyerror) !Outcome {
    const failure: exceptions.Failure = try .of(&it.engine.state.js.inner, err);
    if (failure == .thrown) held.result = failure.thrown;
    it.engine.state.js.drainMicrotasks() catch |later| if (later == error.OutOfMemory) return error.OutOfMemory;
    return .{ .failure = failure };
}

/// Null while it is pending.
pub fn outcomeOf(promise: *const JsPromise) ?Outcome {
    return switch (promise.state) {
        .pending => null,
        .fulfilled => .{ .value = promise.result },
        .rejected => .{ .failure = .{ .rejected = promise.result } },
    };
}

pub fn report(it: Request, outcome: Outcome, mode: mirror.Mode) ![]u8 {
    var w: json_rpc.JsonWriter = .init(it.allocator);
    defer w.deinit();
    write(it.engine, &w, outcome, mode) catch |err| return refusal(it, err);
    return json_rpc.formatResponse(it.allocator, it.id, w.buf.items);
}

fn write(engine: *BrowserEngine, w: *json_rpc.JsonWriter, outcome: Outcome, mode: mirror.Mode) !void {
    try w.byte('{');
    switch (outcome) {
        .value => |val| {
            try w.raw("\"result\":");
            try mirror.write(engine, w, val, mode);
        },
        .failure => |failure| try exceptions.write(engine, w, failure),
    }
    try w.byte('}');
}

/// The answer when a value cannot be shown, in the words of Chrome where it has some.
pub fn refusal(it: Request, err: anyerror) ![]u8 {
    if (err == error.JsException) it.engine.state.js.inner.thrown = null;
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.ReferenceChainTooLong => it.refuse("Object reference chain is too long"),
        error.NoValue => it.refuse("Object couldn't be returned by value"),
        error.AnswerTooLarge => it.refuse("The value is too large"),
        error.TooManyRemoteObjects => it.refuse("The client holds too many objects"),
        error.TooManyAwaited => it.refuse("Too many answers wait for a promise"),
        error.JsException => it.refuse("A getter threw an exception"),
        else => it.refuse(@errorName(err)),
    };
}

/// What the page has to do after a script of a client. The answer is there already, whatever comes
/// of this.
pub fn leave(engine: *BrowserEngine) !void {
    engine.fireTextEvents() catch |err| if (err == error.OutOfMemory) return error.OutOfMemory;
    engine.flushPendingNavigation() catch |err| if (err == error.OutOfMemory) return error.OutOfMemory;
}
