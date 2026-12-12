//! The static archive retains the real enabled Copy control and the
//! original SVG stroke. No clipboard handler is invented with scripts off.
const std = @import("std");
const dom = @import("dom");
const css = @import("cascade");
const svg = @import("svg_symbols.zig");
const geom = @import("step_code_track.zig");
const positioned = @import("positioned.zig");
const hold = error.UnprovedStepsCopyMaterial;

pub const Stroke = union(enum) {
    sdr: css.Color,
    wide: css.ColorCSSOM.WideInk,
};

pub const Source = struct {
    header: u16,
    button: u16,
    icon: u16,
    path: u16,
    disabled: bool = false,
    name: []const u8,
    original_path: []const u8,
    stroke: Stroke,
    stroke_width: f64,
    cap: enum { butt, round },
    join: enum { miter, round },
    control: geom.Rect,
    ink: geom.Rect,
    layer: i32,
};

pub const Provider = struct {
    ctx: *const anyopaque,
    resolve: *const fn (*const anyopaque, u16, *const css.Computed) anyerror!css.Computed,
    attributes: *const fn (*const anyopaque, u16) ?[]const css.Attribute,
    /// Only the signed exact live cascade reader can supply this record.
    button_optics: ?ButtonOptics = null,
};

pub const ButtonOptics = struct {
    source: u16,
    foreground: css.ColorCSSOM.WideInk,
    no_background_ink: bool,
};

fn prop(p: Provider, source: u16, key: []const u8) ?[]const u8 {
    const attributes = p.attributes(p.ctx, source) orelse return null;
    for (attributes) |attr| if (dom.eq(key, attr.name)) return attr.value;
    return null;
}

fn related(doc: dom.Document, child: u16, par: u16, tag: []const u8) bool {
    return child < doc.nodes.len and child > par and doc.nodes[child].parent == par and
        doc.nodes[child].kind == .element and dom.eq(doc.nodes[child].value, tag);
}

fn direct(doc: dom.Document, parent: u16, out: []u16) !void {
    if (parent >= doc.nodes.len) return hold;
    var used: usize = 0;
    for (doc.nodes[@as(usize, parent) + 1 ..], @as(usize, parent) + 1..) |node, i| {
        const above = node.parent orelse break;
        if (above < parent) break;
        if (above != parent) continue;
        if (node.kind != .element or used == out.len) return hold;
        out[used] = std.math.cast(u16, i) orelse return hold;
        used += 1;
    }
    if (used != out.len) return hold;
}

fn strokeOnly(s: *const css.Style) bool {
    const fill = s.fill orelse return false;
    const stroke = s.stroke orelse return false;
    return fill == .none and stroke == .current_color;
}

fn firstGridLine(line: ?css.Grid.Line) bool {
    const exact = line orelse return false;
    return exact == .line and exact.line == 1;
}

fn quiet(s: *const css.Style) bool {
    return s.transform == null and s.translate == null and s.filter == null and
        s.backdrop_filter == null and s.clip == null and s.clip_path == null and
        s.box_shadow == null and s.background_image == null and s.outline_style == null and
        (s.visibility orelse .visible) == .visible and (s.content_visibility orelse .visible) == .visible;
}

fn px(v: anytype) !u32 {
    const exact = v orelse return hold;
    if (exact != .px or exact.px == 0 or exact.px > 128) return hold;
    return exact.px * 64;
}

fn offset(v: ?css.Offset) !i32 {
    // Use the same signed computed inset policy as ordinary layout.
    // A pure calc length has no containing-block term and therefore
    // needs no rounded or fabricated parent size. Keep relative and
    // fractional offsets outside this exact integer placement profile.
    const exact = (positioned.used(v, null) catch return hold) orelse return hold;
    if (exact < -128 or exact > 128) return hold;
    return @as(i32, @intCast(exact)) * 64;
}

fn isAuto(v: ?css.Offset) bool {
    return v == null or v.? == .auto;
}

fn add(a: u32, b: i64) !u32 {
    return std.math.cast(u32, @as(i64, a) + b) orelse hold;
}

fn keepsControlSemantics(doc: dom.Document, p: Provider, button: u16) bool {
    if (prop(p, button, "disabled") != null or prop(p, button, "tabindex") != null or prop(p, button, "role") != null or
        prop(p, button, "aria-disabled") != null or prop(p, button, "aria-hidden") != null or prop(p, button, "hidden") != null)
        return false;
    var next = doc.nodes[button].parent;
    var visited: usize = 0;
    while (next) |node| : (next = doc.nodes[node].parent) {
        visited += 1;
        if (visited > 64 or prop(p, node, "inert") != null or prop(p, node, "hidden") != null or prop(p, node, "aria-hidden") != null)
            return false;
        if (dom.eq(doc.nodes[node].value, "fieldset") and prop(p, node, "disabled") != null)
            return false;
    }
    return true;
}

