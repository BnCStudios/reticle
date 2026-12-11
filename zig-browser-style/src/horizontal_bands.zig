//! Closed resolved same-axis three-band CSS gradient recipe. No markup or I/O.
const std = @import("std");
const colors = @import("color_cssom.zig");
const font = @import("font_length.zig");
const ws = " \n\r\t\x0c";
pub const Error = error{UnsupportedBands};
pub const Color = [4]u8;
pub const Position = struct { x: f64, y: f64 };
pub const Bands = struct { first_end: f64, second_end: f64, color: [3]Color };
pub const Rect = struct { x: f64, y: f64, w: f64, h: f64 };
pub const Paint = struct { rect: Rect, color: Color };
pub const PaintList = struct { items: [3]Paint = undefined, count: u8 = 0 };

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, ws);
}
fn percent(raw: []const u8) Error!f64 {
    if (raw.len < 2 or raw[raw.len - 1] != '%') return error.UnsupportedBands;
    const n = font.number(raw[0 .. raw.len - 1]) orelse return error.UnsupportedBands;
    if (n < 0 or n > 100) return error.UnsupportedBands;
    return n / 100;
}
pub fn parsePosition(raw: []const u8) Error!Position {
    var tokens = std.mem.tokenizeAny(u8, raw, ws);
    const first = tokens.next() orelse return error.UnsupportedBands;
    const second = tokens.next() orelse return error.UnsupportedBands;
    if (std.ascii.eqlIgnoreCase(first, "left")) {
        if (!std.ascii.eqlIgnoreCase(tokens.next() orelse return error.UnsupportedBands, "top")) return error.UnsupportedBands;
        const fourth = tokens.next() orelse return error.UnsupportedBands;
        if (tokens.next() != null) return error.UnsupportedBands;
        return .{ .x = try percent(second), .y = try percent(fourth) };
    }
    if (tokens.next() != null) return error.UnsupportedBands;
    return .{ .x = try percent(first), .y = try percent(second) };
}

const Stop = struct { ink: Color, p: f64 };
fn split(input: *[]const u8) Error![]const u8 {
    const raw = input.*;
    var depth: usize = 0;
    for (raw, 0..) |c, i| switch (c) {
        '(' => {
            depth += 1;
            if (depth > 2) return error.UnsupportedBands;
        },
        ')' => {
            if (depth == 0) return error.UnsupportedBands;
            depth -= 1;
        },
        ',' => if (depth == 0) {
            input.* = raw[i + 1 ..];
            return trim(raw[0..i]);
        },
        '\\', '\'', '"', 0 => return error.UnsupportedBands,
        else => {},
    };
    if (depth != 0) return error.UnsupportedBands;
    input.* = "";
    return trim(raw);
}
fn stop(raw: []const u8) Error!Stop {
    const space = std.mem.lastIndexOfAny(u8, raw, ws) orelse return error.UnsupportedBands;
    const ink = colors.paintSolidBackground(trim(raw[0..space]), .{}) orelse return error.UnsupportedBands;
    if (ink[3] != 0 and ink[3] != 255) return error.UnsupportedBands;
    const position = trim(raw[space..]);
    return .{ .ink = ink, .p = if (std.mem.eql(u8, position, "0") or std.ascii.eqlIgnoreCase(position, "0px")) 0 else try percent(position) };
}
pub fn parse(raw: []const u8) Error!Bands {
    const s = trim(raw);
    const prefix = "linear-gradient(";
    if (s.len <= prefix.len + 1 or s.len > 512 or !std.ascii.startsWithIgnoreCase(s, prefix) or s[s.len - 1] != ')')
        return error.UnsupportedBands;
    var terms = s[prefix.len .. s.len - 1];
    if (!std.ascii.eqlIgnoreCase(try split(&terms), "to right")) return error.UnsupportedBands;
    var points: [6]Stop = undefined;
    for (&points) |*part| part.* = try stop(try split(&terms));
    if (terms.len != 0 or points[0].p != 0 or points[5].p != 1 or
        points[1].p != points[2].p or points[3].p != points[4].p or
        points[0].p >= points[1].p or points[1].p >= points[3].p or points[3].p >= points[5].p)
        return error.UnsupportedBands;
    var recipe: Bands = .{ .first_end = points[1].p, .second_end = points[3].p, .color = undefined };
    for (&recipe.color, 0..) |*target, i| {
        if (!std.mem.eql(u8, &points[2 * i].ink, &points[2 * i + 1].ink)) return error.UnsupportedBands;
        target.* = points[2 * i].ink;
    }
    return recipe;
}

