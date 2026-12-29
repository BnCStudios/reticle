//! The properties of `<script>` elements. Most show an attribute.

const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const members_mod = @import("members.zig");
const reflection = @import("reflection.zig");

const Bridge = bridge_mod.Bridge;
const Call = members_mod.Call;
const JsObject = js_mod.value.JsObject;
const Value = js_mod.Value;
const accessor = members_mod.accessor;
const boolean = members_mod.boolean;
const shown = reflection.shown;

pub const members: []const members_mod.Member = &.{
    reflection.address("src", "src"),
    shown("type", "type"),
    reflection.flag("noModule", "nomodule"),
    shown("charset", "charset"),
    accessor("async", isAsync, setAsync),
    reflection.flag("defer", "defer"),
    reflection.cross_origin,
    accessor("text", text, setText),
    reflection.referrer_policy,
    shown("event", "event"),
    shown("htmlFor", "for"),
    shown("integrity", "integrity"),
};

/// What HTML, SVG and MathML elements have alike.
pub const with_nonce: []const members_mod.Member = &.{accessor("nonce", nonce, setNonce)};

/// HTML, "force async": what script makes is async until it is told otherwise.
fn isAsync(it: *Call) !Value {
    return boolean(!it.node().script.is_ordered or it.dom().hasAttribute(it.id, "async"));
}

fn setAsync(it: *Call) !Value {
    it.dom().getMut(it.id).?.script.is_ordered = true;
    return reflection.Flag("async").set(it);
}

fn nonce(it: *Call) !Value {
    return try it.string(it.dom().getNonce(it.id) orelse "");
}

fn setNonce(it: *Call) !Value {
    try it.dom().setNonce(it.id, try it.text(0));
    return .undefined;
}

fn text(it: *Call) !Value {
    const own = try it.dom().getChildText(it.bridge.allocator, it.id);
    defer it.bridge.allocator.free(own);
    return try it.string(own);
}

fn setText(it: *Call) !Value {
    try it.dom().setTextContent(it.id, try it.text(0));
    return .undefined;
}

/// `HTMLScriptElement.supports`.
pub fn addStatics(self: *Bridge, statics: *JsObject) !void {
    const vm = &self.js.inner;
    try statics.set(vm.heap.alloc(), "supports", .{ .native_fn = try vm.heap.newBuiltin("supports", supports, self, 1) });
}

fn supports(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm: *js_mod.vm.Vm = @ptrCast(@alignCast(vm_ptr));
    if (args.len == 0) return vm.throwJsError("TypeError", "Failed to execute 'supports' on 'HTMLScriptElement': 1 argument required, but only 0 present.");
    const kind = (try vm.valueToString(args[0])).bytes;
    return boolean(std.mem.eql(u8, kind, "classic") or std.mem.eql(u8, kind, "module"));
}
