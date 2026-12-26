//! Positions, background sizes and repeats, transform origins and cursors.

const std = @import("std");
const component = @import("component.zig");
const images = @import("images.zig");
const syntax = @import("syntax.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Component = component.Component;
const eql = std.mem.eql;

const offset = syntax.parse("<length-percentage>");
const side = syntax.parse("left | right | top | bottom | center");

const Part = struct {
    text: []const u8,
    is_side: bool,

    fn isX(self: Part) bool {
        return self.is_side and (eql(u8, self.text, "left") or eql(u8, self.text, "right"));
    }

    fn isY(self: Part) bool {
        return self.is_side and (eql(u8, self.text, "top") or eql(u8, self.text, "bottom"));
    }
};

fn partOf(a: Allocator, c: Component) Error!?Part {
    if (try syntax.match(a, side, &.{c})) |text| return .{ .text = text, .is_side = true };
    return .{ .text = try syntax.match(a, offset, &.{c}) orelse return null, .is_side = false };
}

/// One to four values, horizontal first. Three are only allowed `shifted`, for backgrounds.
pub fn position(a: Allocator, items: []const Component, used: *usize, shifted: bool) Error!?[]const u8 {
    var parts: [4]Part = undefined;
    var count: usize = 0;
    while (count < 4 and count < items.len) : (count += 1) parts[count] = try partOf(a, items[count]) orelse break;
    // The longest beginning that is a position.
    while (count > 0) : (count -= 1) {
        if (count == 3 and !shifted) continue;
        const axes = axesOf(a, parts[0..count]) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Invalid => continue,
        };
        used.* = count;
        return try std.mem.join(a, " ", &axes);
    }
    return null;
}

fn axesOf(a: Allocator, p: []const Part) (Error || error{Invalid})![2][]const u8 {
    if (p.len == 1) return if (p[0].isY()) .{ "center", p[0].text } else .{ p[0].text, "center" };
    if (p.len == 2) {
        if (p[0].isY() or p[1].isX()) {
            if (!p[0].is_side or !p[1].is_side or (p[0].isY() and p[1].isY()) or (p[0].isX() and p[1].isX())) return error.Invalid;
            return .{ p[1].text, p[0].text };
        }
        return .{ p[0].text, p[1].text };
    }
    var axes = [2]?[]const u8{ null, null };
    var center: usize = 0;
    var i: usize = 0;
    while (i < p.len) {
        if (!p[i].is_side) return error.Invalid;
        const shifted = i + 1 < p.len and !p[i + 1].is_side;
        const text = if (shifted) try std.mem.join(a, " ", &.{ p[i].text, p[i + 1].text }) else p[i].text;
        if (p[i].isX() or p[i].isY()) {
            const axis = &axes[@intFromBool(p[i].isY())];
            if (axis.* != null) return error.Invalid;
            axis.* = text;
        } else {
            if (shifted) return error.Invalid;
            center += 1;
        }
        i += if (shifted) 2 else 1;
    }
    for (&axes) |*axis| if (axis.* == null) {
        if (center == 0) return error.Invalid;
        center -= 1;
        axis.* = "center";
    };
    if (center > 0) return error.Invalid;
    return .{ axes[0].?, axes[1].? };
}

const depth = syntax.parse("<length>");

pub fn transformOrigin(a: Allocator, items: []const Component, used: *usize) Error!?[]const u8 {
    const plane = try position(a, items[0..@min(items.len, 2)], used, false) orelse return null;
    if (used.* < 2 or items.len < 3) return plane;
    const z = try syntax.match(a, depth, items[2..3]) orelse return plane;
    used.* = 3;
    return try std.mem.join(a, " ", &.{ plane, z });
}

const size = syntax.parse("auto | <length-percentage [0,]>");
const whole_size = syntax.parse("cover | contain");

pub fn backgroundSize(a: Allocator, items: []const Component, used: *usize) Error!?[]const u8 {
    if (try syntax.match(a, whole_size, items[0..1])) |text| return text;
    const width = try syntax.match(a, size, items[0..1]) orelse return null;
    const height = if (items.len > 1) try syntax.match(a, size, items[1..2]) else null;
    if (height != null) used.* = 2;
    if (eql(u8, width, "auto") and (height == null or eql(u8, height.?, "auto"))) return "auto";
    return try std.mem.join(a, " ", &.{ width, height orelse "auto" });
}

const repeat = syntax.parse("repeat | space | round | no-repeat");
const one_axis = syntax.parse("repeat-x | repeat-y");

pub fn repeatStyle(a: Allocator, items: []const Component, used: *usize) Error!?[]const u8 {
    if (try syntax.match(a, one_axis, items[0..1])) |text| return text;
    const first = try syntax.match(a, repeat, items[0..1]) orelse return null;
    const second = if (items.len > 1) try syntax.match(a, repeat, items[1..2]) orelse return first else return first;
    used.* = 2;
    if (eql(u8, first, second)) return first;
    if (eql(u8, first, "repeat") and eql(u8, second, "no-repeat")) return "repeat-x";
    if (eql(u8, first, "no-repeat") and eql(u8, second, "repeat")) return "repeat-y";
    return try std.mem.join(a, " ", &.{ first, second });
}

/// An image and perhaps the place of its hot spot in whole pixels.
pub fn cursorImage(a: Allocator, items: []const Component, used: *usize) Error!?[]const u8 {
    const image = try images.image(a, items[0]) orelse return null;
    if (items.len < 3 or items[1].kind != .number or items[2].kind != .number) return image;
    used.* = 3;
    return try std.fmt.allocPrint(a, "{s} {d} {d}", .{ image, whole(items[1].number), whole(items[2].number) });
}

fn whole(number: f64) i32 {
    return @intFromFloat(std.math.clamp(@trunc(number), std.math.minInt(i32), std.math.maxInt(i32)));
}
