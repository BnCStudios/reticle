//! Drawing operators of a page. The y axis points down, as the page turns it around.

const std = @import("std");
const layout = @import("layout");
const render = @import("render");

const Allocator = std.mem.Allocator;
const Rect = layout.Rect;
const Radii = render.ResolvedCornerRadii;

pub const Error = error{OutOfMemory};

/// How far the control points of a quarter of a circle stand from its ends.
const round = 0.5522848;

pub const Content = struct {
    gpa: Allocator,
    bytes: std.ArrayList(u8) = .empty,

    pub fn deinit(self: *Content) void {
        self.bytes.deinit(self.gpa);
    }

    /// An operator after its numbers.
    pub fn op(self: *Content, name: []const u8, numbers: anytype) Error!void {
        inline for (numbers) |value| try self.number(value, 3);
        try self.bytes.appendSlice(self.gpa, name);
        try self.bytes.append(self.gpa, '\n');
    }

    pub fn print(self: *Content, comptime text: []const u8, args: anytype) Error!void {
        try self.bytes.print(self.gpa, text, args);
    }

    pub fn number(self: *Content, value: f64, digits: u4) Error!void {
        try appendNumber(self.gpa, &self.bytes, value, digits);
        try self.bytes.append(self.gpa, ' ');
    }

    pub fn matrix(self: *Content, m: render.Affine2D, name: []const u8) Error!void {
        for ([_]f32{ m.a, m.b, m.c, m.d }) |value| try self.number(value, 6);
        try self.op(name, .{ m.e, m.f });
    }

    pub fn fillColor(self: *Content, color: layout.Color) Error!void {
        try self.op("rg", components(color));
    }

    pub fn strokeColor(self: *Content, color: layout.Color) Error!void {
        try self.op("RG", components(color));
    }

    fn components(color: layout.Color) [3]f64 {
        return .{ @as(f64, @floatFromInt(color.r)) / 255, @as(f64, @floatFromInt(color.g)) / 255, @as(f64, @floatFromInt(color.b)) / 255 };
    }

    pub fn rect(self: *Content, r: Rect) Error!void {
        try self.op("re", .{ r.x, r.y, r.w, r.h });
    }

    pub fn quad(self: *Content, corners: [4][2]f32) Error!void {
        for (corners, 0..) |at, i| try self.op(if (i == 0) "m" else "l", at);
        try self.op("h", .{});
    }

    /// The outline of a box, for a fill or a clip.
    pub fn box(self: *Content, r: Rect, radii: Radii) Error!void {
        if (radii.isZero()) return self.rect(r);
        const right = r.x + r.w;
        const bottom = r.y + r.h;
        try self.op("m", .{ r.x + radii.tl_x, r.y });
        try self.op("l", .{ right - radii.tr_x, r.y });
        try self.corner(.{ right, r.y }, .{ -radii.tr_x, 0 }, .{ 0, radii.tr_y });
        try self.op("l", .{ right, bottom - radii.br_y });
        try self.corner(.{ right, bottom }, .{ 0, -radii.br_y }, .{ -radii.br_x, 0 });
        try self.op("l", .{ r.x + radii.bl_x, bottom });
        try self.corner(.{ r.x, bottom }, .{ radii.bl_x, 0 }, .{ 0, -radii.bl_y });
        try self.op("l", .{ r.x, r.y + radii.tl_y });
        try self.corner(.{ r.x, r.y }, .{ 0, radii.tl_y }, .{ radii.tl_x, 0 });
        try self.op("h", .{});
    }

    /// From `at + before` to `at + after`.
    fn corner(self: *Content, at: [2]f32, before: [2]f32, after: [2]f32) Error!void {
        if (before[0] == 0 and before[1] == 0) return;
        try self.op("c", .{
            at[0] + before[0] * (1 - round), at[1] + before[1] * (1 - round),
            at[0] + after[0] * (1 - round),  at[1] + after[1] * (1 - round),
            at[0] + after[0],                at[1] + after[1],
        });
    }
};

/// Readers know neither exponents nor numbers without end.
pub fn appendNumber(gpa: Allocator, out: *std.ArrayList(u8), value: f64, digits: u4) Error!void {
    const scale = std.math.pow(f64, 10, @floatFromInt(digits));
    const limited = if (std.math.isFinite(value)) std.math.clamp(value, -1e8, 1e8) else 0;
    const scaled: i64 = @intFromFloat(@round(limited * scale));
    if (scaled < 0) try out.append(gpa, '-');
    const whole: u64 = @intFromFloat(scale);
    const rest = @abs(scaled) % whole;
    try out.print(gpa, "{d}", .{@abs(scaled) / whole});
    if (rest == 0) return;
    var buffer: [16]u8 = undefined;
    const text = std.fmt.bufPrint(&buffer, "{d:0>15}", .{rest}) catch unreachable;
    try out.append(gpa, '.');
    try out.appendSlice(gpa, std.mem.trimEnd(u8, text[15 - @as(usize, digits) ..], "0"));
}

test appendNumber {
    const gpa = std.testing.allocator;
    for ([_]struct { f64, u4, []const u8 }{
        .{ 0, 3, "0" },
        .{ -0.0001, 3, "0" },
        .{ 1.5, 3, "1.5" },
        .{ -0.05, 3, "-0.05" },
        .{ 12.3456, 3, "12.346" },
        .{ 0.000012, 6, "0.000012" },
        .{ 1e30, 3, "100000000" },
        .{ std.math.nan(f64), 3, "0" },
    }) |case| {
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(gpa);
        try appendNumber(gpa, &out, case[0], case[1]);
        try std.testing.expectEqualStrings(case[2], out.items);
    }
}
