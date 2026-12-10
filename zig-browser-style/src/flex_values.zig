//! Bounded flex and box alignment declaration vocabulary.
//! https://www.w3.org/TR/css-flexbox-1/
//! https://www.w3.org/TR/css-align-3/
//! The renderer independently validates which placements it can paint.
const std = @import("std");
const Visual = @import("visual_values.zig");
const font = @import("font_length.zig");
const css_number = font.number;

pub const Direction = enum { row, row_reverse, column, column_reverse };
pub const Wrap = enum { nowrap, wrap, wrap_reverse };
pub const Justify = enum {
    normal,
    start,
    end,
    flex_start,
    flex_end,
    left,
    right,
    center,
    space_between,
    space_around,
    space_evenly,
    stretch,
};
pub const Align = enum { normal, start, end, flex_start, flex_end, self_start, self_end, center, stretch, baseline };
pub const Flow = struct { direction: Direction = .row, wrap: Wrap = .nowrap };
pub const Wide = enum { inherit, initial, unset, revert, revert_layer };

pub fn word(comptime T: type, raw: []const u8) ?T {
    for (std.enums.values(T)) |value| {
        const spelling = @tagName(value);
        if (spelling.len != raw.len) continue;
        for (spelling, raw) |expected, actual| {
            if ((if (expected == '_') @as(u8, '-') else expected) != std.ascii.toLower(actual)) break;
        } else return value;
    }
    return null;
}

pub fn flow(raw: []const u8) error{UnsupportedValue}!Flow {
    var it: Visual.Tokens = .{ .raw = raw };
    var result: Flow = .{};
    var direction = false;
    var wrap = false;
    while (try it.next()) |token| {
        if (word(Direction, token)) |value| {
            if (direction) return error.UnsupportedValue;
            result.direction = value;
            direction = true;
        } else if (word(Wrap, token)) |value| {
            if (wrap) return error.UnsupportedValue;
            result.wrap = value;
            wrap = true;
        } else return error.UnsupportedValue;
    }
    if (!direction and !wrap) return error.UnsupportedValue;
    return result;
}

pub const GapTokens = struct { row: []const u8, column: []const u8 };

pub fn gaps(raw: []const u8) error{UnsupportedValue}!GapTokens {
    var it: Visual.Tokens = .{ .raw = raw };
    const row = (try it.next()) orelse return error.UnsupportedValue;
    const next = try it.next();
    if (next) |column| {
        if (word(Wide, row) != null or word(Wide, column) != null) return error.UnsupportedValue;
    }
    const column = next orelse row;
    if (try it.next() != null) return error.UnsupportedValue;
    return .{ .row = row, .column = column };
}

test "flex-flow selects defaults and rejects two keywords of the same category" {
    const reverse = try flow("WRAP column-reverse");
    try std.testing.expectEqual(Flow{ .direction = .column_reverse, .wrap = .wrap }, reverse);
    try std.testing.expectEqual(Flow{ .direction = .column }, try flow("column"));
    try std.testing.expectEqual(Flow{ .wrap = .wrap_reverse }, try flow("wrap-reverse"));
    try std.testing.expectEqual(Justify.space_between, word(Justify, "space-between").?);
    try std.testing.expectEqual(Align.self_end, word(Align, "SELF-END").?);
    try std.testing.expectError(error.UnsupportedValue, flow("row row-reverse"));
    try std.testing.expectError(error.UnsupportedValue, flow("wrap nowrap"));
    try std.testing.expectError(error.UnsupportedValue, flow("row reverse"));
    try std.testing.expectError(error.UnsupportedValue, gaps("1px 2px 3px"));
}

pub const Basis = union(enum) { auto, content, px: u32, percent: u32 };
pub const SelfAlignment = enum { auto, normal, start, end, flex_start, flex_end, self_start, self_end, center, stretch, baseline };
pub const Size = struct { grow: f64 = 0, shrink: f64 = 1, basis: Basis = .auto, deferred_basis: ?font.Length = null };

