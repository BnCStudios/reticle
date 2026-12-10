//! Generated horizontal border image: transparent corners and side slices,
//! two stretched colored edge patches. Holds unrepresented paint.
const std = @import("std");
const colors = @import("color_cssom.zig");
const font = @import("font_length.zig");
const ws = " \t\r\n\x0c";
pub const Error = error{UnsupportedBorderImage};
pub const Recipe = struct { first_px: f64, end_inset_px: f64, ink: [4]u8 };
pub const Rect = struct { x: i32, y: i32, width: u32, height: u32 };

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, ws);
}
fn token(input: *[]const u8) Error![]const u8 {
    const s = input.*;
    var depth: usize = 0;
    for (s, 0..) |c, i| switch (c) {
        '(' => {
            depth += 1;
            if (depth > 3) return error.UnsupportedBorderImage;
        },
        ')' => {
            if (depth == 0) return error.UnsupportedBorderImage;
            depth -= 1;
        },
        ',' => if (depth == 0) {
            input.* = s[i + 1 ..];
            return trim(s[0..i]);
        },
        '\\', '\'', '"', 0 => return error.UnsupportedBorderImage,
        else => {},
    };
    if (depth != 0) return error.UnsupportedBorderImage;
    input.* = "";
    return trim(s);
}
fn px(s: []const u8) Error!f64 {
    if (s.len < 3 or !std.ascii.eqlIgnoreCase(s[s.len - 2 ..], "px")) return error.UnsupportedBorderImage;
    const n = font.number(s[0 .. s.len - 2]) orelse return error.UnsupportedBorderImage;
    if (!std.math.isFinite(n) or n < 0 or n > 8192) return error.UnsupportedBorderImage;
    return n;
}
const Stop = struct { ink: [4]u8, inset: f64 };
fn stop(s: []const u8, far: bool) Error!Stop {
    var pos: usize = undefined;
    var length: f64 = undefined;
    if (far) {
        pos = std.mem.indexOf(u8, s, "calc(") orelse return error.UnsupportedBorderImage;
        if (s[s.len - 1] != ')') return error.UnsupportedBorderImage;
        const math = trim(s[pos + 5 .. s.len - 1]);
        if (!std.mem.startsWith(u8, math, "100%")) return error.UnsupportedBorderImage;
        // CSS requires surrounding whitespace at binary minus.
        if (math.len <= 7 or std.mem.indexOfScalar(u8, ws, math[4]) == null) return error.UnsupportedBorderImage;
        const minus = std.mem.trimStart(u8, math[4..], ws);
        if (minus.len < 3 or minus[0] != '-' or std.mem.indexOfScalar(u8, ws, minus[1]) == null) return error.UnsupportedBorderImage;
        length = try px(trim(minus[1..]));
    } else {
        pos = (std.mem.lastIndexOfAny(u8, s, ws) orelse return error.UnsupportedBorderImage) + 1;
        length = try px(s[pos..]);
    }
    if (pos == 0 or std.mem.indexOfScalar(u8, ws, s[pos - 1]) == null) return error.UnsupportedBorderImage;
    const ink = colors.paintSolidBackground(trim(s[0..pos]), .{}) orelse return error.UnsupportedBorderImage;
    return .{ .ink = ink, .inset = length };
}
pub fn parse(raw: []const u8) Error!Recipe {
    const s = trim(raw);
    const prefix = "linear-gradient(";
    if (s.len < prefix.len + 2 or s.len > 512 or !std.ascii.startsWithIgnoreCase(s, prefix) or s[s.len - 1] != ')') return error.UnsupportedBorderImage;
    var rest = trim(s[prefix.len .. s.len - 1]);
    if (rest.len == 0 or rest[rest.len - 1] == ',') return error.UnsupportedBorderImage;
    const dir = try token(&rest);
    if (!std.ascii.eqlIgnoreCase(dir, "90deg") and !std.ascii.eqlIgnoreCase(dir, "to right")) return error.UnsupportedBorderImage;
    const a = try stop(try token(&rest), false);
    const b = try stop(try token(&rest), false);
    const c = try stop(try token(&rest), true);
    const d = try stop(try token(&rest), true);
    if (rest.len != 0 or a.ink[3] != 0 or d.ink[3] != 0 or b.ink[3] != 255 or !std.mem.eql(u8, &b.ink, &c.ink) or a.inset != b.inset or c.inset != d.inset) return error.UnsupportedBorderImage;
    return .{ .first_px = a.inset, .end_inset_px = d.inset, .ink = b.ink };
}
/// Supply the device-snapped CSS border image area, not the parent or
/// viewport-clipped extent. Physical border widths remain layout widths.
pub fn edgeRects(recipe: Recipe, area: Rect, widths: [4]u32, slice: u32) Error![2]Rect {
    const t = widths[0];
    const r = widths[1];
    const b = widths[2];
    const l = widths[3];
    const w: f64 = @floatFromInt(area.width);
    const n: f64 = @floatFromInt(slice);
    if (w > 8192 or area.height > 8192 or slice == 0 or slice > 64 or slice * 2 >= area.width or slice * 2 >= area.height or
        t > 64 or b > 64 or l > 64 or r > 64 or t + b > area.height or l + r > area.width or
        area.x < -16_384 or area.x > 16_384 or area.y < -16_384 or area.y > 16_384 or !std.math.isFinite(recipe.first_px) or
        !std.math.isFinite(recipe.end_inset_px) or recipe.first_px < n or recipe.end_inset_px < n or
        recipe.first_px + recipe.end_inset_px > w) return error.UnsupportedBorderImage;
    const scale = @as(f64, @floatFromInt(area.width - l - r)) / (w - 2 * n);
    const start: i32 = @intFromFloat(@round(@as(f64, @floatFromInt(l)) + (recipe.first_px - n) * scale));
    const end: i32 = @intFromFloat(@round(@as(f64, @floatFromInt(l)) + (w - recipe.end_inset_px - n) * scale));
    return .{
        .{ .x = area.x + start, .y = area.y, .width = @intCast(end - start), .height = t },
        .{ .x = area.x + start, .y = area.y + @as(i32, @intCast(area.height - b)), .width = @intCast(end - start), .height = b },
    };
}
test "bounded generated border image stretches center source, without coloring sides or corners" {
    const model = try parse("linear-gradient(90deg, transparent 19px, red 19px, #f00 calc(100% - 13px), transparent calc(100% - 13px))");
    try std.testing.expectEqualDeep([2]Rect{ .{ .x = 35, .y = 8, .width = 82, .height = 2 }, .{ .x = 35, .y = 48, .width = 82, .height = 4 } }, try edgeRects(model, .{ .x = 10, .y = 8, .width = 120, .height = 44 }, .{ 2, 3, 4, 9 }, 2));
    try std.testing.expectEqualDeep([2]Rect{ .{ .x = 36, .y = 9, .width = 82, .height = 2 }, .{ .x = 36, .y = 49, .width = 82, .height = 4 } }, try edgeRects(model, .{ .x = 11, .y = 9, .width = 120, .height = 44 }, .{ 2, 3, 4, 9 }, 2));
    var active_corner = model;
    active_corner.first_px = 1;
    try std.testing.expectError(error.UnsupportedBorderImage, edgeRects(active_corner, .{ .x = 10, .y = 8, .width = 120, .height = 44 }, .{ 2, 3, 4, 9 }, 2));
    try std.testing.expectError(error.UnsupportedBorderImage, parse("linear-gradient(90deg, transparent 19px, red 19px, red calc(100%- 13px), transparent calc(100% - 13px))"));
}
