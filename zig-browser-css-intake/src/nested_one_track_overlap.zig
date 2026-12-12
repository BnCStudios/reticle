//! Closed local geometry for two explicit in-flow items in one definite
//! track. Source, normal flow, and final paint authority remain separate.
const std = @import("std");
const grid = @import("layout").grid;

pub const Error = error{UnprovedOneTrackOverlap};
const stop = error.UnprovedOneTrackOverlap;
pub const Size = struct { width: u32, height: u32 };
pub const Rect = grid.Rect;
pub const Role = enum { border, carrier, stripe, foreground };

pub const Source = struct {
    parent: u32,
    outer: u32,
    carrier: u32,
    stripe: u32,
    foreground: u32,
    text: u32,
    generation: u64,

    pub fn valid(s: Source) bool {
        return s.generation != 0 and s.parent != 0 and s.parent < s.outer and
            s.outer < s.carrier and s.carrier < s.stripe and s.stripe < s.foreground and s.foreground < s.text;
    }

    pub fn id(s: Source, role: Role) u32 {
        return switch (role) {
            .border => s.outer,
            .carrier => s.carrier,
            .stripe => s.stripe,
            .foreground => s.foreground,
        };
    }
};

pub const Used = struct {
    source: Source,
    offer: Size,
    rects: [4]Rect,
    run: Rect,
    baseline: u32,

    pub fn rect(self: *const Used, role: Role) Rect {
        return self.rects[@backingInt(role)];
    }
};

/// Refer only to source-backed computed winners and font contributions.
/// The normal caller must establish a definite border-box and bounded
/// purposefully overlapping placement; this accepts no DOM/site claims.
pub const Input = struct {
    source: Source,
    offer: Size,
    outer: Size,
    border: u32,
    rows: grid.Track,
    columns: grid.Track,
    placement: [2]grid.AuthoredLines,
    stripe: Size,
    advance: u32,
    strut: u32,
    above: u32,
};

fn definite(t: grid.Track) bool {
    return switch (t) {
        .flex => |f| f.minimum == .px_64 and f.minimum.px_64 == 0 and f.factor == grid.scale and !f.minimum_is_auto,
        else => false,
    };
}

fn center(outer: u32, inner: u32) Error!u32 {
    return if (inner > outer) stop else (outer - inner) / 2;
}

pub noinline fn measure(in: *const Input) Error!Used {
    const w = in.outer.width;
    const h = in.outer.height;
    const edge = in.border;
    if (!in.source.valid() or edge == 0 or w > in.offer.width or h > in.offer.height or
        in.offer.width > grid.max_extent or in.offer.height > grid.max_extent or
        @as(u64, edge) * 2 >= w or @as(u64, edge) * 2 >= h or
        !definite(in.rows) or !definite(in.columns) or
        in.stripe.width == 0 or in.stripe.height == 0 or in.advance == 0 or
        in.strut == 0 or in.above == 0 or in.above > in.strut)
        return stop;

    var items: [2]grid.Item = undefined;
    const leads = grid.canonicalAuthored(1, 1, &in.placement, &items) catch return stop;
    if (leads.columns != 0 or leads.rows != 0) return stop;
    for (items) |item| {
        // Two auto-placed items in a 1×1 Grid must not both be declared
        // to occupy its original explicit track.
        if (item.column_start != 0 or item.row_start != 0 or item.column_span != 1 or item.row_span != 1)
            return stop;
    }
    const iw = w - 2 * edge;
    const ih = h - 2 * edge;
    var placed: [2]grid.Placed = undefined;
    const options = grid.Options{
        .columns = .{ .tracks = &.{in.columns}, .available = iw },
        .rows = .{ .tracks = &.{in.rows}, .available = ih },
    };
    const logical = grid.placeResolved(options, &items, &.{ .{ .row = 0, .column = 0 }, .{ .row = 0, .column = 0 } }, &placed) catch return stop;
    if (logical.width != iw or logical.height != ih) return stop;
    for (placed) |cell| {
        if (cell.area.x != 0 or cell.area.y != 0 or cell.area.width != iw or cell.area.height != ih) return stop;
    }
    // Real inner centers can overhang their track vertically. Keep the
    // full stripe/text within the outer box rather than clipping to iw×ih.
    if (in.stripe.width > iw or in.advance > iw) return stop;
    const tile = Rect{ .x = 0, .y = 0, .width = w, .height = h };
    const item = Rect{ .x = edge, .y = edge, .width = iw, .height = ih };
    const stripe = Rect{ .x = try center(w, in.stripe.width), .y = try center(h, in.stripe.height), .width = in.stripe.width, .height = in.stripe.height };
    const text = Rect{ .x = try center(w, in.advance), .y = try center(h, in.strut), .width = in.advance, .height = in.strut };
    return .{ .source = in.source, .offer = in.offer, .rects = .{ tile, item, stripe, item }, .run = text, .baseline = text.y + in.above };
}

pub const OwnerBox = struct { id: u32, box: Rect };

