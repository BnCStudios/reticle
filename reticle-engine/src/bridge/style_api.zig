const std = @import("std");
const css_mod = @import("css");
const frame_boxes = @import("../engine/frame_boxes.zig");
const js_mod = @import("js");
const net_mod = @import("net");
const bridge_mod = @import("../bridge.zig");
const computed_style = @import("../computed_style.zig");
const dom_runtime_mod = @import("dom_runtime");
const style_resolver = @import("../style_resolver.zig");
const security_mod = @import("../security.zig");
const sheet_urls = @import("../engine/sheet_urls.zig");
const used_values = @import("../used_values.zig");
const documents = @import("documents.zig");
const host_fn_mod = @import("host_fn.zig");
const style_declaration = @import("style_declaration.zig");
const style_sheets = @import("style_sheets.zig");

const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

fn bridgeMediaContext(bridge: *const Bridge) css_mod.MediaContext {
    const vw: f32 = if (bridge.viewport_width_ptr) |p| @floatFromInt(p.*) else 1280.0;
    const vh: f32 = if (bridge.viewport_height_ptr) |p| @floatFromInt(p.*) else 720.0;
    const scheme: css_mod.ColorScheme = if (bridge.color_scheme_ptr) |p| p.* else .light;
    return .{
        .viewport_width = vw,
        .viewport_height = vh,
        .color_scheme = scheme,
        .reduced_motion = if (bridge.reduced_motion_ptr) |p| p.* else .no_preference,
        .medium = if (bridge.medium_ptr) |p| p.* else .screen,
        .fonts = bridge.font_units,
    };
}

pub fn jsWindowMatchMedia(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const query: []const u8 = if (args.len > 0) (try vm.valueToString(args[0])).bytes else "";
    _ = try frame_boxes.fitWindow(bridge);
    const mctx = bridgeMediaContext(bridge);
    const matched = try computed_style.evalMatchMedia(bridge.allocator, query, mctx);

    const ha = vm.heap.alloc();
    const mql = try vm.heap.newObject(vm.realm.object_proto);
    try mql.set(ha, "media", .{ .string = try vm.heap.newString(query) });
    try mql.set(ha, "matches", .{ .bool_val = matched });
    return .{ .object = mql };
}

pub fn jsWindowGetComputedStyle(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) {
        return vm.throwJsError("TypeError", "Failed to execute 'getComputedStyle' on 'Window': 1 argument required, but only 0 present.");
    }
    const node = extractNodeId(args[0]) orelse dom_runtime_mod.none;
    if (if (bridge.dom.get(node)) |n| n.kind != .element else true) {
        return vm.throwJsError("TypeError", "Failed to execute 'getComputedStyle' on 'Window': parameter 1 is not of type 'Element'.");
    }
    try vm.chargeElements(style_cost);
    var pseudo: style_declaration.Pseudo = .none;
    if (args.len > 1 and args[1] != .undefined and args[1] != .null_val) pseudo = .of((try vm.valueToString(args[1])).bytes);
    return .{ .object = try style_declaration.create(bridge, .{ .computed = .{ .element = args[0].object, .pseudo = pseudo } }) };
}

/// What it costs to work out one value, and for each node to begin with the styles of a changed document,
/// which takes as long as 32 nodes at least.
const style_cost = 64;
const fresh_styles_cost = 64;
/// What it costs to parse a byte of a style sheet.
const sheet_cost = 8;
/// How many bytes of a style sheet are read for the price of an element.
const read_per_element = 8;

/// What a script can ask the style of.
pub const Subject = struct {
    node: dom_runtime_mod.NodeId,
    pseudo: ?css_mod.PseudoElement = null,

    fn style(self: Subject, bridge: *Bridge, input: style_resolver.Input) !*const css_mod.ComputedStyle {
        return if (self.pseudo) |which| bridge.styles.pseudoStyleOf(self.node, which, input) else bridge.styles.styleOf(self.node, input);
    }
};

/// What the computed style of `node` shows for a property.
pub fn resolvedValue(a: std.mem.Allocator, bridge: *Bridge, node: dom_runtime_mod.NodeId, name: []const u8) anyerror![]const u8 {
    return resolvedValueOf(a, bridge, .{ .node = node }, name);
}

pub fn resolvedValueOf(a: std.mem.Allocator, bridge: *Bridge, subject: Subject, name: []const u8) anyerror![]const u8 {
    const value = try valueNow(a, bridge, subject, name);
    try noteSheets(bridge);
    return value;
}

/// Tells the user of style sheets that are left out, and charges running script for those that were
/// parsed. To be called after styles were worked out.
pub fn noteSheets(asking: *Bridge) !void {
    const bridge = asking.main();
    const news = bridge.styles.cache.takeNews();
    if (bridge.js.inner.isRunning()) bridge.js.inner.noteElements(sheet_cost *| news.parsed +| news.read / read_per_element);
    if (news.refused == 0) return;
    var buf: [128]u8 = undefined;
    try bridge.console.push(.err, try std.fmt.bufPrint(&buf, "style sheets left out because of their size or number of rules: {d}", .{news.refused}));
}

