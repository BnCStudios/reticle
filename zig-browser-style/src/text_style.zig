//! Bounded CSS Fonts 4 font-weight and CSS Text 3 text-align computation.
//! https://www.w3.org/TR/css-fonts-4/#font-weight-prop
//! https://www.w3.org/TR/css-text-3/#text-align-property
//! These values do not select font faces, reorder text, or position line boxes.
const std = @import("std");
const tokens = @import("line_height.zig");

pub const Align = enum { start, end, left, right, center, justify };
pub const LastAlign = enum { auto, start, end, left, right, center, justify };
pub const Wide = enum { inherit, initial, unset, revert, revert_layer };
pub const Error = error{ InvalidSyntax, UnsupportedSyntax, TextStyleLimit };
pub const initial_weight: f64 = 400;
pub const initial_align: Align = .start;

pub const Weight = union(enum) {
    absolute: f64,
    bolder,
    lighter,

    pub fn computed(self: Weight, inherited_weight: f64) f64 {
        return switch (self) {
            .absolute => |value| value,
            .bolder => if (inherited_weight < 350)
                400
            else if (inherited_weight < 550)
                700
            else if (inherited_weight < 900)
                900
            else
                inherited_weight,
            .lighter => if (inherited_weight < 100)
                inherited_weight
            else if (inherited_weight < 550)
                100
            else if (inherited_weight < 750)
                400
            else
                700,
        };
    }
};

pub const ParsedWeight = union(enum) { wide: Wide, value: Weight };
pub const Direction = enum { root, ltr, rtl, unknown };
pub const SpecifiedAlign = union(enum) {
    keyword: Align,
    webkit_match_parent,

    pub fn computed(self: SpecifiedAlign, inherited: ?Align, parent_direction: Direction) ?Align {
        if (self == .keyword) return self.keyword;
        if (parent_direction == .root) return .start;
        return switch (inherited orelse initial_align) {
            .start => switch (parent_direction) {
                .ltr => .left,
                .rtl => .right,
                else => null,
            },
            .end => switch (parent_direction) {
                .ltr => .right,
                .rtl => .left,
                else => null,
            },
            .left, .right, .center, .justify => |absolute| absolute,
        };
    }
};
pub const ParsedAlign = union(enum) { wide: Wide, value: SpecifiedAlign };

fn keyword(raw: []const u8, comptime K: type) ?K {
    for (std.enums.values(K)) |tag| {
        if (std.ascii.eqlIgnoreCase(raw, @tagName(tag))) return tag;
    }
    return null;
}

fn wide(raw: []const u8) ?Wide {
    if (std.ascii.eqlIgnoreCase(raw, "revert-layer")) return .revert_layer;
    const value = keyword(raw, Wide);
    return if (value == .revert_layer) null else value;
}

fn map(err: tokens.Error) Error {
    return switch (err) {
        error.LineHeightLimit => error.TextStyleLimit,
        error.InvalidSyntax => error.InvalidSyntax,
        else => error.UnsupportedSyntax,
    };
}

pub fn parseAlign(raw: []const u8) Error!ParsedAlign {
    const value = tokens.singleToken(raw) catch |err| return map(err);
    if (wide(value)) |directive| return .{ .wide = directive };
    if (keyword(value, Align)) |alignment| return .{ .value = .{ .keyword = alignment } };
    if (std.ascii.eqlIgnoreCase(value, "-webkit-match-parent")) return .{ .value = .webkit_match_parent };
    // Do not simplify match-parent, legacy UA alignment,
    // authored alignment characters, or future syntax to one of our modes.
    if (value.len == 0 or std.ascii.eqlIgnoreCase(value, "auto")) return error.InvalidSyntax;
    return error.UnsupportedSyntax;
}

pub fn parseWeight(raw: []const u8) Error!ParsedWeight {
    const token = tokens.singleToken(raw) catch |err| return map(err);
    if (wide(token)) |directive| return .{ .wide = directive };
    if (std.ascii.eqlIgnoreCase(token, "normal")) return .{ .value = .{ .absolute = initial_weight } };
    if (std.ascii.eqlIgnoreCase(token, "bold")) return .{ .value = .{ .absolute = 700 } };
    if (std.ascii.eqlIgnoreCase(token, "bolder")) return .{ .value = .bolder };
    if (std.ascii.eqlIgnoreCase(token, "lighter")) return .{ .value = .lighter };
    const parsed = tokens.parse(token) catch |err| switch (err) {
        // CSS lengths and percentages (including unknown unit suffixes) are
        // not valid direct CSS font-weight values.
        error.UnsupportedUnit => return error.InvalidSyntax,
        else => return map(err),
    };
    if (parsed != .number or parsed.number < 1 or parsed.number > 1000) return error.InvalidSyntax;
    return .{ .value = .{ .absolute = parsed.number } };
}

test "font-weight full numeric range, CSS number tokens, and relative weights at exact thresholds" {
    for ([_]struct { []const u8, f64 }{
        .{ "1", 1 },                     .{ "1000", 1000 }, .{ "nOrMaL", 400 }, .{ "BoLd", 700 },
        .{ "/*a*/+4.245E2/**/", 424.5 }, .{ "02e2", 200 },
    }) |case| try std.testing.expectEqual(case[1], (try parseWeight(case[0])).value.computed(400));
    for ([_][]const u8{ "-1", "0", "1000.1", "1%", "400px", "400 500", "1_00" }) |bad|
        try std.testing.expectError(error.InvalidSyntax, parseWeight(bad));
    try std.testing.expectError(error.UnsupportedSyntax, parseWeight("calc(500 - 100)"));
    for ([_][3]f64{
        .{ 1, 400, 1 },     .{ 99.5, 400, 99.5 }, .{ 100, 400, 100 }, .{ 349.5, 400, 100 },
        .{ 350, 700, 100 }, .{ 549.5, 700, 100 }, .{ 550, 900, 400 }, .{ 749.5, 900, 400 },
        .{ 750, 900, 700 }, .{ 899.5, 900, 700 }, .{ 900, 900, 700 }, .{ 1000, 1000, 700 },
    }) |case| {
        try std.testing.expectEqual(case[1], @as(Weight, .bolder).computed(case[0]));
        try std.testing.expectEqual(case[2], @as(Weight, .lighter).computed(case[0]));
    }
}

test "text-align stays logical until layout and unsupported effects never alias to implemented modes" {
    for (std.enums.values(Align)) |value| try std.testing.expectEqual(value, (try parseAlign(@tagName(value))).value.keyword);
    try std.testing.expectEqual(Align.end, (try parseAlign(" /*lead*/ END /**/")).value.keyword);
    try std.testing.expectError(error.InvalidSyntax, parseAlign("auto"));
    try std.testing.expectEqual(Wide.revert_layer, (try parseAlign("revert-layer")).wide);
    try std.testing.expectEqual(Wide.revert, (try parseWeight("revert")).wide);
    for ([_][]const u8{ "justify-all", "match-parent", "-webkit-center", "'.'" }) |raw|
        try std.testing.expectError(error.UnsupportedSyntax, parseAlign(raw));
}
