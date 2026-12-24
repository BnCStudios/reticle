const std = @import("std");
const js_v2 = @import("js_v2");
const guard = @import("../guard.zig");
const host_mod = @import("host.zig");
const sse_parser_mod = @import("sse_parser.zig");
const state_mod = @import("state.zig");

const Value = js_v2.Value;
const JsObject = js_v2.value.JsObject;
const EventSourceSlot = state_mod.EventSourceSlot;
const SseEvent = sse_parser_mod.SseEvent;
const SseParser = sse_parser_mod.SseParser;
const StreamingHost = host_mod.StreamingHost;
const addHostMethod = host_mod.addHostMethod;
const addStreamListener = host_mod.addStreamListener;
const fireListenersAndProp = host_mod.fireListenersAndProp;
const hostFromCtx = host_mod.hostFromCtx;
const removeStreamListener = host_mod.removeStreamListener;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *StreamingHost, win_obj: *JsObject) !void {
    const vm = &host.js.inner;
    const ha = vm.heap.alloc();
    const es_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, es_proto, "close", host, jsEsClose);
    try addHostMethod(vm, es_proto, "addEventListener", host, jsEsAddEventListener);
    try addHostMethod(vm, es_proto, "removeEventListener", host, jsEsRemoveEventListener);
    try es_proto.set(ha, "CONNECTING", .{ .number = 0 });
    try es_proto.set(ha, "OPEN", .{ .number = 1 });
    try es_proto.set(ha, "CLOSED", .{ .number = 2 });
    host.state.es_proto = es_proto;

    const es_ctor = try vm.heap.newNativeFn("EventSource", guard.guarded(StreamingHost, jsEsCtor), host);
    try vm.setGlobal("EventSource", .{ .native_fn = es_ctor });
    try win_obj.set(ha, "EventSource", .{ .native_fn = es_ctor });
}

pub fn pushEventSourceChunk(host: *StreamingHost, url_or_id_slot: *EventSourceSlot, chunk: []const u8) !usize {
    if (!url_or_id_slot.in_use or url_or_id_slot.blocked or url_or_id_slot.ready_state == 2) return 0;
    const vm = &host.js.inner;
    const ha = vm.heap.alloc();

    var events: std.ArrayList(SseEvent) = .empty;
    defer {
        for (events.items) |*e| e.deinit(host.allocator);
        events.deinit(host.allocator);
    }
    try url_or_id_slot.parser.feed(chunk, &events);

    const obj = url_or_id_slot.js_obj orelse return events.items.len;
    if (url_or_id_slot.ready_state == 0) {
        url_or_id_slot.ready_state = 1;
        try obj.set(ha, "readyState", .{ .number = 1 });
        const open_evt = try vm.heap.newObject(vm.object_proto);
        try open_evt.set(ha, "type", .{ .string = try vm.heap.newString("open") });
        try fireListenersAndProp(host, obj, &url_or_id_slot.listeners, "open", "onopen", open_evt);
    }

    const origin_str = try host.current_origin.serialize(host.allocator);
    defer host.allocator.free(origin_str);

    for (events.items) |ev| {
        if (url_or_id_slot.ready_state == 2) break;
        const msg_evt = try vm.heap.newObject(vm.object_proto);
        try msg_evt.set(ha, "type", .{ .string = try vm.heap.newString(ev.event_type) });
        try msg_evt.set(ha, "data", .{ .string = try vm.heap.newString(ev.data) });
        try msg_evt.set(ha, "lastEventId", .{ .string = try vm.heap.newString(ev.last_event_id) });
        try msg_evt.set(ha, "origin", .{ .string = try vm.heap.newString(origin_str) });
        const prop: ?[]const u8 = if (std.mem.eql(u8, ev.event_type, "message")) "onmessage" else null;
        try fireListenersAndProp(host, obj, &url_or_id_slot.listeners, ev.event_type, prop, msg_evt);
    }
    return events.items.len;
}

