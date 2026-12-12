//! Natural block measure of one source-owned heading + linked paragraph.
//! The caller owns the computed selectors and parent offer. No synthetic
//! action or paint is emitted by this formatter.
const std = @import("std");
const css = @import("cascade");
const dom = @import("dom");
const layout = @import("layout");
const desc = @import("step_inline_description.zig");


/// Immutable normal-flow roles from the same successful native measured
/// description. Does not carry text, paint, or a substitute author node.
pub const Sources = struct {
    item: u16,
    heading: u16,
    wrapper: u16,
    paragraph: u16,

    pub const Role = enum { heading, wrapper, paragraph };

    pub fn role(self: Sources, doc: dom.Document, parent: u16, child: u16) ?Role {
        if (self.item >= self.heading or self.heading >= self.wrapper or self.wrapper >= self.paragraph or
            self.paragraph >= doc.nodes.len or child >= doc.nodes.len or
            doc.nodes[self.item].kind != .element or !element(doc, self.heading, "h4") or
            !element(doc, self.wrapper, "div") or !element(doc, self.paragraph, "p") or
            doc.nodes[self.heading].parent != self.item or doc.nodes[self.wrapper].parent != self.item or
            doc.nodes[self.paragraph].parent != self.wrapper or doc.nodes[child].parent != parent)
            return null;
        if (self.item == parent and self.heading == child) return .heading;
        if (self.item == parent and self.wrapper == child) return .wrapper;
        if (self.wrapper == parent and self.paragraph == child) return .paragraph;
        return null;
    }
};

pub const Winner = struct {
    node: u16,
    computed: css.Computed,
    href: ?[]const u8 = null,
};
pub const Resolve = struct {
    ctx: *const anyopaque,
    at: *const fn (*const anyopaque, u16, css.Computed) anyerror!Winner,
    line: *const fn (css.Computed, layout.FaceMetrics) anyerror!u32,
};
pub const Link = struct { x: u32, y: u32, width: u32 };
/// Lines index normalized query bytes, never DOM or paint offsets.
pub const Proof = struct {
    lines: [8]desc.Line = undefined,
    link_fragments: [8]Link = undefined,
    link_count: usize = 0,
    result: desc.Result,
    sources: Sources,
    heading_advance: u32,
    quote_glyph: u16,
};
const stop = error.UnprovedLinkedDescription;
fn ascii(bytes: []const u8) bool {
    for (bytes) |b| {
        if (b > 127) return false;
    }
    return true;
}

fn role(style: css.Style, display: css.Display) bool {
    return (style.display orelse display) == display and (style.position orelse .static) == .static and
        style.width == null and style.height == null and style.min_width == null and style.max_width == null and
        style.min_height == null and style.max_height == null and style.aspect_ratio == null and
        (style.visibility orelse .visible) == .visible and (style.opacity orelse 1) == 1 and
        (style.white_space orelse .normal) == .normal and (style.direction orelse .ltr) == .ltr and
        (style.text_align orelse .start) == .start and (style.text_align_last orelse .auto) == .auto and
        (style.text_transform orelse .none) == .none and (style.letter_spacing orelse 0) == 0 and
        (style.font_variant_ligatures orelse .normal) == .normal and
        (style.vertical_align orelse .baseline) == .baseline and
        (style.overflow_wrap orelse .normal) == .normal and
        (style.text_wrap_style orelse .auto) == .auto and (style.text_wrap_mode orelse .wrap) == .wrap and
        (style.float orelse .none) == .none and (style.clear orelse .none) == .none and
        (style.border_width orelse 0) == 0 and style.transform == null and style.translate == null and
        pads(style);
}

fn pads(style: css.Style) bool {
    for ([_]?css.PaddingLength{ style.padding_left, style.padding_right, style.padding_top, style.padding_bottom }) |v|
        if (v != null and (v.? != .px or v.?.px != 0)) return false;
    if (style.borders) |b| for (b.edges) |e| {
        if (e.width != 0 and e.style != .none and e.style != .hidden) return false;
    };
    return true;
}

fn zeroMargins(s: css.Style) bool {
    return css.MarginLength.isZero(s.margin_top) and css.MarginLength.isZero(s.margin_right) and
        css.MarginLength.isZero(s.margin_bottom) and css.MarginLength.isZero(s.margin_left);
}