/// The caller must supply the actual CSS fragment's positioning box.
/// No API substitutes an aggregate bounding box for wrapped clone.
pub fn place(recipe: Bands, pos: Position, area: Rect, width_scale: f64, height: f64) Error!PaintList {
    for ([_]f64{ area.x, area.y, area.w, area.h, width_scale, height, pos.x, pos.y, recipe.first_end, recipe.second_end }) |n|
        if (!std.math.isFinite(n)) return error.UnsupportedBands;
    if (area.w <= 0 or area.h <= 0 or area.w > 8192 or area.h > 512 or width_scale <= 0 or width_scale > 8 or
        height <= 0 or height > 32 or pos.x < 0 or pos.x > 1 or pos.y < 0 or pos.y > 1 or
        recipe.first_end <= 0 or recipe.second_end >= 1 or recipe.first_end >= recipe.second_end)
        return error.UnsupportedBands;
    const width = area.w * width_scale;
    const tx = area.x + (area.w - width) * pos.x;
    const ty = area.y + (area.h - height) * pos.y;
    const top = @max(area.y, ty);
    const bottom = @min(area.y + area.h, ty + height);
    var out: PaintList = .{};
    if (top >= bottom) return out;
    const edges = [_]f64{ 0, recipe.first_end, recipe.second_end, 1 };
    for (recipe.color, 0..) |ink, i| {
        if (ink[3] == 0) continue;
        if (ink[3] != 255) return error.UnsupportedBands;
        const x1 = @max(area.x, tx + edges[i] * width);
        const x2 = @min(area.x + area.w, tx + edges[i + 1] * width);
        if (x1 < x2) {
            out.items[out.count] = .{ .rect = .{ .x = x1, .y = top, .w = x2 - x1, .h = bottom - top }, .color = ink };
            out.count += 1;
        }
    }
    return out;
}

test "actual unequal-width fragment placements preserve ordering and transparent middle" {
    const baseline = try parse("linear-gradient(to right,#168a45 0,#168a45 33%,transparent 33%,transparent 66%,#a32537 66%,#a32537 100%)");
    const swapped = try parse("linear-gradient(to right,#a32537 0,#a32537 33%,transparent 33%,transparent 66%,#168a45 66%,#168a45 100%)");
    for ([_]f64{ 130.046875, 101.15625, 115.59375 }, 0..) |width, i| {
        const area: Rect = .{ .x = 10, .y = 12 + 32 * @as(f64, @floatFromInt(i)), .w = width, .h = 28 };
        const left = try place(baseline, try parsePosition("0% 100%"), area, 4, 2);
        const mid = try place(baseline, try parsePosition("50% 100%"), area, 4, 2);
        const right = try place(baseline, try parsePosition("left 100% top 100%"), area, 4, 2);
        try std.testing.expectEqual(@as(u8, 0), mid.count);
        try std.testing.expectEqual(@as(u8, 1), left.count);
        try std.testing.expectEqual(@as(u8, 1), right.count);
        try std.testing.expectEqual(Color{ 22, 138, 69, 255 }, left.items[0].color);
        try std.testing.expectEqual(Color{ 163, 37, 55, 255 }, right.items[0].color);
        try std.testing.expectEqualDeep(Rect{ .x = 10, .y = area.y + 26, .w = width, .h = 2 }, right.items[0].rect);
        try std.testing.expectEqual(right.items[0].color, (try place(swapped, try parsePosition("0% 100%"), area, 4, 2)).items[0].color);
    }
}

test "omitted interpolation and decreasing positions stay explicitly unproved" {
    for ([_][]const u8{
        "linear-gradient(to right,#168a45 0,transparent,#a32537 100%)",
        "linear-gradient(to right,#168a45 0,#168a45 60%,#a32537 20%,#a32537 100%)",
        "linear-gradient(to right,#168a45 0,#168a45 33%,red 33%,transparent 66%,#a32537 66%,#a32537 100%)",
        "linear-gradient(to left,#168a45 0,#168a45 33%,transparent 33%,transparent 66%,#a32537 66%,#a32537 100%)",
    }) |raw| try std.testing.expectError(error.UnsupportedBands, parse(raw));
}
