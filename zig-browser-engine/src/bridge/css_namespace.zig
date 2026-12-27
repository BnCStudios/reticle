//! The `CSS` object: `CSS.supports` and `CSS.escape`.

const std = @import("std");
const css_mod = @import("css");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");

const Bridge = bridge_mod.Bridge;
const Value = js_mod.Value;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

/// What reading a byte of a condition costs, in elements of a budget.
const condition_cost = 16;

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const alloc = vm.heap.alloc();
    const namespace = try vm.heap.newObject(vm.realm.object_proto);
    try js_mod.install.toStringTag(vm, namespace, "CSS");
    inline for (.{ "supports", "escape" }, .{ supports, escape }) |name, func| {
        try namespace.set(alloc, name, .{ .native_fn = try vm.heap.newBuiltin(name, host_fn_mod.guarded(func), self, 1) });
    }
    try vm.realm.global_object.defineHidden(alloc, "CSS", .{ .object = namespace });
}

fn needArgument(vm: *js_mod.vm.Vm, args: []const Value, comptime name: []const u8) !void {
    if (args.len == 0) return vm.throwJsError("TypeError", "Failed to execute '" ++ name ++ "' on 'CSS': 1 argument required, but only 0 present.");
}

fn supports(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = host_fn_mod.bridgeFromCtx(ctx);
    try needArgument(vm, args, "supports");
    const first = (try vm.valueToString(args[0])).bytes;
    if (args.len > 1) {
        const value = (try vm.valueToString(args[1])).bytes;
        try vm.chargeElements(condition_cost *| (first.len +| value.len));
        return .{ .bool_val = css_mod.supportsDeclaration(first, value) };
    }
    try vm.chargeElements(condition_cost *| first.len);
    if (css_mod.evalSupportsCondition(first)) return .{ .bool_val = true };
    // Also a condition without its parentheses.
    const wrapped = try std.mem.concat(bridge.allocator, u8, &.{ "(", first, ")" });
    defer bridge.allocator.free(wrapped);
    return .{ .bool_val = css_mod.evalSupportsCondition(wrapped) };
}

fn escape(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = host_fn_mod.bridgeFromCtx(ctx);
    try needArgument(vm, args, "escape");
    const name = (try vm.valueToString(args[0])).bytes;
    try vm.chargeElements(2 *| name.len);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(bridge.allocator);
    try css_mod.appendIdent(bridge.allocator, &out, name);
    return .{ .string = try vm.heap.newString(out.items) };
}
