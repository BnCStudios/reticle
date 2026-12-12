//! Local used-value geometry for a paragraph followed by a centred,
//! intrinsic inline-flex link with a leading and trailing graphic.
//! No source identity, SVG clip validity or offscreen decision is inferred.
const std = @import("std");
const types = @import("contained_preview.zig");
pub const Rect = types.Rect;
pub const Edges = types.Edges;
pub const Error = error{UnprovedContainedTailAction};

pub const Input = struct {
    tail_source: u16,
    paragraph_source: u16,
    carrier_source: u16,
    link_source: u16,
    before_svg: u16,
    label_source: u16,
    after_svg: u16,
    inline_offer: i32,
    paragraph_inline: i32,
    paragraph_block: i32,
    link_before: i32,
    link_padding: Edges,
    leading_gap: i32,
    trailing_gap: i32,
    label_inline: i32,
    label_strut: i32,
    icons: [2][2]i32,
};

pub const Used = struct {
    paragraph: Rect,
    link: Rect,
    label: Rect,
    before: Rect,
    after: Rect,
    block: i32,
};

const limit: i32 = 4096 * 64;
fn positive(x: i32) bool {
    return x > 0 and x <= limit;
}
fn gap(x: i32) bool {
    return x >= 0 and x <= 512 * 64;
}
fn center(span: i32, material: i32) Error!i32 {
    if (span < material or @rem(span - material, 2) != 0) return error.UnprovedContainedTailAction;
    return @divExact(span - material, 2);
}

pub fn place(i: Input) Error!Used {
    const err = error.UnprovedContainedTailAction;
    if (i.tail_source == 0 or !(i.tail_source < i.paragraph_source and i.paragraph_source < i.carrier_source and
        i.carrier_source < i.link_source and i.link_source < i.before_svg and
        i.before_svg < i.label_source and i.label_source < i.after_svg)) return err;
    if (!positive(i.inline_offer) or !positive(i.paragraph_inline) or !positive(i.paragraph_block) or
        !gap(i.link_before) or !gap(i.leading_gap) or !gap(i.trailing_gap) or
        !gap(i.link_padding.top) or !gap(i.link_padding.right) or !gap(i.link_padding.bottom) or !gap(i.link_padding.left) or
        !positive(i.label_inline) or !positive(i.label_strut)) return err;
    const before = i.icons[0];
    const after = i.icons[1];
    if (!positive(before[0]) or !positive(before[1]) or !positive(after[0]) or !positive(after[1])) return err;
    const link_inline = i.link_padding.left + before[0] + i.leading_gap + i.label_inline + i.trailing_gap + after[0] + i.link_padding.right;
    const link_x = try center(i.inline_offer, link_inline);
    const ink_block = @max(before[1], i.label_strut, after[1]);
    const link_block = i.link_padding.top + ink_block + i.link_padding.bottom;
    const link_y = i.paragraph_block + i.link_before;
    const contents_x = link_x + i.link_padding.left;
    const contents_y = link_y + i.link_padding.top;
    const label_x = contents_x + before[0] + i.leading_gap;
    return .{
        .paragraph = .{ .x = try center(i.inline_offer, i.paragraph_inline), .y = 0, .w = i.paragraph_inline, .h = i.paragraph_block },
        .link = .{ .x = link_x, .y = link_y, .w = link_inline, .h = link_block },
        .label = .{ .x = label_x, .y = contents_y + try center(ink_block, i.label_strut), .w = i.label_inline, .h = i.label_strut },
        .before = .{ .x = contents_x, .y = contents_y + try center(ink_block, before[1]), .w = before[0], .h = before[1] },
        .after = .{ .x = label_x + i.label_inline + i.trailing_gap, .y = contents_y + try center(ink_block, after[1]), .w = after[0], .h = after[1] },
        .block = link_y + link_block,
    };
}

const fixture: Input = .{
    .tail_source = 1,
    .paragraph_source = 2,
    .carrier_source = 4,
    .link_source = 5,
    .before_svg = 6,
    .label_source = 8,
    .after_svg = 9,
    .inline_offer = 768 * 64,
    .paragraph_inline = 768 * 64,
    .paragraph_block = 60 * 64,
    .link_before = 40 * 64,
    .link_padding = .{ .left = 24 * 64, .right = 24 * 64, .top = 10 * 64, .bottom = 10 * 64 },
    .leading_gap = 10 * 64,
    .trailing_gap = 0,
    .label_inline = 12634,
    .label_strut = 1360,
    .icons = .{ .{ 24 * 64, 24 * 64 }, .{ 24 * 64, 24 * 64 } },
};

test "use three equally centered inline-flex items after the actual paragraph" {
    const g = try place(fixture);
    const t = std.testing;
    try t.expectEqual(Rect{ .x = 14867, .y = 6400, .w = 19418, .h = 2816 }, g.link);
    try t.expectEqual(Rect{ .x = 16403, .y = 7040, .w = 1536, .h = 1536 }, g.before);
    try t.expectEqual(Rect{ .x = 31213, .y = 7040, .w = 1536, .h = 1536 }, g.after);
    try t.expectEqual(@as(i32, 144 * 64), g.block);
}

