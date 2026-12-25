const std = @import("std");
const js_mod = @import("js");
const guard = @import("../guard.zig");
const host_mod = @import("host.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const FetchHost = host_mod.FetchHost;
const addMethod = host_mod.addMethod;
const hostFromCtx = host_mod.hostFromCtx;
const setCtorProto = host_mod.setCtorProto;
const setStaticMethod = host_mod.setStaticMethod;
const vmFromOpaque = host_mod.vmFromOpaque;

pub const max_abort_signals: usize = 128;
pub const max_abort_listeners_per_signal: usize = 32;

const Signals = js_mod.internal.Slot(struct { id: u32 }, "AbortSignal");
const Controllers = js_mod.internal.Slot(struct { signal: *JsObject }, "AbortController");

pub fn install(host: *FetchHost) !void {
    const vm = &host.js.inner;
    const signal_proto = try vm.heap.newObject(vm.object_proto);
    try addMethod(vm, signal_proto, "addEventListener", host, jsSignalAddEventListener);
    try addMethod(vm, signal_proto, "removeEventListener", host, jsSignalRemoveEventListener);
    try addMethod(vm, signal_proto, "throwIfAborted", host, jsSignalThrowIfAborted);
    host.abort_signal_proto = signal_proto;

    const signal_ctor = try vm.heap.newNativeFn("AbortSignal", guard.guarded(FetchHost, jsAbortSignalCtor), host);
    try setCtorProto(vm, signal_ctor, signal_proto);
    try setStaticMethod(vm, signal_ctor, "abort", host, jsAbortSignalStaticAbort);
    try setStaticMethod(vm, signal_ctor, "timeout", host, jsAbortSignalStaticTimeout);
    try vm.setGlobal("AbortSignal", .{ .native_fn = signal_ctor });

    const ctrl_proto = try vm.heap.newObject(vm.object_proto);
    try addMethod(vm, ctrl_proto, "abort", host, jsAbortControllerAbort);
    host.abort_controller_proto = ctrl_proto;

    const ctrl_ctor = try vm.heap.newNativeFn("AbortController", guard.guarded(FetchHost, jsAbortControllerCtor), host);
    try setCtorProto(vm, ctrl_ctor, ctrl_proto);
    try vm.setGlobal("AbortController", .{ .native_fn = ctrl_ctor });
}

fn createAbortSignal(vm: *Vm, host: *FetchHost, pre_aborted: bool, reason: Value, timeout_due_ms: ?u64) !*JsObject {
    const fs = host.fetch_state;
    if (fs.signals.items.len >= fs.signals_due) vm.heap.hurry();
    if (fs.signals.items.len >= max_abort_signals) {
        return error.HeapLimitExceeded;
    }
    const ha = vm.heap.alloc();
    const id = fs.next_signal_id;
    fs.next_signal_id += 1;
    const sig_obj = (try Signals.create(vm, host.abort_signal_proto.?, .{ .id = id })).object;

    try sig_obj.set(ha, "aborted", .{ .bool_val = pre_aborted });
    try sig_obj.set(ha, "reason", reason);
    try sig_obj.set(ha, "onabort", .null_val);

    try fs.signals.append(fs.allocator, .{
        .id = id,
        .aborted = pre_aborted,
        .reason = reason,
        .js_obj = sig_obj,
        .timeout_due_ms = timeout_due_ms,
        .active = true,
    });
    return sig_obj;
}

pub fn extractSignalId(val: Value) ?u32 {
    return (Signals.of(val) orelse return null).id;
}

pub fn makeDomException(vm: *Vm, name: []const u8, msg: []const u8) !Value {
    const err_obj = try vm.heap.newError(name, msg);
    return .{ .err = err_obj };
}

pub fn triggerAbortSignal(host: *FetchHost, signal_id: u32, reason_opt: ?Value) !void {
    const vm = &host.js.inner;
    const ha = vm.heap.alloc();
    // Only until script runs, as a signal that it makes can move the list.
    const sig = host.fetch_state.findSignal(signal_id) orelse return;
    if (sig.aborted) return;
    const target = sig.js_obj;

    const reason: Value = if (reason_opt) |r|
        (if (r != .undefined) r else try makeDomException(vm, "AbortError", "The operation was aborted"))
    else
        try makeDomException(vm, "AbortError", "The operation was aborted");

    sig.aborted = true;
    sig.reason = reason;
    sig.timeout_due_ms = null;

    try target.set(ha, "aborted", .{ .bool_val = true });
    try target.set(ha, "reason", reason);

    // Reject any in-flight fetches bound to this signal immediately.
    for (host.fetch_state.in_flight.items) |*flight| {
        if (flight.settled) continue;
        if (flight.signal_id) |fid| {
            if (fid == signal_id) {
                flight.settled = true;
                try host.devtools.noteNetworkLoadingFailed(
                    host.epoch_s.*,
                    host.timers.now_ms,
                    flight.request_id,
                    "Fetch",
                    "net::ERR_ABORTED",
                    true,
                );
                try host.fetch_state.recordLog(
                    flight.request_id,
                    flight.url,
                    "ABORT",
                    "",
                    "",
                    "",
                    .same_origin,
                    false,
                    0,
                    .aborted,
                );
                try vm.settlePromise(flight.promise, false, reason);
            }
        }
    }

    // Build abort event object.
    const ev = try vm.heap.newObject(vm.object_proto);
    try ev.set(ha, "type", .{ .string = try vm.heap.newString("abort") });
    try ev.set(ha, "target", .{ .object = target });
    try ev.set(ha, "currentTarget", .{ .object = target });
    const objects = .{ target, ev };
    const record = vm.hold(&objects);
    vm.holds = &record;
    defer vm.holds = record.outer;

    if (target.getOwn("onabort")) |onabort| try callListener(host, onabort, target, ev);

    // Snapshot listeners so callbacks can safely mutate listeners.
    var snap: [max_abort_listeners_per_signal]Value = @splat(.undefined);
    const count = listeners: {
        const now = host.fetch_state.findSignal(signal_id) orelse return;
        snap = now.listeners;
        break :listeners now.listener_count;
    };

    const held: []const Value = snap[0..count];
    const listeners = vm.hold(&held);
    vm.holds = &listeners;
    defer vm.holds = listeners.outer;
    for (held) |cb| try callListener(host, cb, target, ev);
}

fn callListener(host: *FetchHost, callback: Value, target: *JsObject, ev: *JsObject) !void {
    if (callback != .function and callback != .native_fn) return;
    const vm = &host.js.inner;
    _ = vm.callValue(callback, .{ .object = target }, &.{.{ .object = ev }}) catch |err| try host.reportException(err);
    vm.drainMicrotasks() catch |err| try host.reportException(err);
}

fn jsAbortControllerCtor(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const ha = vm.heap.alloc();
    const sig = try createAbortSignal(vm, host, false, .undefined, null);
    const ctrl = (try Controllers.create(vm, host.abort_controller_proto.?, .{ .signal = sig })).object;
    try ctrl.set(ha, "signal", .{ .object = sig });
    return .{ .object = ctrl };
}

fn jsAbortControllerAbort(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const host = hostFromCtx(ctx);
    const controller = try guard.receiver(vmFromOpaque(vm_p), Controllers, this_val);
    const sig_id = extractSignalId(.{ .object = controller.signal }).?;
    const reason_opt: ?Value = if (args.len > 0) args[0] else null;
    try triggerAbortSignal(host, sig_id, reason_opt);
    return .undefined;
}

fn jsAbortSignalCtor(vm_p: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    return vm.throwJsError("TypeError", "Illegal constructor");
}

fn jsAbortSignalStaticAbort(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const reason: Value = if (args.len > 0 and args[0] != .undefined)
        args[0]
    else
        try makeDomException(vm, "AbortError", "The operation was aborted");
    const sig = try createAbortSignal(vm, host, true, reason, null);
    return .{ .object = sig };
}

fn jsAbortSignalStaticTimeout(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const delay_f = if (args.len > 0) args[0].toNumber() else 0.0;
    const delay_ms: u64 = if (std.math.isFinite(delay_f) and delay_f > 0)
        @intFromFloat(@min(delay_f, 86_400_000.0))
    else
        0;
    const due = host.timers.nowMs() +| delay_ms;
    const sig = try createAbortSignal(vm, host, false, .undefined, due);
    return .{ .object = sig };
}

fn jsSignalAddEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const sig_id = (try guard.receiver(vm, Signals, this_val)).id;
    if (args.len < 2) return .undefined;
    const ev_type = try vm.valueToString(args[0]);
    if (!std.mem.eql(u8, ev_type.bytes, "abort")) return .undefined;
    if (args[1] != .function and args[1] != .native_fn) return .undefined;
    const sig = host.fetch_state.findSignal(sig_id) orelse return .undefined;
    if (sig.listener_count >= max_abort_listeners_per_signal) return .undefined;
    sig.listeners[sig.listener_count] = args[1];
    sig.listener_count += 1;
    return .undefined;
}

