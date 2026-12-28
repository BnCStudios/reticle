//! `clipboardData`: the text of a clipboard event, for as long as its listeners run.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const event_object = @import("event_object.zig");
const guard = @import("../guard.zig");
const host_fn_mod = @import("host_fn.zig");

const Bridge = bridge_mod.Bridge;
const JsObject = js_mod.value.JsObject;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

const Transfers = js_mod.internal.Slot(struct {}, "DataTransfer");

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const proto = try vm.heap.newObject(vm.realm.object_proto);
    try addHostMethod(vm, proto, "getData", self, jsTransferGetData);
    try addHostMethod(vm, proto, "setData", self, jsTransferSetData);
    try addHostMethod(vm, proto, "clearData", self, jsTransferClearData);
    try host_fn_mod.addHostAccessor(vm, proto, "types", self, transferTypes, null);
    self.data_transfer_proto = proto;
}

pub fn create(bridge: *Bridge) !*JsObject {
    return (try Transfers.create(&bridge.js.inner, bridge.data_transfer_proto.?, .{})).object;
}

pub fn isTransfer(val: Value) bool {
    return Transfers.of(val) != null;
}

/// The clipboard text behind a `clipboardData` object while its event is dispatched.
fn activeTransfer(vm: *Vm, ctx: ?*anyopaque, this_val: Value) !?*dom_runtime_mod.ClipboardData {
    _ = try guard.receiver(vm, Transfers, this_val);
    const transfer = this_val.object;
    var cur = bridgeFromCtx(ctx).shared.active_event;
    while (cur) |active| : (cur = active.outer) {
        if (active.event.payload != .clipboard) continue;
        if (event_object.stateOf(active.obj).transfer == transfer) return active.event.payload.clipboard;
    }
    return null;
}

/// Only plain text is kept.
fn isPlainText(vm: *Vm, args: []const Value) !bool {
    if (args.len == 0) return false;
    const format = (try vm.valueToString(args[0])).bytes;
    return std.ascii.eqlIgnoreCase(format, "text") or std.ascii.eqlIgnoreCase(format, "text/plain") or
        std.ascii.startsWithIgnoreCase(format, "text/plain;");
}

fn transferTypes(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const types = try vm.heap.newArray();
    if (try activeTransfer(vm, ctx, this_val)) |data| if (data.has_text) {
        try types.items.append(vm.heap.alloc(), .{ .string = try bridgeFromCtx(ctx).internString("text/plain") });
    };
    return .{ .array = types };
}

fn jsTransferGetData(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Transfers, this_val);
    const plain = try isPlainText(vm, args);
    const data = try activeTransfer(vm, ctx, this_val);
    return .{ .string = try vm.heap.newString(if (plain and data != null) data.?.text.items else "") };
}

fn jsTransferSetData(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Transfers, this_val);
    if (args.len < 2 or !try isPlainText(vm, args)) return .undefined;
    const text = (try vm.valueToString(args[1])).bytes;
    const data = try activeTransfer(vm, ctx, this_val) orelse return .undefined;
    if (data.writable) try data.set(text);
    return .undefined;
}

fn jsTransferClearData(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Transfers, this_val);
    if (args.len > 0 and !try isPlainText(vm, args)) return .undefined;
    const data = try activeTransfer(vm, ctx, this_val) orelse return .undefined;
    if (data.writable) data.clear();
    return .undefined;
}
