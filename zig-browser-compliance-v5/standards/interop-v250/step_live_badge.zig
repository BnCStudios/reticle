//! Native badge contribution only. Paint, overlapping stripe order, shadow,
//! label baseline, and the containing Grid's width are separately owned.
const std = @import("std");
const css = @import("cascade");
const dom = @import("dom");
const roster = @import("step_outer_source.zig");
pub const Error = roster.Error || error{ UnprovedBadgeArchive, UnprovedBadgeStyles, UnprovedBadgeGlyph, StaleIntrinsic, WrongOwner };
const px64 = 64;
const max_badge = 128;
const html_sha = "f3e1d6ab781c4edf4d2e375f199f577e4885481cc443ccdb7a40fd30ad117275";
pub const Sources = struct { doc: dom.Document, roster: roster.Roster, generation: u64, html: []const u8 };
pub const Reader = struct { ctx: *const anyopaque, at: *const fn (*const anyopaque, u16) ?css.Computed };
pub const Glyph = struct { advance_64: u32, glyphs: [2]u16 };
pub const Shape = struct {
    ctx: *const anyopaque,
    /// The authenticated native monospace owner. Font selection is kept
    /// in the font broker, not inferred from two numeric advances.
    label: *const fn (*const anyopaque, css.Computed, []const u8) ?Glyph,
};
pub const Badge = struct {
    source: roster.Interval,
    generation: u64,
    border_inline_64: u32,
    border_block_64: u32,
    glyph_inline_64: u32,
    pad_64: [4]u32,
    edge_64: [4]u32,
    content_block_64: u32,
    stripe_inline_64: u32,
    glyphs: [2]u16,
};

fn pinned(bytes: []const u8, expected: []const u8) bool {
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &hash, .{});
    return std.mem.eql(u8, &std.fmt.bytesToHex(hash, .lower), expected);
}
fn sourceSlice(whole: []const u8, part: []const u8) bool {
    const p = @intFromPtr(part.ptr);
    const b = @intFromPtr(whole.ptr);
    return part.len != 0 and p >= b and p - b <= whole.len and part.len <= whole.len - (p - b);
}
/// Call only after the existing capture sink authenticates both
/// exact stylesheets and completion. The native shaping provider checks the
/// same verified capture internally, again at the measurement boundary.
pub fn bind(doc: dom.Document, raw: []const u8, exact_capture: bool, owner: u16, generation: u64) Error!Sources {
    if (generation == 0 or !exact_capture or !pinned(raw, html_sha))
        return error.UnprovedBadgeArchive;
    const source = try roster.collect(doc, owner);
    if (source.len != 6) return error.UnprovedBadgeArchive;
    for (doc.nodes[source.owner.first..source.owner.end]) |node|
        if (!sourceSlice(raw, node.value)) return error.UnprovedBadgeArchive;
    for (source.triplets, 1..) |t, i| {
        const ordinal = doc.nodes[t.label_text].value;
        if (ordinal.len != 2 or ordinal[0] != '0' or ordinal[1] != '0' + @as(u8, @intCast(i))) return error.UnprovedBadgeArchive;
    }
    return .{ .doc = doc, .roster = source, .generation = generation, .html = raw };
}
fn dimension(style: css.Style) Error![2]u32 {
    const w = style.width orelse return error.UnprovedBadgeStyles;
    const h = style.height orelse return error.UnprovedBadgeStyles;
    if (w != .px or h != .px or w.px == 0 or h.px == 0 or w.px > max_badge or h.px > max_badge)
        return error.UnprovedBadgeStyles;
    return .{ w.px * px64, h.px * px64 };
}
fn pads(style: css.Style) Error![4]u32 {
    var out: [4]u32 = @splat(0);
    for ([_]?css.PaddingLength{ style.padding_top, style.padding_right, style.padding_bottom, style.padding_left }, &out) |v, *n| if (v) |p| {
        if (p != .px or p.px > max_badge) return error.UnprovedBadgeStyles;
        n.* = p.px * px64;
    };
    return out;
}
fn edges(style: css.Style, want_visible: bool) Error![4]u32 {
    const b = style.borders orelse return if (want_visible or style.border_width != null) error.UnprovedBadgeStyles else @splat(0);
    var out: [4]u32 = undefined;
    for (b.edges, &out) |edge, *n| {
        if (edge.style == .hidden or edge.width > max_badge or (edge.width != 0 and edge.style != .solid) or
            (want_visible != (edge.width != 0))) return error.UnprovedBadgeStyles;
        n.* = edge.width * px64;
    }
    return out;
}
fn fitsRole(s: css.Style) bool {
    return (s.position orelse .static) == .static and (s.float orelse .none) == .none and
        (s.overflow_x orelse .visible) == .visible and (s.overflow_y orelse .visible) == .visible and
        (s.opacity orelse 1) == 1 and (s.visibility orelse .visible) == .visible and
        s.transform == null and s.translate == null and s.min_width == null and s.max_width == null and
        s.min_height == null and s.max_height == null and s.aspect_ratio == null;
}