fn jsSignalRemoveEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const sig_id = (try guard.receiver(vm, Signals, this_val)).id;
    if (args.len < 2) return .undefined;
    const ev_type = try vm.valueToString(args[0]);
    if (!std.mem.eql(u8, ev_type.bytes, "abort")) return .undefined;
    const sig = host.fetch_state.findSignal(sig_id) orelse return .undefined;
    var i: usize = 0;
    while (i < sig.listener_count) : (i += 1) {
        if (valuesSameCallable(sig.listeners[i], args[1])) {
            var j = i;
            while (j + 1 < sig.listener_count) : (j += 1) {
                sig.listeners[j] = sig.listeners[j + 1];
            }
            sig.listener_count -= 1;
            sig.listeners[sig.listener_count] = .undefined;
            break;
        }
    }
    return .undefined;
}

fn valuesSameCallable(a: Value, b: Value) bool {
    return switch (a) {
        .function => |fa| b == .function and b.function == fa,
        .native_fn => |na| b == .native_fn and b.native_fn == na,
        else => false,
    };
}

fn jsSignalThrowIfAborted(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const sig_id = (try guard.receiver(vm, Signals, this_val)).id;
    const sig = host.fetch_state.findSignal(sig_id) orelse return .undefined;
    if (sig.aborted) {
        vm.thrown = sig.reason;
        return error.JsException;
    }
    return .undefined;
}