fn direct(doc: dom.Document, node: u16, res: []u16) !usize {
    var count: usize = 0;
    for (doc.nodes[@as(usize, node) + 1 ..], @as(usize, node) + 1..) |entry, i| {
        const p = entry.parent orelse break;
        if (p < node) break;
        if (p != node) continue;
        if (count == res.len or i > std.math.maxInt(u16)) return stop;
        res[count] = @intCast(i);
        count += 1;
    }
    return count;
}

fn element(doc: dom.Document, node: u16, tag: []const u8) bool {
    return doc.nodes[node].kind == .element and dom.eq(doc.nodes[node].value, tag);
}

fn leaf(doc: dom.Document, node: u16) !u16 {
    var one: [1]u16 = undefined;
    if (try direct(doc, node, &one) != 1 or doc.nodes[one[0]].kind != .text) return stop;
    return one[0];
}

pub const Shaped = struct {
    face: layout.FaceMetrics,
    width: u32,
    genuine_quote: ?u16 = null,
};
pub const Shaper = struct {
    ctx: *const anyopaque,
    at: *const fn (*const anyopaque, css.Computed, []const u8) ?Shaped,
};
const Measures = struct {
    provider: Shaper,
    body: css.Computed,
    link: css.Computed,
    fn at(raw: *const anyopaque, face: desc.Face, text: []const u8) ?u32 {
        const self: *const Measures = @ptrCast(@alignCast(raw));
        const result = self.provider.at(self.provider.ctx, if (face == .body_regular) self.body else self.link, text) orelse return null;
        return result.width;
    }
};
pub const Scope = struct { heading: Winner, paragraph: Winner, wrapper: u16, heading_text: []const u8, margin_after: u32 };

pub fn sources(item: u16, scope: *const Scope) Sources {
    return .{ .item = item, .heading = scope.heading.node, .wrapper = scope.wrapper, .paragraph = scope.paragraph.node };
}

// Shared across the anchor-bearing and ordinary mixed-inline branches.
pub fn requireScope(doc: dom.Document, owner: Winner, resolve: Resolve) !Scope {
    var pair: [2]u16 = undefined;
    if (owner.node >= doc.nodes.len or !role(owner.computed.style, .block) or !zeroMargins(owner.computed.style) or
        try direct(doc, owner.node, &pair) != 2 or !element(doc, pair[0], "h4") or !element(doc, pair[1], "div")) return stop;
    const h = try resolve.at(resolve.ctx, pair[0], owner.computed);
    const pwrap = try resolve.at(resolve.ctx, pair[1], owner.computed);
    if (h.node != pair[0] or pwrap.node != pair[1] or !role(h.computed.style, .block) or !role(pwrap.computed.style, .block) or
        !zeroMargins(pwrap.computed.style) or !css.MarginLength.isZero(h.computed.style.margin_top) or
        !css.MarginLength.isZero(h.computed.style.margin_left) or !css.MarginLength.isZero(h.computed.style.margin_right))
        return stop;
    const margin = h.computed.style.margin_bottom orelse return stop;
    if (margin != .px or margin.px < 0 or margin.px > 128) return stop;
    var one: [1]u16 = undefined;
    if (try direct(doc, pwrap.node, &one) != 1 or !element(doc, one[0], "p")) return stop;
    const p = try resolve.at(resolve.ctx, one[0], pwrap.computed);
    if (p.node != one[0] or !role(p.computed.style, .block) or !zeroMargins(p.computed.style)) return stop;

    const title = doc.nodes[try leaf(doc, h.node)].value;
    if (title.len == 0 or title.len > 256 or !ascii(title) or std.mem.indexOfScalar(u8, title, '&') != null) return stop;
    return .{ .heading = h, .paragraph = p, .wrapper = pwrap.node, .heading_text = title, .margin_after = @as(u32, @intCast(margin.px)) * 64 };
}