fn jsEsCtor(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0) return vm.throwJsError("TypeError", "EventSource requires a URL");
    const raw_url = (try vm.valueToString(args[0])).bytes;

    var with_creds = false;
    if (args.len > 1 and args[1] == .object) {
        if (args[1].object.get("withCredentials")) |wc| with_creds = wc.isTruthy();
    }

    var slot_opt: ?*EventSourceSlot = null;
    for (&host.state.es_slots) |*s| {
        if (!s.in_use) {
            slot_opt = s;
            break;
        }
    }
    const slot = slot_opt orelse return vm.throwJsError("QuotaExceededError", "EventSource limit exceeded");
    const allowed = try host.mayConnect(raw_url);

    const url_dup = try host.allocator.dupe(u8, raw_url);
    errdefer host.allocator.free(url_dup);

    const id = host.state.next_es_id;
    host.state.next_es_id +%= 1;
    if (host.state.next_es_id == 0) host.state.next_es_id = 1;

    const ha = vm.heap.alloc();
    const obj = try vm.heap.newObject(host.state.es_proto orelse vm.object_proto);
    try obj.set(ha, "__zbe_es_id", .{ .number = @floatFromInt(id) });
    try obj.set(ha, "url", .{ .string = try vm.heap.newString(raw_url) });
    try obj.set(ha, "withCredentials", .{ .bool_val = with_creds });
    try obj.set(ha, "readyState", .{ .number = 0 });
    try obj.set(ha, "onopen", .null_val);
    try obj.set(ha, "onmessage", .null_val);
    try obj.set(ha, "onerror", .null_val);

    if (allowed) {
        try host.devtools.trace.record(host.epoch_s.*, host.timers.now_ms, .network, "EventSource.open", raw_url);
    }

    // Schedule microtask to open matched route (so caller can attach onopen/onmessage first).
    const p = try vm.heap.newPromise();
    const runner = try vm.heap.newNativeFn("__zbe_es_connect", jsEsConnectMicrotask, host);
    try vm.enqueueMicrotask(.{
        .reaction = .{
            .kind = .then,
            .on_fulfilled = .{ .native_fn = runner },
            .on_rejected = .undefined,
            .next_promise = p,
        },
        .fulfilled = true,
        .arg = .{ .number = @floatFromInt(id) },
    });

    // Last, so that no failure leaves a slot behind that nothing will open or fail.
    slot.* = .{
        .in_use = true,
        .id = id,
        .url = url_dup,
        .ready_state = 0,
        .with_credentials = with_creds,
        .blocked = !allowed,
        .parser = SseParser.init(host.allocator, .{}),
        .js_obj = obj,
    };
    return .{ .object = obj };
}

fn jsEsConnectMicrotask(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0 or args[0] != .number) return .undefined;
    const id: u32 = @intFromFloat(args[0].number);
    const slot = host.state.findEventSourceById(id) orelse return .undefined;
    if (slot.ready_state == 2) return .undefined;
    const obj = slot.js_obj orelse return .undefined;
    const ha = vm.heap.alloc();

    if (slot.blocked) {
        try failEventSource(host, slot, obj);
        return .undefined;
    }
    for (host.state.es_routes.items) |r| {
        if (std.mem.eql(u8, r.url, slot.url)) {
            if (r.status != 200) {
                try failEventSource(host, slot, obj);
                return .undefined;
            }
            slot.ready_state = 1;
            try obj.set(ha, "readyState", .{ .number = 1 });
            const open_evt = try vm.heap.newObject(vm.object_proto);
            try open_evt.set(ha, "type", .{ .string = try vm.heap.newString("open") });
            try fireListenersAndProp(host, obj, &slot.listeners, "open", "onopen", open_evt);
            if (r.initial_chunk.len > 0) {
                _ = try pushEventSourceChunk(host, slot, r.initial_chunk);
            }
            return .undefined;
        }
    }
    return .undefined;
}

fn failEventSource(host: *StreamingHost, slot: *EventSourceSlot, obj: *JsObject) !void {
    const vm = &host.js.inner;
    const ha = vm.heap.alloc();
    slot.ready_state = 2;
    try obj.set(ha, "readyState", .{ .number = 2 });
    const err_evt = try vm.heap.newObject(vm.object_proto);
    try err_evt.set(ha, "type", .{ .string = try vm.heap.newString("error") });
    try fireListenersAndProp(host, obj, &slot.listeners, "error", "onerror", err_evt);
}

fn jsEsClose(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object) return .undefined;
    const id_v = this_val.object.getOwn("__zbe_es_id") orelse return .undefined;
    if (id_v != .number) return .undefined;
    if (host.state.findEventSourceById(@intFromFloat(id_v.number))) |slot| {
        slot.ready_state = 2;
        try this_val.object.set(vm.heap.alloc(), "readyState", .{ .number = 2 });
    }
    return .undefined;
}

fn jsEsAddEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object or args.len < 2) return .undefined;
    if (args[1] != .function and args[1] != .native_fn) return .undefined;
    const id_v = this_val.object.getOwn("__zbe_es_id") orelse return .undefined;
    if (id_v != .number) return .undefined;
    const slot = host.state.findEventSourceById(@intFromFloat(id_v.number)) orelse return .undefined;
    const etype = (try vm.valueToString(args[0])).bytes;
    try addStreamListener(host.allocator, &slot.listeners, etype, args[1]);
    return .undefined;
}

fn jsEsRemoveEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object or args.len < 2) return .undefined;
    const id_v = this_val.object.getOwn("__zbe_es_id") orelse return .undefined;
    if (id_v != .number) return .undefined;
    const slot = host.state.findEventSourceById(@intFromFloat(id_v.number)) orelse return .undefined;
    const etype = (try vm.valueToString(args[0])).bytes;
    removeStreamListener(host.allocator, &slot.listeners, etype, args[1]);
    return .undefined;
}