/// The computed style of an element. It is valid until the next style is asked for.
pub fn styleOf(asking: *Bridge, node: dom_runtime_mod.NodeId) !*const css_mod.ComputedStyle {
    const bridge = asking.main();
    const input = try inputNow(bridge);
    const style = try bridge.styles.styleOf(node, input);
    try noteSheets(bridge);
    return style;
}

/// What styles follow from now. Charges running script for one of them.
fn inputNow(asking: *Bridge) !style_resolver.Input {
    const bridge = asking.main();
    const vm = &bridge.js.inner;
    try vm.chargeElements(style_cost);
    const media = bridgeMediaContext(bridge);
    try style_sheets.flush(bridge, media);
    if (!bridge.styles.isOf(bridge.dom)) try vm.chargeElements(fresh_styles_cost *| (32 +| bridge.dom.nodes.walkLength()));
    return .{
        .dom = bridge.dom,
        .decisions = if (bridge.host.style_decisions) |f| try f(bridge.host.ctx) else null,
        .external_stylesheets = bridge.external_stylesheets,
        .adopted = &bridge.adopted,
        .imports = &bridge.imports,
        .bases = &bridge.sheet_bases,
        .media = media,
        .vm = vm,
    };
}

fn valueNow(a: std.mem.Allocator, asking: *Bridge, subject: Subject, name: []const u8) anyerror![]const u8 {
    const bridge = asking.main();
    const input = try inputNow(bridge);
    const media = input.media;
    const property = css_mod.properties.find(name);
    if (property) |p| if (p.longhands.len > 0) {
        const values = try a.alloc([]const u8, p.longhands.len);
        for (values, p.longhands) |*value, longhand| value.* = try resolvedValueOf(a, bridge, subject, longhand);
        return css_mod.properties.joinShorthand(a, try subject.style(bridge, input), p, values);
    };
    if (property) |p| if (p.kind == .image) {
        const base = try documents.baseOf(bridge, bridge.dom.documentOf(subject.node));
        defer bridge.allocator.free(base);
        const urls: css_mod.properties.UrlResolver = .{ .ctx = &Start{ .address = base, .sheets = &bridge.sheet_bases }, .resolve = absoluteUrl };
        return css_mod.properties.computedImages(a, try subject.style(bridge, input), p.name, media, urls);
    };
    if (subject.pseudo != null and std.ascii.eqlIgnoreCase(name, "content") and std.mem.eql(u8, (try subject.style(bridge, input)).getOrInitial("content"), "normal")) return "none";
    const computed = try bridge.sheet_bases.resolveAll(a, try css_mod.properties.computedValue(a, try subject.style(bridge, input), name, media));
    const longhand = css_mod.properties.physicalName(try subject.style(bridge, input), (property orelse return computed).name);
    if (std.mem.eql(u8, longhand, "transform")) {
        // Only a percentage needs the layout.
        const find = if (subject.pseudo != null or std.mem.findScalar(u8, computed, '%') == null) null else bridge.host.element_box;
        const box = if (find) |f| try f(bridge.host.ctx, subject.node) else null;
        return try used_values.transformText(a, try subject.style(bridge, input), media, box) orelse computed;
    }
    // The box that is known is that of the element.
    if (subject.pseudo != null or !used_values.dependsOnBox(try subject.style(bridge, input), longhand, computed)) return computed;
    const find = bridge.host.element_box orelse return computed;
    const box = try find(bridge.host.ctx, subject.node) orelse return computed;
    return try used_values.valueOf(a, try subject.style(bridge, input), longhand, box) orelse computed;
}

/// Where relative addresses start.
const Start = struct { address: []const u8, sheets: *const sheet_urls.Bases };

/// The address that a URL of a style sheet stands for. Without one of its sheet it is relative to the base of
/// the document, a `Start`.
fn absoluteUrl(ctx: *const anyopaque, a: std.mem.Allocator, written: []const u8) std.mem.Allocator.Error![]const u8 {
    const start: *const Start = @ptrCast(@alignCast(ctx));
    const url = try start.sheets.resolve(a, written) orelse return written;
    const resolved = blk: {
        const base = net_mod.url.Url.parse(start.address) catch break :blk null;
        break :blk base.resolve(url) catch null;
    };
    if (resolved) |known| {
        const buf = try a.alloc(u8, 2 * net_mod.url.max_url_bytes);
        if (known.formatHrefWithFragment(buf)) |text| return text else |_| {}
    }
    return security_mod.resolveUrlAlloc(a, start.address, url);
}
