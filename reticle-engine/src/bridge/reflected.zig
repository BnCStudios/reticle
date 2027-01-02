//! Properties of elements that show an attribute, such as `type` and `disabled`. All elements share
//! one prototype, so each property says which elements have it; on others it is a plain one.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const forms_mod = @import("../forms.zig");
const host_fn_mod = @import("host_fn.zig");
const strings_mod = @import("strings.zig");

const NodeId = dom_runtime_mod.NodeId;
const InputType = dom_runtime_mod.input_value.Type;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const Bridge = bridge_mod.Bridge;
const addNodeAccessor = host_fn_mod.addNodeAccessor;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

const reflection = @import("reflection.zig");
const numbers = @import("numbers.zig");
const members = @import("members.zig");
const eql = std.mem.eql;

const Kind = enum { text, flag, type, default_value, keyword, tab_index, signed_long, length, dimension, count, positive, url, cross_origin, size };

const Reflected = struct {
    property: []const u8,
    attribute: []const u8,
    kind: Kind = .text,
    words: []const []const u8 = &.{},
    missing: []const u8 = "",
    invalid: []const u8 = "",
    fallback: u31 = 0,
    minimum: u31 = 0,
    maximum: u31 = std.math.maxInt(u31),
    html_only: bool = true,
    /// Empty for all of them.
    tags: []const []const u8 = &.{},

    fn isOn(self: Reflected, node: *const dom_runtime_mod.Node) bool {
        if (self.html_only and !dom_runtime_mod.names.isHtml(node)) return false;
        const tag = node.tag;
        if (self.tags.len == 0) return true;
        for (self.tags) |other| {
            if (std.mem.eql(u8, tag, other)) return true;
        }
        return false;
    }
};

