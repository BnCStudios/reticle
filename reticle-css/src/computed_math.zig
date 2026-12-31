//! Math functions and less common units in computed values, as numbers that everything can read.

const std = @import("std");
const calc = @import("specified/calc.zig");
const component = @import("specified/component.zig");
const length_value = @import("length_value.zig");
const property_table = @import("property_table.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Component = component.Component;
const LengthContext = length_value.LengthContext;

/// As far as Chrome lets a length go.
pub const max_px = 33554428;

/// Whether `resolved` could change `value`. Quick, and sometimes yes when it can not.
pub fn mayApply(value: []const u8) bool {
    var i: usize = 0;
    while (i < value.len) : (i += 1) {
        if (value[i] == '(' and calc.endsInFunction(value[0..i])) return true;
        if (!std.ascii.isDigit(value[i])) continue;
        const start = i + 1;
        while (i + 1 < value.len and std.ascii.isAlphabetic(value[i + 1])) i += 1;
        if (i >= start and isRareUnit(value[start .. i + 1])) return true;
    }
    return false;
}

/// A unit that `length_value.parseLength` does not know.
fn isRareUnit(unit: []const u8) bool {
    const common = [_][]const u8{ "px", "em", "rem", "vw", "vh", "pt", "pc", "in", "cm", "mm" };
    for (common) |known| if (std.ascii.eqlIgnoreCase(unit, known)) return false;
    var buf: [8]u8 = undefined;
    return unit.len <= buf.len and pixelsPer(std.ascii.lowerString(&buf, unit), .{}) != null;
}

/// Whether a value with functions changes with the size of the font. Those that it is not sure of do.
pub fn isRelativeToFont(a: Allocator, raw: []const u8) Error!bool {
    return anyRelativeToFont(try component.parse(a, raw) orelse return true);
}

fn anyRelativeToFont(items: []const Component) bool {
    for (items) |item| {
        if (item.kind == .percentage or anyRelativeToFont(item.children)) return true;
        if (item.kind != .dimension) continue;
        for ([_][]const u8{ "em", "ex", "ch", "ic", "cap", "lh" }) |unit| if (std.mem.eql(u8, item.text, unit)) return true;
    }
    return false;
}

/// What of an element a length can be relative to. Each has what comes before it.
pub const Measure = enum { nothing, font_size, glyphs, line };

/// The most that a unit in `items` is relative to. The units of the root element are those of the element itself when it `is_root`.
pub fn measureOf(items: []const Component, is_root: bool) Measure {
    var most: Measure = .nothing;
    for (items) |item| {
        const own = if (item.kind == .dimension) measureOfUnit(item.text, is_root) else measureOf(item.children, is_root);
        if (@backingInt(own) > @backingInt(most)) most = own;
    }
    return most;
}

fn measureOfUnit(unit: []const u8, is_root: bool) Measure {
    const known = std.StaticStringMap(Measure).initComptime(.{
        .{ "em", .font_size }, .{ "ic", .glyphs }, .{ "ex", .glyphs }, .{ "ch", .glyphs }, .{ "cap", .glyphs }, .{ "lh", .line },
    });
    if (known.get(unit)) |measure| return measure;
    return if (is_root and unit.len > 1 and unit[0] == 'r') known.get(unit[1..]) orelse .nothing else .nothing;
}

/// Whether there may be a unit in `value` that only a font has a size for.
pub fn mayMeasureFont(value: []const u8) bool {
    for (value, 0..) |c, i| {
        if (!std.ascii.isDigit(c) and c != '.') continue;
        const unit = value[i + 1 ..];
        if (std.ascii.startsWithIgnoreCase(unit, "ex") or std.ascii.startsWithIgnoreCase(unit, "ch")) return true;
    }
    return false;
}

/// How many pixels a unit of length is, or null when it is not known here.
pub fn pixelsPer(unit: []const u8, ctx: LengthContext) ?f64 {
    const eql = std.mem.eql;
    if (eql(u8, unit, "px")) return 1;
    if (eql(u8, unit, "q")) return 96.0 / 101.6;
    if (eql(u8, unit, "em") or eql(u8, unit, "ic")) return ctx.em_px;
    if (eql(u8, unit, "rem") or eql(u8, unit, "ric")) return ctx.rem_px;
    if (eql(u8, unit, "ex")) return if (ctx.font) |sizes| sizes.ex else ctx.em_px / 2;
    if (eql(u8, unit, "ch")) return if (ctx.font) |sizes| sizes.ch else ctx.em_px / 2;
    if (eql(u8, unit, "rex") or eql(u8, unit, "rch")) return ctx.rem_px / 2;
    // Nothing measures capitals. Most fonts have them about this high.
    if (eql(u8, unit, "cap")) return ctx.em_px * 0.7;
    if (eql(u8, unit, "rcap")) return ctx.rem_px * 0.7;
    if (eql(u8, unit, "lh")) return ctx.line_px;
    if (eql(u8, unit, "rlh")) return ctx.root_line_px;
    if (std.mem.startsWith(u8, unit, "cq")) {
        const across: f64 = ctx.container_width orelse ctx.viewport_width;
        const down: f64 = ctx.container_height orelse ctx.viewport_height;
        if (eql(u8, unit, "cqw") or eql(u8, unit, "cqi")) return across / 100;
        if (eql(u8, unit, "cqh") or eql(u8, unit, "cqb")) return down / 100;
        if (eql(u8, unit, "cqmin")) return @min(across, down) / 100;
        return if (eql(u8, unit, "cqmax")) @max(across, down) / 100 else null;
    }
    // The small, the large and the dynamic viewport are the same one.
    const side = if (unit.len > 2 and unit[1] == 'v' and std.mem.findScalar(u8, "sld", unit[0]) != null) unit[1..] else unit;
    // A difference of two lengths that are almost the same shows what a division in 32 bits loses.
    const width: f64 = ctx.viewport_width;
    const height: f64 = ctx.viewport_height;
    if (eql(u8, side, "vw") or eql(u8, side, "vi")) return width / 100;
    if (eql(u8, side, "vh") or eql(u8, side, "vb")) return height / 100;
    if (eql(u8, side, "vmin")) return @min(width, height) / 100;
    if (eql(u8, side, "vmax")) return @max(width, height) / 100;
    return null;
}

/// Whether there is something in `raw` that `resolved` has a number for whatever the element is.
pub fn canResolve(a: Allocator, raw: []const u8) Error!bool {
    const items = try component.parse(a, raw) orelse return false;
    return (any(items, calc.isMath) or any(items, hasRareUnit)) and !any(items, calc.isTreeCount);
}

fn hasRareUnit(item: Component) bool {
    return item.kind == .dimension and isRareUnit(item.text);
}

fn any(items: []const Component, comptime is: fn (Component) bool) bool {
    for (items) |item| if (is(item) or any(item.children, is)) return true;
    return false;
}

/// `raw` with a number for each math function that is one, or null when nothing changes.
pub fn resolved(a: Allocator, property: *const property_table.Property, raw: []const u8, ctx: LengthContext) Error!?[]const u8 {
    switch (property.kind) {
        // Names stay as they are.
        .font_family, .keyword => return null,
        else => {},
    }
    const items = try component.parse(a, raw) orelse return null;
    return rewritten(items, .{
        .a = a,
        .raw = raw,
        .ctx = ctx,
        .is_integer = property.kind == .integer or isGridLine(property.name),
        .percent_is_length = switch (property.kind) {
            .number, .integer, .opacity, .color, .paint => false,
            else => true,
        },
    });
}

/// `raw`, whose components are `items`, with a number for each math function and pixels for each length.
pub fn absolute(a: Allocator, raw: []const u8, items: []const Component, is_integer: bool, ctx: LengthContext) Error![]const u8 {
    return try rewritten(items, .{ .a = a, .raw = raw, .ctx = ctx, .is_integer = is_integer, .percent_is_length = true, .every_unit = true }) orelse raw;
}

fn rewritten(items: []const Component, how: Writer) Error!?[]const u8 {
    var writer = how;
    try writer.each(items);
    if (writer.done == 0) return null;
    try writer.out.appendSlice(writer.a, writer.raw[writer.done..]);
    return writer.out.items;
}

fn isGridLine(name: []const u8) bool {
    return std.mem.startsWith(u8, name, "grid-row-") or std.mem.startsWith(u8, name, "grid-column-");
}

const Writer = struct {
    a: Allocator,
    raw: []const u8,
    ctx: LengthContext,
    is_integer: bool,
    percent_is_length: bool,
    /// Also those that `length_value.parseLength` knows.
    every_unit: bool = false,
    out: std.ArrayList(u8) = .empty,
    /// How much of `raw` is in `out`.
    done: usize = 0,

    fn each(self: *Writer, items: []const Component) Error!void {
        for (items) |item| {
            if (item.kind == .url or item.kind == .string) continue;
            if (calc.isMath(item)) {
                const result = try calc.compute(self.a, item, self.percent_is_length, self.ctx) orelse continue;
                try self.replace(item, switch (result) {
                    .value => |v| try self.text(v.number, v.unit),
                    .text => |t| t,
                });
            } else if (item.kind == .dimension) {
                const value: calc.Value = if (self.every_unit) calc.canonical(.{ .number = item.number, .unit = item.text }) else .{ .number = item.number, .unit = item.text };
                if (std.mem.eql(u8, item.text, "px") or !(self.every_unit or isRareUnit(item.text))) continue;
                try self.replace(item, try self.text(value.number * (pixelsPer(value.unit, self.ctx) orelse continue), "px"));
            } else try self.each(item.children);
        }
    }

    fn replace(self: *Writer, item: Component, new: []const u8) Error!void {
        const start = @intFromPtr(item.source.ptr) - @intFromPtr(self.raw.ptr);
        try self.out.appendSlice(self.a, self.raw[self.done..start]);
        try self.out.appendSlice(self.a, new);
        self.done = start + item.source.len;
    }

    fn text(self: *Writer, number: f64, unit: []const u8) Error![]const u8 {
        const known = if (std.math.isNan(number)) 0 else number;
        if (self.is_integer and unit.len == 0) {
            const whole: i32 = @intFromFloat(std.math.clamp(@floor(known + 0.5), std.math.minInt(i32), std.math.maxInt(i32)));
            return std.fmt.allocPrint(self.a, "{d}", .{whole});
        }
        const limit: f64 = if (std.mem.eql(u8, unit, "px")) max_px else std.math.floatMax(f32);
        return std.fmt.allocPrint(self.a, "{d}{s}", .{ @as(f32, @floatCast(std.math.clamp(known, -limit, limit))), unit });
    }
};
