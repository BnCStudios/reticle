//! What `XMLHttpRequest.send` is given, as bytes and with the type that goes with them: Fetch, "safely
//! extract a body".

const std = @import("std");
const js_mod = @import("js");
const net_mod = @import("net");
const bridge_mod = @import("../bridge.zig");
const body_mod = @import("../fetch/body.zig");
const documents = @import("documents.zig");
const dom_markup = @import("../dom_markup.zig");
const form_data = @import("../fetch/form_data.zig");
const forms = @import("../forms.zig");
const host_fn = @import("host_fn.zig");

const Allocator = std.mem.Allocator;
const Bridge = bridge_mod.Bridge;
const JsObject = js_mod.value.JsObject;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;

pub const Body = struct {
    /// Its own memory, as script can change what it came from.
    bytes: []u8 = &.{},
    /// Null when the page has to say it.
    type: ?[]const u8 = null,
    /// Whether the bytes are UTF-8 whatever the page says.
    is_text: bool = false,

    /// Can run script.
    pub fn of(bridge: *Bridge, val: Value) !Body {
        const vm = &bridge.js.inner;
        const allocator = bridge.allocator;
        if (host_fn.extractNodeId(val)) |id| if (bridge.dom.get(id)) |node| if (node.kind == .document) {
            try vm.chargeElements(16 *| bridge.dom.nodes.count);
            const is_xml = documents.isXml(bridge.dom, id);
            return .{
                .bytes = try dom_markup.serializeInnerHtmlAlloc(allocator, bridge.dom, id, .{}, &.{}),
                .type = if (is_xml) "application/xml;charset=UTF-8" else "text/html;charset=UTF-8",
                .is_text = true,
            };
        };
        if (body_mod.bufferBytes(val)) |bytes| {
            try vm.chargeBytes(bytes.len);
            return .{ .bytes = try allocator.dupe(u8, bytes) };
        }
        if (try form_data.serializeFormDataValueAlloc(allocator, val)) |bytes| return .{ .bytes = bytes, .type = forms.FormEnctype.multipart.mimeType() };
        const text = (try vm.toUsvString(val)).bytes;
        try vm.chargeBytes(text.len);
        const is_query = val == .url_search_params;
        return .{
            .bytes = try allocator.dupe(u8, text),
            .type = if (is_query) "application/x-www-form-urlencoded;charset=UTF-8" else "text/plain;charset=UTF-8",
            .is_text = !is_query,
        };
    }

    pub fn deinit(self: *Body, allocator: Allocator) void {
        allocator.free(self.bytes);
        self.* = undefined;
    }

    /// Puts the type into the headers of the page, which has the first say but for the encoding of a text.
    pub fn nameType(self: *const Body, vm: *Vm, allocator: Allocator, headers: *JsObject) !void {
        const own = self.type orelse return;
        const said = headers.getOwn("content-type") orelse {
            return headers.set(vm.heap.alloc(), "content-type", .{ .string = try vm.heap.newString(own) });
        };
        if (!self.is_text) return;
        var arena: std.heap.ArenaAllocator = .init(allocator);
        defer arena.deinit();
        try vm.chargeText(said.string.bytes.len);
        var kind = try net_mod.mime_type.parse(arena.allocator(), said.string.bytes) orelse return;
        const charset = kind.get("charset") orelse return;
        if (std.ascii.eqlIgnoreCase(charset, "utf-8")) return;
        try kind.set(arena.allocator(), "charset", "UTF-8");
        try headers.set(vm.heap.alloc(), "content-type", .{ .string = try vm.heap.newString(try kind.serialize(arena.allocator())) });
    }
};