pub noinline fn prepare(a: std.mem.Allocator, doc: dom.Document, p: Provider, header: u16, head_style: *const css.Computed, button: u16, button_style: *const css.Computed, head_rect: geom.Rect) !Source {
    if (!related(doc, button, header, "button") or head_style.style.position != .relative or
        !keepsControlSemantics(doc, p, button)) return hold;
    if (prop(p, button, "type")) |kind| if (!dom.eq(kind, "button")) return hold;
    const title = prop(p, button, "aria-label") orelse prop(p, button, "title") orelse return hold;
    if (title.len == 0 or title.len > 64 or std.mem.trim(u8, title, " \t\r\n").len != title.len) return hold;
    const b = &button_style.style;
    const no_background_ink = if (p.button_optics) |winner| exact: {
        if (winner.source != button or b.color != null or
            winner.foreground.alpha <= 0 or winner.foreground.alpha > 1 or winner.foreground.computed() == null)
            return hold;
        break :exact winner.no_background_ink;
    } else b.background_color == null;
    if (!quiet(b) or b.position != .absolute or b.display != .flex or
        (b.opacity orelse 1) != 1 or
        b.justify_content != .center or b.align_items != .center or
        (b.pointer_events orelse .auto) != .auto or !no_background_ink or
        !isAuto(b.left) or !isAuto(b.bottom) or
        b.inset_inline_start != null or b.inset_inline_end != null or b.inset_block_start != null or b.inset_block_end != null or
        !css.MarginLength.isZero(b.margin_top) or !css.MarginLength.isZero(b.margin_right) or
        !css.MarginLength.isZero(b.margin_bottom) or !css.MarginLength.isZero(b.margin_left) or
        (b.border_width orelse 0) != 0)
        return hold;
    if (b.borders) |borders| for (borders.edges) |edge| {
        if (edge.width != 0 and edge.style != .none and edge.style != .hidden) return hold;
    };
    for ([_]?css.PaddingLength{ b.padding_top, b.padding_left, b.padding_right, b.padding_bottom }) |edge| if (edge) |length| {
        if (length != .px or length.px != 0) return hold;
    };
    const layer = b.z_index orelse return hold;
    if (layer != .level or layer.level <= 0) return hold;
    const width = try px(b.width);
    const height = try px(b.height);
    const x = try add(head_rect.x, @as(i64, head_rect.w) - width - try offset(b.right));
    const y = try add(head_rect.y, try offset(b.top));
    const control: geom.Rect = .{ .x = x, .y = y, .w = width, .h = height };

    var carrier: [1]u16 = undefined;
    try direct(doc, button, &carrier);
    if (!related(doc, carrier[0], button, "div")) return hold;
    const carrier_style = try p.resolve(p.ctx, carrier[0], button_style);
    const cs = &carrier_style.style;
    if (!quiet(cs) or cs.display != .grid or (cs.opacity orelse 1) != 1 or
        (cs.position orelse .static) != .static or cs.background_color != null or cs.z_index != null)
        return hold;
    const iw = try px(cs.width);
    const ih = try px(cs.height);
    if (iw != 16 * 64 or ih != 16 * 64 or iw > width or ih > height) return hold;

    var icons: [2]u16 = undefined;
    try direct(doc, carrier[0], &icons);
    var found: ?Source = null;
    for (icons) |icon| {
        if (!related(doc, icon, carrier[0], "svg") or !dom.eq(prop(p, icon, "viewBox") orelse return hold, "0 0 16 16"))
            return hold;
        const calc = try p.resolve(p.ctx, icon, &carrier_style);
        const s = &calc.style;
        if (!quiet(s) or !strokeOnly(s) or
            (s.stroke_width orelse return hold).scalar != 1 or (s.position orelse .static) != .static or
            !firstGridLine(s.grid_column_start) or !firstGridLine(s.grid_row_start))
            return hold;
        var source: [1]u16 = undefined;
        try direct(doc, icon, &source);
        const path = source[0];
        if (!related(doc, path, icon, "path")) return hold;
        if ((s.opacity orelse 1) == 0) continue; // real authored initial check mark remains in DOM
        const child_style = try p.resolve(p.ctx, path, &calc);
        const c = &child_style.style;
        if ((s.opacity orelse 1) != 1 or found != null or !quiet(c) or !strokeOnly(c) or (c.stroke_width orelse return hold).scalar != 1 or (c.opacity orelse 1) != 1)
            return hold;
        const raw_path = prop(p, path, "d") orelse return hold;
        const path_attributes = p.attributes(p.ctx, path) orelse return hold;
        for (path_attributes) |attr| {
            if (!dom.eq(attr.name, "d") and !dom.eq(attr.name, "stroke-linecap") and !dom.eq(attr.name, "stroke-linejoin"))
                return hold;
        }
        const cap = prop(p, path, "stroke-linecap") orelse "butt";
        const join = prop(p, path, "stroke-linejoin") orelse "miter";
        var pieces: [64]svg.PathSegment = undefined;
        const segments = try svg.decodePath(raw_path, &pieces);
        if (segments.len == 0 or segments.len > pieces.len or raw_path.len > 1024) return hold;
        const ink: Stroke = if (p.button_optics) |typed| inherited: {
            // No named legacy foreground or replacing CSS winner may be
            // hidden by the inherited stroke-current witness. The faded
            // check mark takes its own surviving branch above.
            if (cs.color != null or s.color != null or c.color != null) return hold;
            break :inherited .{ .wide = typed.foreground };
        } else fallback_ink: {
            const sampled = c.color orelse s.color orelse b.color orelse return hold;
            if (sampled.a == 0) return hold;
            break :fallback_ink .{ .sdr = sampled };
        };
        found = .{
            .header = header,
            .button = button,
            .icon = icon,
            .path = path,
            .name = title,
            .original_path = raw_path,
            .stroke = ink,
            .stroke_width = 1,
            .cap = if (dom.eq(cap, "butt")) .butt else if (dom.eq(cap, "round")) .round else return hold,
            .join = if (dom.eq(join, "miter")) .miter else if (dom.eq(join, "round")) .round else return hold,
            .control = control,
            .ink = .{ .x = try add(x, (width - iw) / 2), .y = try add(y, (height - ih) / 2), .w = iw, .h = ih },
            .layer = layer.level,
        };
    }
    const actual = found orelse return hold;
    var result = actual;
    result.name = try a.dupe(u8, actual.name);
    errdefer a.free(result.name);
    result.original_path = try a.dupe(u8, actual.original_path);
    return result;
}

