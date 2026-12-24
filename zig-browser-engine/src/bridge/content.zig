const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const dom_markup = @import("../dom_markup.zig");
const controls_mod = @import("controls.zig");
const failures_mod = @import("failures.zig");
const host_fn_mod = @import("host_fn.zig");
const strings_mod = @import("strings.zig");

const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const JsObject = js_mod.value.JsObject;
const JsString = js_mod.value.JsString;
const Bridge = bridge_mod.Bridge;
const MirroredText = strings_mod.MirroredText;
const addHostAccessor = host_fn_mod.addHostAccessor;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;
const isEngineFailure = failures_mod.isEngineFailure;
const isInputElement = controls_mod.isInputElement;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

/// Element properties computed from the subtree. They are accessors on the element prototype, so
/// a page only pays for the ones its scripts read. The JS heap never frees strings: a script that
/// reads one of them after every key still uses up a copy of that text each time.
pub const ContentProperty = enum { textContent, innerHTML, outerHTML };

pub const ContentText = struct {
    text: MirroredText = .{},
    /// DOM generation `text` was computed for.
    generation: ?u64 = null,
};

/// `Object.assign` and similar built-ins store plain values on the element without calling the
/// prototype's setters. Applies such values to the document and uncovers the accessors again.
pub fn applyShadowedContent(self: *Bridge, obj: *JsObject, node_id: NodeId) !void {
    if (isInputElement(self.dom, node_id)) {
        if (obj.getOwnProp("checked")) |own| {
            if (!own.isAccessor() and obj.delete("checked")) dom_runtime_mod.forms.assignChecked(self.dom, node_id, own.val.isTruthy());
        }
    }
    var assigned: ?struct { ContentProperty, Value } = null;
    for ([_]ContentProperty{ .textContent, .outerHTML, .innerHTML }) |property| {
        const own = obj.getOwnProp(@tagName(property)) orelse continue;
        if (own.isAccessor() or !obj.delete(@tagName(property))) continue;
        assigned = .{ property, own.val };
    }
    const property, const val = assigned orelse return;
    try setContent(self, node_id, property, try contentText(self, val));
}

fn contentText(self: *Bridge, val: Value) ![]const u8 {
    if (val == .null_val) return "";
    return (try self.js.inner.valueToString(val)).bytes;
}

fn setContent(self: *Bridge, node_id: NodeId, property: ContentProperty, text: []const u8) !void {
    const result = switch (property) {
        .textContent => self.dom.setTextContent(node_id, text),
        .innerHTML => dom_markup.setInnerHtmlWithFragment(self.allocator, self.dom, node_id, text),
        .outerHTML => dom_markup.setOuterHtmlWithFragment(self.allocator, self.dom, node_id, text),
    };
    result catch |err| {
        if (isEngineFailure(err)) return self.failDispatch(err);
    };
}

/// Current value of a content property. Must be called with page assignments already synced.
fn readContent(self: *Bridge, node_id: NodeId, property: ContentProperty) !*JsString {
    const entry = for (self.wrappers.items) |*w| {
        if (w.node_id == node_id) break w;
    } else return self.internString("");
    const cached = entry.content.getPtr(property);
    if (cached.generation == self.dom.generation) return cached.text.js.?;

    const text = switch (property) {
        .textContent => self.dom.getTextContent(self.allocator, node_id),
        .innerHTML => dom_markup.serializeInnerHtmlAlloc(self.allocator, self.dom, node_id, .{}, &.{}),
        .outerHTML => dom_markup.serializeOuterHtmlAlloc(self.allocator, self.dom, node_id, .{}),
    } catch |err| if (isEngineFailure(err)) return self.failDispatch(err) else try self.allocator.dupe(u8, "");
    defer self.allocator.free(text);
    const js = try cached.text.string(&self.js.inner.heap, text);
    cached.generation = self.dom.generation;
    return js;
}

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const proto = self.element_proto.?;
    inline for (comptime std.enums.values(ContentProperty)) |property| {
        const accessor = ContentAccessor(property);
        try addHostAccessor(vm, proto, @tagName(property), self, accessor.get, accessor.set);
    }
}

fn ContentAccessor(comptime property: ContentProperty) type {
    return struct {
        fn get(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
            const bridge = bridgeFromCtx(ctx);
            const node_id = extractNodeId(this_val) orelse
                return vmFromOpaque(vm_p).throwJsError("TypeError", "Illegal invocation");
            try bridge.syncWrappersToDom();
            return .{ .string = try readContent(bridge, node_id, property) };
        }

        fn set(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            const bridge = bridgeFromCtx(ctx);
            const node_id = extractNodeId(this_val) orelse
                return vmFromOpaque(vm_p).throwJsError("TypeError", "Illegal invocation");
            const text = try contentText(bridge, if (args.len > 0) args[0] else .undefined);
            // Earlier assignments to other properties take effect first.
            try bridge.syncWrappersToDom();
            try setContent(bridge, node_id, property, text);
            try bridge.refreshAllWrappers();
            return .undefined;
        }
    };
}