pub const Request = struct {
    generation: u64,
    source: roster.Interval,
    badge: u16,
    label: u16,
    text: u16,
};
pub fn measure(src: *const Sources, r: Request, style: Reader, glyph: Shape) Error!Badge {
    if (r.generation != src.generation) return error.StaleIntrinsic;
    const index = for (src.roster.triplets, 0..) |item, i| {
        if (std.meta.eql(item.badge_wrap, r.source)) break i;
    } else return error.WrongOwner;
    const t = src.roster.triplets[index];
    if (r.badge != t.badge or r.label != t.label or r.text != t.label_text or src.doc.nodes[r.text].parent != r.label)
        return error.WrongOwner;
    const text = src.doc.nodes[r.text].value;
    if (!sourceSlice(src.html, text) or text.len != 2 or text[0] != '0' or text[1] != '1' + @as(u8, @intCast(index))) return error.UnprovedBadgeArchive;
    const box = (style.at(style.ctx, r.badge) orelse return error.UnprovedBadgeStyles).style;
    const stripe = (style.at(style.ctx, t.stripe) orelse return error.UnprovedBadgeStyles).style;
    const label = style.at(style.ctx, r.label) orelse return error.UnprovedBadgeStyles;
    if (!fitsRole(box) or !fitsRole(stripe) or !fitsRole(label.style) or box.display != .grid or
        box.box_sizing != .border_box or stripe.box_sizing != .border_box or label.style.display != .grid)
        return error.UnprovedBadgeStyles;
    const border = try dimension(box);
    const stripe_box = try dimension(stripe);
    const pad = try pads(box);
    const edge = try edges(box, true);
    const horizontal = pad[1] + pad[3] + edge[1] + edge[3];
    const vertical = pad[0] + pad[2] + edge[0] + edge[2];
    if (horizontal >= border[0] or vertical >= border[1]) return error.UnprovedBadgeStyles;
    const inner = border[0] - horizontal;
    if (stripe_box[0] > inner or stripe_box[1] != border[1]) return error.UnprovedBadgeStyles;
    const run = glyph.label(glyph.ctx, label, text) orelse return error.UnprovedBadgeGlyph;
    if (run.advance_64 == 0 or run.advance_64 > stripe_box[0] or run.glyphs[0] == 0 or run.glyphs[1] == 0)
        return error.UnprovedBadgeGlyph;
    return .{
        .source = t.badge_wrap,
        .generation = r.generation,
        .border_inline_64 = border[0],
        .border_block_64 = border[1],
        .glyph_inline_64 = run.advance_64,
        .pad_64 = pad,
        .edge_64 = edge,
        .content_block_64 = border[1] - vertical,
        .stripe_inline_64 = stripe_box[0],
        .glyphs = run.glyphs,
    };
}