pub fn query(doc: dom.Document, owner: Winner, offer: u32, resolve: Resolve, provider: Shaper) !Proof {
    const scope = try requireScope(doc, owner, resolve);
    const h = scope.heading;
    const p = scope.paragraph;
    var parts: [8]u16 = undefined;
    const n = try direct(doc, p.node, &parts);
    var label: [256]u8 = undefined;
    var before: usize = 0;
    var first: ?u16 = null;
    var found: ?Winner = null;
    var link_text: u16 = 0;
    var suffix: ?u16 = null;
    for (parts[0..n]) |i| {
        const e = doc.nodes[i];
        if (found == null and e.kind == .text) {
            if (first == null) first = i;
            for (e.value) |ch| {
                if (ch == '&' or before == label.len) return stop;
                if (std.ascii.isWhitespace(ch)) {
                    if (before == 0 or label[before - 1] == ' ') continue;
                    label[before] = ' ';
                } else label[before] = ch;
                before += 1;
            }
            continue;
        }
        if (found == null and element(doc, i, "a")) {
            const a = try resolve.at(resolve.ctx, i, p.computed);
            if (a.node != i or !role(a.computed.style, .inline_box) or !zeroMargins(a.computed.style) or before == 0 or label[before - 1] != ' ')
                return stop;
            found = a;
            link_text = try leaf(doc, i);
        } else {
            if (e.kind != .text or suffix != null or !std.mem.eql(u8, e.value, ".")) return stop;
            suffix = i;
        }
    }
    const a = found orelse return stop;
    const font = Measures{ .provider = provider, .body = p.computed, .link = a.computed };
    const run = [_]desc.Run{
        .{ .id = @as(u32, first orelse return stop) + 1, .parent = @as(u32, p.node) + 1, .text = label[0..before] },
        .{ .id = @as(u32, link_text) + 1, .parent = @as(u32, a.node) + 1, .text = doc.nodes[link_text].value, .face = .link_semibold },
        .{ .id = @as(u32, suffix orelse return stop) + 1, .parent = @as(u32, p.node) + 1, .text = "." },
    };
    const title_shape = provider.at(provider.ctx, h.computed, scope.heading_text) orelse return stop;
    const heading_width = title_shape.width;
    if (heading_width == 0 or heading_width > offer) return stop;
    const body = provider.at(provider.ctx, p.computed, "A") orelse return stop;
    const anchor = provider.at(provider.ctx, a.computed, "A") orelse return stop;
    if (anchor.face.face_id == body.face.face_id or a.computed.font_px != p.computed.font_px) return stop;
    const strut = try resolve.line(p.computed, body.face);
    if (try resolve.line(a.computed, anchor.face) != strut) return stop;
    const with_quote = provider.at(provider.ctx, p.computed, run[0].text) orelse return stop;
    const glyph = with_quote.genuine_quote orelse return stop;
    if (with_quote.face.face_id != body.face.face_id or glyph == 0) return stop;
    var result: Proof = .{ .result = undefined, .sources = sources(owner.node, &scope), .heading_advance = heading_width, .quote_glyph = glyph };
    const thickness = a.computed.style.text_decoration_thickness orelse return stop;
    const offset = a.computed.style.text_underline_offset orelse return stop;
    if (thickness != .px or offset != .px or offset.px < 0 or thickness.px <= 0) return stop;
    var fragments: [32]desc.Fragment = undefined;
    result.result = try desc.format(.{
        .item = @as(u32, owner.node) + 1,
        .heading = @as(u32, h.node) + 1,
        .paragraph = @as(u32, p.node) + 1,
        .anchor = @as(u32, a.node) + 1,
        .width = offer,
        .heading_block = try resolve.line(h.computed, title_shape.face),
        .heading_after = scope.margin_after,
        .line_strut = strut,
        .underline = a.computed.style.text_decoration_line == .underline,
        .underline_offset = @intFromFloat(@as(f64, @floatFromInt(offset.px)) * 64),
        .underline_thickness = @intFromFloat(@as(f64, @floatFromInt(thickness.px)) * 64),
        .authored_href = a.href orelse return stop,
    }, &run, .{ .ctx = &font, .at = Measures.at }, &result.lines, &fragments);
    for (fragments[0..result.result.fragments]) |f| {
        if (f.face != .link_semibold) continue;
        if (f.id != @as(u32, link_text) + 1 or result.link_count == result.link_fragments.len) return stop;
        result.link_fragments[result.link_count] = .{ .x = f.x, .y = f.y, .width = f.w };
        result.link_count += 1;
    }
    if (result.link_count == 0) return stop;
    return result;
}