pub fn factor(raw: []const u8) error{UnsupportedValue}!f64 {
    const number = css_number(raw) orelse return error.UnsupportedValue;
    if (number < 0 or number > 10000) return error.UnsupportedValue;
    return number;
}

pub fn basisValue(raw: []const u8) error{UnsupportedValue}!Basis {
    if (std.ascii.eqlIgnoreCase(raw, "auto")) return .auto;
    if (std.ascii.eqlIgnoreCase(raw, "content")) return .content;
    if (std.mem.eql(u8, raw, "0")) return .{ .px = 0 };
    const px = raw.len > 2 and std.ascii.eqlIgnoreCase(raw[raw.len - 2 ..], "px");
    const percent = raw.len > 1 and raw[raw.len - 1] == '%';
    if (!px and !percent) return error.UnsupportedValue;
    const part = raw[0 .. raw.len - @as(usize, if (px) 2 else 1)];
    const number = try factor(part);
    if (@trunc(number) != number or number > 32768) return error.UnsupportedValue;
    return if (px) .{ .px = @intFromFloat(number) } else .{ .percent = @intFromFloat(number) };
}

pub fn deferredBasis(raw: []const u8) ?font.Length {
    // Physical units share font/box CSS Values' canonical conversion,
    // including the wide intermediate that avoids an off-by-one boundary.
    if (font.parsePhysical(raw)) |length|
        return if (length.magnitude < 0) null else length;
    const length = font.parse(raw) orelse return null;
    if (length.magnitude < 0 or (length.unit != .em and length.unit != .rem)) return null;
    return length;
}

// The third number is a basis only when exactly zero. Keep this proven
// invalid shape separate from unsupported but possibly valid basis units.
pub fn invalidUnitlessBasis(raw: []const u8) bool {
    var tokens = Visual.Tokens{ .raw = raw };
    for (0..2) |_| {
        const part = (tokens.next() catch return false) orelse return false;
        _ = factor(part) catch return false;
    }
    const third = (tokens.next() catch return false) orelse return false;
    const magnitude = css_number(third) orelse return false;
    return magnitude != 0 and (tokens.next() catch return false) == null;
}

pub fn sizing(raw: []const u8) error{UnsupportedValue}!Size {
    if (std.ascii.eqlIgnoreCase(raw, "none")) return .{ .shrink = 0 };
    if (std.ascii.eqlIgnoreCase(raw, "auto")) return .{ .grow = 1 };
    var it = Visual.Tokens{ .raw = raw };
    var factors: [2]f64 = undefined;
    var count: usize = 0;
    var basis: ?Basis = null;
    var deferred_basis: ?font.Length = null;
    var factor_group_closed = false;
    while (try it.next()) |token| {
        if (count < 2 and !factor_group_closed) {
            if (factor(token)) |weight| {
                factors[count] = weight;
                count += 1;
                continue;
            } else |_| {}
        }
        if (basis != null or deferred_basis != null) return error.UnsupportedValue;
        if (deferredBasis(token)) |length| {
            deferred_basis = length;
        } else {
            basis = try basisValue(token);
        }
        if (count != 0) factor_group_closed = true;
    }
    if (count == 0 and basis == null and deferred_basis == null) return error.UnsupportedValue;
    return .{
        .grow = if (count > 0) factors[0] else 1,
        .shrink = if (count > 1) factors[1] else 1,
        .basis = basis orelse .{ .percent = 0 },
        .deferred_basis = deferred_basis,
    };
}

test "flex unitless basis distinguishes invalid dimensions from unsupported values" {
    try std.testing.expect(invalidUnitlessBasis("0 1 4"));
    try std.testing.expect(invalidUnitlessBasis("0 1 -4"));
    for ([_][]const u8{ "0 1 0", "0 1 4em", "0 1 4q", "0 1 4 5", "0 1 auto", "0 1", "0 1 calc(1px)" }) |value|
        try std.testing.expect(!invalidUnitlessBasis(value));
}
