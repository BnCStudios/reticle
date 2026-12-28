const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const html_mod = @import("html");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const dom_markup = @import("../dom_markup.zig");
const failures_mod = @import("failures.zig");
const attribute_nodes = @import("attribute_nodes.zig");
const host_fn_mod = @import("host_fn.zig");
const strings_mod = @import("strings.zig");
const xml = @import("xml.zig");

const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const JsString = js_mod.value.JsString;
const Bridge = bridge_mod.Bridge;
const SharedText = strings_mod.SharedText;
const addNodeAccessor = host_fn_mod.addNodeAccessor;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;
const isEngineFailure = failures_mod.isEngineFailure;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

/// Element properties computed from the subtree. They are accessors on the element prototype, so
/// a page only pays for the ones its scripts read.
pub const ContentProperty = enum { textContent, innerHTML, outerHTML };

pub const ContentText = struct {
    text: SharedText = .{},
    /// DOM generation `text` was computed for.
    generation: ?u64 = null,
};

fn contentText(self: *Bridge, val: Value, property: ContentProperty) ![]const u8 {
    if (val == .null_val or val == .undefined and property == .textContent) return "";
    return (try self.js.inner.valueToString(val)).bytes;
}

fn setContent(self: *Bridge, node_id: NodeId, property: ContentProperty, text: []const u8) !void {
    const is_xml = property != .textContent and xml.isUsedFor(self, node_id);
    if (property == .innerHTML and !is_xml) return replaceInside(self, node_id, text, false);
    try self.leaveFocus(node_id, if (property == .outerHTML) .itself else .children);
    if (is_xml) {
        if (property == .innerHTML) return xml.replaceInside(self, node_id, text);
        const parent = self.dom.get(self.dom.get(node_id).?.parent) orelse return;
        if (parent.extendedKind() != .document) try xml.replace(self, node_id, text);
        return;
    }
    try self.js.inner.chargeElements(if (property == .textContent) text.len / 4 else parse_cost *| text.len);
    try forgive(self, if (property == .textContent)
        self.dom.setTextContent(node_id, text)
    else
        dom_markup.setOuterHtmlWithFragment(self.allocator, self.dom, node_id, text));
}

/// Puts what `text` says in the place of what is in a node.
pub fn replaceInside(self: *Bridge, node_id: NodeId, text: []const u8, shadow_roots: bool) !void {
    try self.leaveFocus(node_id, .children);
    try self.js.inner.chargeElements(parse_cost *| text.len);
    try forgive(self, dom_markup.setInnerHtmlWithFragment(self.allocator, self.dom, node_id, text, shadow_roots));
}

fn forgive(self: *Bridge, result: anyerror!void) !void {
    result catch |err| {
        if (isEngineFailure(err)) return self.failDispatch(err);
    };
}

/// What parsing markup costs for each byte. New memory for a long text alone costs a quarter of an element.
pub const parse_cost = 4;

/// What putting together the markup or the text of an element costs for each byte, in elements of a budget.
pub const markup_cost = 2;

fn readContent(self: *Bridge, node_id: NodeId, property: ContentProperty) !*JsString {
    const entry = self.shared.wrappers.getPtr(.of(self, node_id)) orelse return self.internString("");
    const cached = entry.content.getPtr(property);
    if (cached.generation == self.dom.generation) return cached.text.js.?;

    const is_xml = property != .textContent and xml.isUsedFor(self, node_id);
    const options: html_mod.SerializeOptions = .{ .scripting = !self.dom.isInert(node_id) };
    const text = switch (property) {
        .textContent => self.dom.getTextContent(self.allocator, node_id),
        .innerHTML => if (is_xml) xml.write(self, node_id, .inside) else dom_markup.serializeInnerHtmlAlloc(self.allocator, self.dom, node_id, options, &.{}),
        .outerHTML => if (is_xml) xml.write(self, node_id, .itself) else dom_markup.serializeOuterHtmlAlloc(self.allocator, self.dom, node_id, options),
    } catch |err| if (isEngineFailure(err)) return self.failDispatch(err) else try self.allocator.dupe(u8, "");
    defer self.allocator.free(text);
    try self.js.inner.chargeElements(markup_cost *| text.len);
    const js = try cached.text.string(&self.js.inner.heap, text);
    cached.generation = self.dom.generation;
    return js;
}

pub fn install(self: *Bridge) !void {
    inline for (comptime std.enums.values(ContentProperty)) |property| {
        const accessor = ContentAccessor(property);
        try addNodeAccessor(self, @tagName(property), accessor.get, accessor.set);
    }
}

/// The document and its doctype have no `textContent`.
fn hasNoText(self: *Bridge, node_id: NodeId) bool {
    const node = self.dom.get(node_id) orelse return true;
    return node.extendedKind() == .document or node.kind == .doctype;
}

fn ContentAccessor(comptime property: ContentProperty) type {
    return struct {
        fn get(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
            const bridge = bridgeFromCtx(ctx);
            const node_id = extractNodeId(this_val) orelse {
                if (property == .textContent) if (try attribute_nodes.textOf(bridge, this_val)) |text| return text;
                return vmFromOpaque(vm_p).throwJsError("TypeError", "Illegal invocation");
            };
            if (hasNoText(bridge, node_id)) return .null_val;
            return .{ .string = try readContent(bridge, node_id, property) };
        }

        fn set(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            const bridge = bridgeFromCtx(ctx);
            const node_id = extractNodeId(this_val) orelse {
                const given = if (args.len > 0) args[0] else .undefined;
                if (property == .textContent and try attribute_nodes.setText(bridge, this_val, given)) return .undefined;
                return vmFromOpaque(vm_p).throwJsError("TypeError", "Illegal invocation");
            };
            if (hasNoText(bridge, node_id)) return .undefined;
            const text = try contentText(bridge, if (args.len > 0) args[0] else .undefined, property);
            try setContent(bridge, node_id, property, text);
            return .undefined;
        }
    };
}