const DescriptionTest = struct {
    hold_quote: bool = false,
    fn resolve(_: *const anyopaque, node: u16, _: css.Computed) !Winner {
        var c: css.Computed = .{ .font_px = 14 };
        var href: ?[]const u8 = null;
        switch (node) {
            1 => c.style.margin_bottom = .{ .px = 8 },
            3, 4 => {},
            6 => {
                c.style.font_weight = 600;
                c.style.text_decoration_line = .underline;
                c.style.text_decoration_thickness = .{ .px = 1 };
                c.style.text_underline_offset = .{ .px = 3 };
                href = "https://example.test/";
            },
            else => return stop,
        }
        return .{ .node = node, .computed = c, .href = href };
    }
    fn shape(raw: *const anyopaque, computed: css.Computed, text: []const u8) ?Shaped {
        const self: *const DescriptionTest = @ptrCast(@alignCast(raw));
        const n = std.unicode.utf8CountCodepoints(text) catch return null;
        const quote: ?u16 = if (!self.hold_quote and std.mem.indexOf(u8, text, "’") != null) 13 else null;
        return .{ .face = .{ .face_id = if (computed.style.font_weight == 600) 2 else 1, .ascent_64 = 16, .descent_64 = 4, .normal_line_height = 20, .advances_64 = @splat(0) }, .width = @intCast(n * 16), .genuine_quote = quote };
    }
    fn line(_: css.Computed, _: layout.FaceMetrics) !u32 {
        return 20 * 64;
    }
};

test "measured link stays independently shaped and missing quote never sizes" {
    const alloc = std.testing.allocator;
    const doc = try dom.parse(alloc, "<section><h4>title</h4><div><p>we don’t <a href='https://example.test/'>need it</a>.</p></div></section>", .{});
    defer doc.deinit(alloc);
    var fixture: DescriptionTest = .{};
    const origin: Winner = .{ .node = 0, .computed = .{} };
    const resolver: Resolve = .{ .ctx = &fixture, .at = DescriptionTest.resolve, .line = DescriptionTest.line };
    const shaper: Shaper = .{ .ctx = &fixture, .at = DescriptionTest.shape };
    const got = try query(doc, origin, 1024, resolver, shaper);
    try std.testing.expectEqual(@as(u32, (20 + 8 + 20) * 64), got.result.natural_block);
    try std.testing.expectEqual(@as(u16, 13), got.quote_glyph);
    try std.testing.expectEqual(@as(usize, 1), got.link_count);
    try std.testing.expectEqualDeep(Link{ .x = 144, .y = 0, .width = 112 }, got.link_fragments[0]);
    fixture.hold_quote = true;
    try std.testing.expectError(stop, query(doc, origin, 1024, resolver, shaper));
}

test "retained ordinary Grid description rejects a lookalike branch and reuses only direct measured roles" {
    const a = std.testing.allocator;
    const html = "<main><div><h4>title</h4><div><p>ordinary <code>source</code></p></div></div>" ++
        "<div><h4>title</h4><div><p>ordinary <code>source</code></p></div></div></main>";
    const doc = try dom.parse(a, html, .{});
    defer doc.deinit(a);
    const wanted: Sources = .{ .item = 1, .heading = 2, .wrapper = 4, .paragraph = 5 };
    try std.testing.expect(wanted.role(doc, 1, 2) == .heading);
    try std.testing.expect(wanted.role(doc, 1, 4) == .wrapper);
    try std.testing.expect(wanted.role(doc, 4, 5) == .paragraph);
    try std.testing.expect(wanted.role(doc, 1, 5) == null);
    try std.testing.expect(wanted.role(doc, 5, 7) == null);
    try std.testing.expect(wanted.role(doc, 9, 10) == null);
    var escaped = wanted;
    escaped.paragraph = 13;
    try std.testing.expect(escaped.role(doc, 1, 2) == null);
    var wrong = wanted;
    wrong.heading = 5;
    try std.testing.expect(wrong.role(doc, 1, 4) == null);
}