const fields: []const []const u8 = &.{ "input", "textarea" };
const media: []const []const u8 = &.{ "audio", "video" };
const properties = [_]Reflected{
    .{ .property = "dir", .attribute = "dir", .kind = .keyword, .words = &.{ "ltr", "rtl", "auto" } },
    .{ .property = "title", .attribute = "title" },
    .{ .property = "lang", .attribute = "lang" },
    .{ .property = "accessKey", .attribute = "accesskey" },
    .{ .property = "tabIndex", .attribute = "tabindex", .kind = .tab_index, .html_only = false },
    .{ .property = "autofocus", .attribute = "autofocus", .kind = .flag, .html_only = false },
    .{ .property = "inert", .attribute = "inert", .kind = .flag },
    .{ .property = "align", .attribute = "align", .tags = &.{ "caption", "col", "colgroup", "div", "embed", "h1", "h2", "h3", "h4", "h5", "h6", "hr", "input", "legend", "object", "p", "table", "tbody", "td", "tfoot", "th", "thead", "tr" } },
    .{ .property = "width", .attribute = "width", .kind = .dimension, .tags = &.{ "canvas", "col", "colgroup", "embed", "hr", "input", "object", "pre", "source", "table", "td", "th", "video" } },
    .{ .property = "height", .attribute = "height", .kind = .dimension, .tags = &.{ "canvas", "embed", "input", "object", "source", "td", "th", "video" } },
    .{ .property = "maxLength", .attribute = "maxlength", .kind = .length, .tags = fields },
    .{ .property = "minLength", .attribute = "minlength", .kind = .length, .tags = fields },
    .{ .property = "cols", .attribute = "cols", .kind = .positive, .fallback = 20, .tags = &.{"textarea"} },
    .{ .property = "rows", .attribute = "rows", .kind = .positive, .fallback = 2, .tags = &.{"textarea"} },
    .{ .property = "colSpan", .attribute = "colspan", .kind = .count, .fallback = 1, .minimum = 1, .maximum = 1000, .tags = &.{ "td", "th" } },
    .{ .property = "rowSpan", .attribute = "rowspan", .kind = .count, .fallback = 1, .maximum = 65534, .tags = &.{ "td", "th" } },
    .{ .property = "span", .attribute = "span", .kind = .count, .fallback = 1, .minimum = 1, .maximum = 1000, .tags = &.{ "col", "colgroup" } },
    .{ .property = "size", .attribute = "size", .kind = .size, .tags = &.{ "input", "select", "hr", "font" } },
    .{ .property = "start", .attribute = "start", .kind = .signed_long, .fallback = 1, .tags = &.{"ol"} },
    .{ .property = "reversed", .attribute = "reversed", .kind = .flag, .tags = &.{"ol"} },
    .{ .property = "compact", .attribute = "compact", .kind = .flag, .tags = &.{ "dir", "dl", "menu", "ol", "ul" } },
    .{ .property = "noShade", .attribute = "noshade", .kind = .flag, .tags = &.{"hr"} },
    .{ .property = "noWrap", .attribute = "nowrap", .kind = .flag, .tags = &.{ "td", "th" } },
    .{ .property = "vAlign", .attribute = "valign", .tags = &.{ "col", "colgroup", "tbody", "td", "tfoot", "th", "thead", "tr" } },
    .{ .property = "ch", .attribute = "char", .tags = &.{ "col", "colgroup", "tbody", "td", "tfoot", "th", "thead", "tr" } },
    .{ .property = "chOff", .attribute = "charoff", .tags = &.{ "col", "colgroup", "tbody", "td", "tfoot", "th", "thead", "tr" } },
    .{ .property = "scope", .attribute = "scope", .kind = .keyword, .words = &.{ "row", "col", "rowgroup", "colgroup" }, .tags = &.{"th"} },
    .{ .property = "abbr", .attribute = "abbr", .tags = &.{ "td", "th" } },
    .{ .property = "headers", .attribute = "headers", .tags = &.{ "td", "th" } },
    .{ .property = "open", .attribute = "open", .kind = .flag, .tags = &.{ "dialog", "details" } },
    .{ .property = "noValidate", .attribute = "novalidate", .kind = .flag, .tags = &.{"form"} },
    .{ .property = "formNoValidate", .attribute = "formnovalidate", .kind = .flag, .tags = &.{ "button", "input" } },
    .{ .property = "multiple", .attribute = "multiple", .kind = .flag, .tags = &.{ "select", "input" } },
    .{ .property = "accept", .attribute = "accept", .tags = &.{"input"} },
    .{ .property = "pattern", .attribute = "pattern", .tags = &.{"input"} },
    .{ .property = "alt", .attribute = "alt", .tags = &.{"input"} },
    .{ .property = "dirName", .attribute = "dirname", .tags = fields },
    .{ .property = "wrap", .attribute = "wrap", .tags = &.{"textarea"} },
    .{ .property = "src", .attribute = "src", .kind = .url, .tags = &.{ "input", "audio", "video", "source", "embed" } },
    .{ .property = "cite", .attribute = "cite", .kind = .url, .tags = &.{ "blockquote", "q", "del", "ins" } },
    .{ .property = "dateTime", .attribute = "datetime", .tags = &.{ "del", "ins", "time" } },
    .{ .property = "poster", .attribute = "poster", .kind = .url, .tags = &.{"video"} },
    .{ .property = "crossOrigin", .attribute = "crossorigin", .kind = .cross_origin, .tags = media },
    .{ .property = "preload", .attribute = "preload", .kind = .keyword, .words = &.{ "auto", "metadata", "none" }, .missing = "metadata", .invalid = "metadata", .tags = media },
    .{ .property = "controls", .attribute = "controls", .kind = .flag, .tags = media },
    .{ .property = "autoplay", .attribute = "autoplay", .kind = .flag, .tags = media },
    .{ .property = "loop", .attribute = "loop", .kind = .flag, .tags = media },
    .{ .property = "defaultMuted", .attribute = "muted", .kind = .flag, .tags = media },
    .{ .property = "id", .attribute = "id", .html_only = false },
    .{ .property = "className", .attribute = "class", .html_only = false },
    .{ .property = "type", .attribute = "type", .kind = .type, .tags = &.{ "input", "button", "select", "textarea" } },
    .{ .property = "disabled", .attribute = "disabled", .kind = .flag, .tags = &.{ "input", "button", "select", "textarea", "option", "fieldset" } },
    .{ .property = "hidden", .attribute = "hidden", .kind = .flag },
    .{ .property = "name", .attribute = "name", .tags = &.{ "input", "button", "select", "textarea", "form", "fieldset", "a", "iframe", "meta", "slot" } },
    .{ .property = "readOnly", .attribute = "readonly", .kind = .flag, .tags = fields },
    .{ .property = "required", .attribute = "required", .kind = .flag, .tags = &.{ "input", "select", "textarea" } },
    .{ .property = "placeholder", .attribute = "placeholder", .tags = fields },
    .{ .property = "defaultValue", .attribute = "value", .kind = .default_value, .tags = fields },
    .{ .property = "min", .attribute = "min", .tags = &.{"input"} },
    .{ .property = "max", .attribute = "max", .tags = &.{"input"} },
    .{ .property = "step", .attribute = "step", .tags = &.{"input"} },
};