test "real Copy source keeps the enabled button, lower hidden icon and genuine next ranked stroke" {
    const helper = struct {
        disabled: bool = false,
        swap_ink: bool = false,
        inherited_wide: bool = false,
        fn attrs(raw: *const anyopaque, source: u16) ?[]const css.Attribute {
            const self: *const @This() = @ptrCast(@alignCast(raw));
            return switch (source) {
                1 => if (self.disabled) &.{ .{ .name = "title", .value = "Copy to clipboard" }, .{ .name = "disabled" } } else &.{.{ .name = "title", .value = "Copy to clipboard" }},
                3, 5 => &.{.{ .name = "viewBox", .value = "0 0 16 16" }},
                4 => &.{.{ .name = "d", .value = "M3.5 8.5L7.5 12.5L12.5 3.5" }},
                6 => &.{.{ .name = "d", .value = "M5.5 2.5V7.5" }},
                else => &.{},
            };
        }
        fn resolve(raw: *const anyopaque, node: u16, _: *const css.Computed) !css.Computed {
            const self: *const @This() = @ptrCast(@alignCast(raw));
            if (node == 2) return .{ .style = .{ .display = .grid, .width = .{ .px = 16 }, .height = .{ .px = 16 } } };
            return .{ .style = .{
                .opacity = if (node == 3 and !self.swap_ink) 0 else 1,
                .fill = .none,
                .stroke = .current_color,
                .stroke_width = .{ .scalar = 1 },
                .grid_column_start = .{ .line = 1 },
                .grid_row_start = .{ .line = 1 },
                .color = if (self.inherited_wide) null else .{ .r = 255, .g = 255, .b = 255, .a = 128 },
            } };
        }
    };
    var nodes = [_]dom.Node{
        .{ .kind = .element, .value = "div", .parent = null },
        .{ .kind = .element, .value = "button", .parent = 0 },
        .{ .kind = .element, .value = "div", .parent = 1 },
        .{ .kind = .element, .value = "svg", .parent = 2 },
        .{ .kind = .element, .value = "path", .parent = 3 },
        .{ .kind = .element, .value = "svg", .parent = 2 },
        .{ .kind = .element, .value = "path", .parent = 5 },
    };
    const doc: dom.Document = .{ .nodes = &nodes };
    const head: css.Computed = .{ .style = .{ .position = .relative } };
    const button: css.Computed = .{ .style = .{
        .position = .absolute,
        .display = .flex,
        .justify_content = .center,
        .align_items = .center,
        .width = .{ .px = 32 },
        .height = .{ .px = 32 },
        .right = .{ .px = 0 },
        .top = .{ .px = -4 },
        .z_index = .{ .level = 10 },
    } };
    var c = helper{};
    const authority: Provider = .{ .ctx = &c, .resolve = helper.resolve, .attributes = helper.attrs };
    const a = std.testing.allocator;
    const used: geom.Rect = .{ .x = 256, .y = 256, .w = 4096, .h = 1792 };
    const recovered = try prepare(a, doc, authority, 0, &head, 1, &button, used);
    defer a.free(recovered.name);
    defer a.free(recovered.original_path);
    try std.testing.expectEqualStrings("M5.5 2.5V7.5", recovered.original_path);
    try std.testing.expectEqual(@as(u16, 1), recovered.button);
    try std.testing.expectEqual(@as(u16, 5), recovered.icon);
    try std.testing.expectEqual(@as(u16, 6), recovered.path);
    try std.testing.expectEqualDeep(geom.Rect{ .x = 2304, .y = 0, .w = 2048, .h = 2048 }, recovered.control);
    try std.testing.expectEqualDeep(geom.Rect{ .x = 2816, .y = 512, .w = 1024, .h = 1024 }, recovered.ink);
    var typed = authority;
    const ink = css.ColorCSSOM.resolveWideInk("color-mix(in oklab,white 50%,transparent)", .{}).?;
    typed.button_optics = .{ .source = 1, .foreground = ink, .no_background_ink = true };
    var clear_button = button;
    clear_button.style.background_color = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    try std.testing.expectError(hold, prepare(a, doc, typed, 0, &head, 1, &clear_button, used)); // Explicit descendant recolor.
    c.inherited_wide = true;
    const exact = try prepare(a, doc, typed, 0, &head, 1, &clear_button, used);
    defer a.free(exact.name);
    defer a.free(exact.original_path);
    try std.testing.expectEqual(@as(f64, 0.5), exact.stroke.wide.alpha);
    typed.button_optics.?.no_background_ink = false; // Tiny nonzero paint can have byte alpha 0.
    try std.testing.expectError(hold, prepare(a, doc, typed, 0, &head, 1, &clear_button, used));
    c.inherited_wide = false;
    c.disabled = true;
    try std.testing.expectError(hold, prepare(a, doc, authority, 0, &head, 1, &button, used));
    c.disabled = false;
    c.swap_ink = true;
    try std.testing.expectError(hold, prepare(a, doc, authority, 0, &head, 1, &button, used));
}