test "do not publish reordered, overflowing, or half-lattice material" {
    const t = std.testing;
    var i = fixture;
    i.before_svg = i.after_svg + 1;
    try t.expectError(error.UnprovedContainedTailAction, place(i));
    i = fixture;
    i.inline_offer = 240 * 64;
    try t.expectError(error.UnprovedContainedTailAction, place(i));
    i = fixture;
    i.label_strut -= 1;
    try t.expectError(error.UnprovedContainedTailAction, place(i));
}

/// A settled source owner's paint aperture. Rectangles remain in signed
/// document px64. Offscreen is useful only after validating the enclosing
/// material support (e.g. inset-only shadow and source-clipped SVG).
pub const Attach = struct {
    expected_source: u16,
    actual_source: u16,
    expected_parent: u16,
    actual_parent: u16,
    uses_current_source_revision: bool,
    proved_support: bool,
    tail: Rect,
    viewport: Rect,
};

pub const Attachment = struct {
    used: Used,
    aperture: union(enum) {
        no_intersection,
        visible_requires_owned_paint: Rect,
    },
};

fn translated(rect: Rect, to: Rect) Error!Rect {
    if (rect.x < 0 or rect.y < 0 or rect.w <= 0 or rect.h <= 0 or
        @as(i64, rect.x) + rect.w > to.w or @as(i64, rect.y) + rect.h > to.h)
        return error.UnprovedContainedTailAction;
    return .{
        .x = std.math.add(i32, to.x, rect.x) catch return error.UnprovedContainedTailAction,
        .y = std.math.add(i32, to.y, rect.y) catch return error.UnprovedContainedTailAction,
        .w = rect.w,
        .h = rect.h,
    };
}

pub fn attach(arg: Attach, geometry: Used) Error!Attachment {
    const err = error.UnprovedContainedTailAction;
    if (!arg.uses_current_source_revision or !arg.proved_support or
        arg.expected_source == 0 or arg.expected_parent == 0 or arg.expected_parent >= arg.expected_source or
        arg.expected_source != arg.actual_source or arg.expected_parent != arg.actual_parent or
        arg.tail.h != geometry.block or arg.viewport.w <= 0 or arg.viewport.h <= 0)
        return err;
    const used: Used = .{
        .paragraph = try translated(geometry.paragraph, arg.tail),
        .link = try translated(geometry.link, arg.tail),
        .label = try translated(geometry.label, arg.tail),
        .before = try translated(geometry.before, arg.tail),
        .after = try translated(geometry.after, arg.tail),
        .block = geometry.block,
    };
    const l = @max(arg.tail.x, arg.viewport.x);
    const t = @max(arg.tail.y, arg.viewport.y);
    const r = @min(@as(i64, arg.tail.x) + arg.tail.w, @as(i64, arg.viewport.x) + arg.viewport.w);
    const b = @min(@as(i64, arg.tail.y) + arg.tail.h, @as(i64, arg.viewport.y) + arg.viewport.h);
    return .{
        .used = used,
        .aperture = if (r > l and b > t)
            .{ .visible_requires_owned_paint = .{ .x = l, .y = t, .w = @intCast(r - l), .h = @intCast(b - t) } }
        else
            .no_intersection,
    };
}

test "bind all CTA material to one committed source, including visible-aperture refusal" {
    const paint = try place(fixture);
    var scope = Attach{
        .expected_source = 8,
        .actual_source = 8,
        .expected_parent = 3,
        .actual_parent = 3,
        .uses_current_source_revision = true,
        .proved_support = true,
        .tail = .{ .x = 256 * 64, .y = 3752 * 64 + 16, .w = 768 * 64, .h = 144 * 64 },
        .viewport = .{ .x = 0, .y = 0, .w = 1280 * 64, .h = 800 * 64 },
    };
    const hidden = try attach(scope, paint);
    try std.testing.expect(hidden.aperture == .no_intersection);
    try std.testing.expectEqual(@as(i32, 3752 * 64 + 16 + 6400), hidden.used.link.y);
    try std.testing.expectEqual(@as(i32, 256 * 64 + 14867), hidden.used.link.x);
    scope.viewport.y = 3752 * 64 + 16;
    const visible = try attach(scope, paint);
    try std.testing.expect(visible.aperture == .visible_requires_owned_paint);
    try std.testing.expectEqual(hidden.used, visible.used);
    scope.actual_parent = 2;
    try std.testing.expectError(error.UnprovedContainedTailAction, attach(scope, paint));
    scope.actual_parent = scope.expected_parent;
    scope.proved_support = false;
    try std.testing.expectError(error.UnprovedContainedTailAction, attach(scope, paint));
}