pub fn install(self: *Bridge) !void {
    @setEvalBranchQuota(10000);
    inline for (properties) |property| {
        const Accessor = ReflectedAccessor(property);
        try addNodeAccessor(self, property.property, Accessor.get, Accessor.set);
    }
}

fn ReflectedAccessor(comptime property: Reflected) type {
    return struct {
        fn get(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
            return read(vmFromOpaque(vm_p), bridgeFromCtx(ctx), this_val, &property);
        }

        fn set(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            return write(vmFromOpaque(vm_p), bridgeFromCtx(ctx), this_val, &property, if (args.len > 0) args[0] else .undefined);
        }
    };
}

fn elementOf(bridge: *Bridge, this_val: Value, property: *const Reflected) ?NodeId {
    const id = extractNodeId(this_val) orelse return null;
    const node = bridge.dom.get(id) orelse return null;
    return if (node.kind == .element and property.isOn(node)) id else null;
}

fn signed(text: []const u8) ?i32 {
    const rest = std.mem.trimStart(u8, text, " \t\r\n\x0c");
    const start: usize = if (rest.len > 0 and (rest[0] == '+' or rest[0] == '-')) 1 else 0;
    var end = start;
    while (end < rest.len and std.ascii.isDigit(rest[end])) end += 1;
    return if (end == start) null else std.fmt.parseInt(i32, rest[0..end], 10) catch null;
}

fn defaultTabIndex(bridge: *Bridge, id: NodeId) i32 {
    const doc = bridge.dom;
    const n = doc.get(id).?;
    if (eql(u8, n.tag, "a")) return 0;
    if (!dom_runtime_mod.names.isHtml(n)) return -1;
    for ([_][]const u8{ "area", "button", "frame", "iframe", "input", "object", "select", "textarea" }) |tag| {
        if (eql(u8, n.tag, tag)) return 0;
    }
    if (!eql(u8, n.tag, "summary")) return -1;
    const parent = doc.get(n.parent) orelse return -1;
    if (!eql(u8, parent.tag, "details") or !dom_runtime_mod.names.isHtml(parent)) return -1;
    var prev = n.prev_sibling;
    while (doc.get(prev)) |sibling| : (prev = sibling.prev_sibling) {
        if (eql(u8, sibling.tag, "summary") and dom_runtime_mod.names.isHtml(sibling)) return -1;
    }
    return 0;
}

// A single JS name may reflect different IDL types on different elements.
fn forTag(property: *const Reflected, tag: []const u8) Reflected {
    var result = property.*;
    switch (property.kind) {
        .size => {
            result.kind = .text;
            if (eql(u8, tag, "input")) {
                result.kind = .positive;
                result.fallback = 20;
            } else if (eql(u8, tag, "select")) result.kind = .count;
        },
        .dimension => {
            result.kind = .text;
            if (eql(u8, tag, "pre")) result.kind = .signed_long;
            if (dimensionDefault(tag, property.attribute)) |fallback| {
                result.kind = .count;
                result.fallback = fallback;
            }
        },
        else => {},
    }
    return result;
}

fn dimensionDefault(tag: []const u8, attr: []const u8) ?u31 {
    if (eql(u8, tag, "canvas")) return if (attr[0] == 'w') 300 else 150;
    for ([_][]const u8{ "input", "source", "video" }) |name| if (eql(u8, tag, name)) return 0;
    return null;
}