test "authored Copy calculated top retains the exact standard used inset" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sheet = try a.create(css.Program);
    // These are the unchanged authored value forms from the first
    // archived stylesheet, not imported measured geometry.
    try css.parseInto(":root{--spacing:.25rem}.-top-1{top:calc(var(--spacing) * -1)}.size-8{width:calc(var(--spacing) * 8);height:calc(var(--spacing) * 8)}.right-0{right:0}", .inline_only, sheet);
    const root: css.Element = .{ .tag = "html", .root = true };
    const button: css.Element = .{ .tag = "button", .classes = &.{ "-top-1", "size-8", "right-0" } };
    const base = try sheet.computeResolved(root, &.{}, null, .{}, a);
    const actual = (try sheet.computeResolved(button, &.{root}, null, base, a)).style;
    try std.testing.expect(actual.top != null and actual.top.? == .length_percentage);
    try std.testing.expectEqual(@as(i32, -256), try offset(actual.top));
    try std.testing.expectEqual(@as(i32, 0), try offset(actual.right));
    try std.testing.expectEqual(@as(u32, 32 * 64), try px(actual.width));
    try std.testing.expectEqual(@as(u32, 32 * 64), try px(actual.height));
    const relative = (try sheet.computeResolved(button, &.{root}, "top:calc(10% - 4px)", base, a)).style;
    try std.testing.expectError(hold, offset(relative.top));
    try std.testing.expectError(hold, offset(.{ .length_percentage = .{ .px = -0.5, .percent = 0 } }));
    try std.testing.expectError(hold, offset(.{ .px = 129 }));
}