/// A different source or changed used parent geometry never substitutes
/// for the genuine wrapper. No painter or event writer is called here.
pub fn bindFinal(used: *const Used, generation: u64, host: OwnerBox, actual: [4]OwnerBox) Error!void {
    const parent = host.box;
    if (host.id != used.source.parent or generation != used.source.generation or parent.width != used.offer.width or parent.height != used.offer.height or
        @as(u64, parent.x) + parent.width > grid.max_extent or @as(u64, parent.y) + parent.height > grid.max_extent)
        return stop;
    for (used.rects, actual, 0..) |r, owner, i| {
        const expected = Rect{ .x = parent.x + r.x, .y = parent.y + r.y, .width = r.width, .height = r.height };
        if (owner.id != used.source.id(@fromBackingInt(@intCast(i))) or !std.meta.eql(expected, owner.box)) return stop;
    }
}

const first = grid.AuthoredLines{ .column_start = .{ .positive = 1 }, .row_start = .{ .positive = 1 } };
const track = grid.Track{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = grid.scale } };
const immutable_fixture = Input{
    .source = .{ .parent = 855, .outer = 856, .carrier = 857, .stripe = 858, .foreground = 859, .text = 860, .generation = 1 },
    .offer = .{ .width = 1793, .height = 7424 },
    .outer = .{ .width = 1792, .height = 1792 },
    .border = 64,
    .rows = track,
    .columns = track,
    .placement = .{ first, first },
    .stripe = .{ .width = 1280, .height = 1792 },
    .advance = 899,
    .strut = 1792,
    .above = 1088,
};

test "original badge carries the independent stretched item and real stripe overlap" {
    const used = try measure(&immutable_fixture);
    try std.testing.expectEqual(Rect{ .x = 64, .y = 64, .width = 1664, .height = 1664 }, used.rect(.carrier));
    try std.testing.expectEqual(used.rect(.carrier), used.rect(.foreground));
    try std.testing.expectEqual(Rect{ .x = 256, .y = 0, .width = 1280, .height = 1792 }, used.rect(.stripe));
    try std.testing.expectEqual(Rect{ .x = 446, .y = 0, .width = 899, .height = 1792 }, used.run);
    try std.testing.expectEqual(@as(u32, 1088), used.baseline);
    const host = OwnerBox{ .id = 855, .box = .{ .x = 22528, .y = 34496, .width = 1793, .height = 7424 } };
    const boxes: [4]OwnerBox = .{
        .{ .id = 856, .box = .{ .x = 22528, .y = 34496, .width = 1792, .height = 1792 } },
        .{ .id = 857, .box = .{ .x = 22592, .y = 34560, .width = 1664, .height = 1664 } },
        .{ .id = 858, .box = .{ .x = 22784, .y = 34496, .width = 1280, .height = 1792 } },
        .{ .id = 859, .box = .{ .x = 22592, .y = 34560, .width = 1664, .height = 1664 } },
    };
    try bindFinal(&used, 1, host, boxes);
    try std.testing.expectError(stop, bindFinal(&used, 2, host, boxes));
    var clipped = boxes;
    clipped[2].box.height = 1664;
    try std.testing.expectError(stop, bindFinal(&used, 1, host, clipped));
    var moved = boxes;
    moved[2].id = 857;
    try std.testing.expectError(stop, bindFinal(&used, 1, host, moved));
}

test "independent geometry resolves different dimensions; false overlap and insufficient offers hold" {
    var input = immutable_fixture;
    input.source = .{ .parent = 1, .outer = 2, .carrier = 3, .stripe = 4, .foreground = 5, .text = 6, .generation = 77 };
    input.offer = .{ .width = 3008, .height = 6144 };
    input.outer = .{ .width = 2432, .height = 1920 };
    input.border = 128;
    input.stripe = .{ .width = 1792, .height = 1856 };
    input.advance = 880;
    input.strut = 1600;
    const different = try measure(&input);
    try std.testing.expectEqual(Rect{ .x = 128, .y = 128, .width = 2176, .height = 1664 }, different.rect(.carrier));
    try std.testing.expectEqual(Rect{ .x = 320, .y = 32, .width = 1792, .height = 1856 }, different.rect(.stripe));
    try std.testing.expectEqual(Rect{ .x = 776, .y = 160, .width = 880, .height = 1600 }, different.run);
    var invalid = input;
    invalid.placement[1].column_start = .auto;
    try std.testing.expectError(stop, measure(&invalid));
    invalid = input;
    invalid.placement[1].row_start = .{ .positive = 2 };
    try std.testing.expectError(stop, measure(&invalid));
    invalid = input;
    invalid.offer.width = invalid.outer.width - 1;
    try std.testing.expectError(stop, measure(&invalid));
    invalid = input;
    invalid.stripe.height = invalid.outer.height + 1;
    try std.testing.expectError(stop, measure(&invalid));
    invalid = input;
    invalid.rows.flex.minimum_is_auto = true;
    try std.testing.expectError(stop, measure(&invalid));
}