fn read(vm: *Vm, bridge: *Bridge, this_val: Value, descriptor: *const Reflected) !Value {
    const id = elementOf(bridge, this_val, descriptor) orelse return .undefined;
    const tag = bridge.dom.get(id).?.tag;
    const property = forTag(descriptor, tag);
    const attribute = bridge.dom.getAttribute(id, property.attribute);
    const raw = attribute orelse "";
    const text = switch (property.kind) {
        .flag => return .{ .bool_val = attribute != null },
        .text => raw,
        .keyword => blk: {
            if (attribute == null) break :blk property.missing;
            if (raw.len == 0 and eql(u8, property.attribute, "preload")) break :blk "auto";
            for (property.words) |word| if (std.ascii.eqlIgnoreCase(raw, word)) break :blk word;
            break :blk property.invalid;
        },
        .cross_origin => if (attribute == null) return .null_val else if (std.ascii.eqlIgnoreCase(raw, "use-credentials")) "use-credentials" else "anonymous",
        .url => blk: {
            if (attribute == null) break :blk "";
            const url = try @import("documents.zig").resolveAt(bridge, id, raw) orelse break :blk raw;
            defer bridge.allocator.free(url);
            return .{ .string = try strings_mod.newCharged(vm, url) };
        },
        .tab_index => return members.number(signed(raw) orelse defaultTabIndex(bridge, id)),
        .length => return members.number(if (reflection.parseCount(raw)) |n| @as(i32, n) else @as(i32, -1)),
        .signed_long => return members.number(signed(raw) orelse @as(i32, property.fallback)),
        .dimension, .size => unreachable,
        .positive, .count => {
            const value = reflection.parseCount(raw) orelse property.fallback;
            if (value == 0 and property.kind == .positive) return members.number(property.fallback);
            return members.number(std.math.clamp(value, property.minimum, property.maximum));
        },
        .type => return .{ .string = try bridge.internString(typeName(bridge, id)) },
        .default_value => blk: {
            if (!eql(u8, tag, "textarea")) break :blk raw;
            const content = try bridge.dom.getTextContent(bridge.allocator, id);
            defer bridge.allocator.free(content);
            return .{ .string = try strings_mod.newCharged(vm, content) };
        },
    };
    return .{ .string = try strings_mod.newCharged(vm, text) };
}

fn write(vm: *Vm, bridge: *Bridge, this_val: Value, descriptor: *const Reflected, val: Value) !Value {
    const id = elementOf(bridge, this_val, descriptor) orelse {
        if (this_val == .object) try this_val.object.set(vm.heap.alloc(), descriptor.property, val);
        return .undefined;
    };
    const tag = bridge.dom.get(id).?.tag;
    const property = forTag(descriptor, tag);
    var buf: [12]u8 = undefined;
    const kind = property.kind;
    const text = switch (kind) {
        .flag => "",
        .tab_index, .signed_long, .length => blk: {
            const n = try numbers.modulo(i32, vm, val);
            if (kind == .length and n < 0) return @import("dom_exception.zig").throw(bridge, "IndexSizeError", "Length must be non-negative.");
            break :blk std.fmt.bufPrint(&buf, "{d}", .{n}) catch unreachable;
        },
        .dimension, .size => unreachable,
        .positive, .count => blk: {
            const n = try numbers.modulo(u32, vm, val);
            if (kind == .positive and n == 0) return @import("dom_exception.zig").throw(bridge, "IndexSizeError", "Value must be positive.");
            break :blk std.fmt.bufPrint(&buf, "{d}", .{if (n > std.math.maxInt(u31)) property.fallback else n}) catch unreachable;
        },
        else => (try vm.valueToString(val)).bytes,
    };
    try vm.chargeElements(text.len / 4);
    if (kind == .type and InputType.of(bridge.dom, id) == null and !eql(u8, tag, "button")) return .undefined;
    if ((kind == .flag and !val.isTruthy()) or (kind == .cross_origin and val.isNullish())) {
        _ = bridge.dom.removeAttribute(id, property.attribute);
    } else if (kind == .default_value and eql(u8, tag, "textarea")) {
        bridge.dom.setTextContent(id, text) catch |err| return bridge.refused(err, .undefined);
    } else {
        bridge.dom.setAttribute(id, property.attribute, text) catch |err| return bridge.refused(err, .undefined);
    }
    try bridge.leaveHidden();
    return .undefined;
}

fn typeName(bridge: *Bridge, id: NodeId) []const u8 {
    const doc = bridge.dom;
    if (InputType.of(doc, id)) |kind| return @tagName(kind);
    const tag = doc.get(id).?.tag;
    if (std.mem.eql(u8, tag, "textarea")) return "textarea";
    if (std.mem.eql(u8, tag, "select")) return if (doc.hasAttribute(id, "multiple")) "select-multiple" else "select-one";
    if (forms_mod.isSubmitButton(doc, id)) return "submit";
    return if (std.ascii.eqlIgnoreCase(doc.getAttribute(id, "type") orelse "", "reset")) "reset" else "button";
}
