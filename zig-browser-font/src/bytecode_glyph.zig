//! Glyphs as the font's own instructions fit them to one size.
//!
//! Derived from skrifa's scaler, Copyright 2023 Fontations Developers (see
//! LICENSE.skrifa beside this package's sources), which follows FreeType's.

const std = @import("std");
const ttf = @import("ttf.zig");
const hint_outline = @import("hint_outline.zig");
const hint_metrics = @import("hint_metrics.zig");
const state = @import("bytecode_state.zig");
const bytecode = @import("bytecode.zig");

const Point = state.Point;
const Flags = state.Flags;
const phantom_count = 4;

const Error = error{ OutOfMemory, Malformed };

pub const Glyph = struct {
    outline: hint_outline.Outline,
    /// Whole pixels.
    advance: f32,
};

const Limits = struct {
    twilight: usize = 0,
    storage: usize = 0,
    functions: usize = 0,
    instructions: usize = 0,
    stack: usize = 0,

    fn of(font: ttf.Font) Limits {
        const maxp = font.lookupTable("maxp".*) orelse return .{};
        if (maxp.len < 32) return .{};
        return .{
            .twilight = @as(usize, word(maxp, 16)) + phantom_count,
            .storage = word(maxp, 18),
            .functions = word(maxp, 20),
            .instructions = word(maxp, 22),
            .stack = @as(usize, word(maxp, 24)) + 32,
        };
    }
};

fn word(bytes: []const u8, at: usize) u16 {
    return std.mem.readInt(u16, bytes[at..][0..2], .big);
}

/// A font at one size, after its control value program ran.
pub const Program = struct {
    arena: std.heap.ArenaAllocator.State,
    font: ttf.Font,
    scale: i32,
    limits: Limits,
    kept: state.Kept,
    /// Whether the font wants its glyphs left alone at this size.
    off: bool = false,
    code: [2][]const u8,
    axes: u16,
    functions: []bytecode.Definition,
    instructions: []bytecode.Definition,
    cvt: []i32,
    storage: []i32,
    twilight: [2][]Point,
    twilight_flags: []Flags,
    /// By glyph, where instructions may change them.
    advances: std.AutoHashMapUnmanaged(u16, f32) = .empty,

    /// Null when the font has no instructions, or they fail.
    pub fn create(allocator: std.mem.Allocator, font: ttf.Font, size: f32) error{OutOfMemory}!?*Program {
        const fpgm = font.lookupTable("fpgm".*) orelse &.{};
        const prep = font.lookupTable("prep".*) orelse &.{};
        if (fpgm.len == 0 and prep.len == 0) return null;
        if (!(size > 0) or size > max_size) return null;
        var arena_state: std.heap.ArenaAllocator = .init(allocator);
        errdefer arena_state.deinit();
        const arena = arena_state.allocator();
        const self = try arena.create(Program);
        const units = font.head.units_per_em;
        const flags = if (font.lookupTable("head".*)) |head| word(head, 16) else 0;
        const scale = hint_metrics.Scale.plain(if (flags & 8 != 0) @round(size) else size, units).x;
        const limits: Limits = .of(font);
        const values = font.lookupTable("cvt ".*) orelse &.{};
        self.* = .{
            .arena = undefined,
            .font = font,
            .scale = scale,
            .limits = limits,
            .kept = .{ .scale = scale, .ppem = (state.mul(scale, units) +% 32) >> 6 },
            .code = .{ fpgm, prep },
            .axes = axisCount(font),
            .functions = try arena.alloc(bytecode.Definition, limits.functions),
            .instructions = try arena.alloc(bytecode.Definition, limits.instructions),
            .cvt = try arena.alloc(i32, values.len / 2),
            .storage = try arena.alloc(i32, limits.storage),
            .twilight = .{ try arena.alloc(Point, limits.twilight), try arena.alloc(Point, limits.twilight) },
            .twilight_flags = try arena.alloc(Flags, limits.twilight),
        };
        @memset(self.functions, .{});
        @memset(self.instructions, .{});
        for (self.cvt, 0..) |*v, i| v.* = state.mul(@as(i32, @as(i16, @bitCast(word(values, i * 2)))) * 64, scale >> 6);
        @memset(self.storage, 0);
        for (self.twilight) |points| @memset(points, .{});
        @memset(self.twilight_flags, .{});

        const stack = try allocator.alloc(i32, limits.stack);
        defer allocator.free(stack);
        var machine: bytecode.Machine = .{
            .code = .{ fpgm, prep, &.{} },
            .axes = self.axes,
            .graphics = .{ .kept = self.kept, .zones = .{ self.twilightZone(self.twilight, self.twilight_flags), .{} } },
            .memory = .{
                .stack = stack,
                .functions = self.functions,
                .instructions = self.instructions,
                .cvt = self.cvt,
                .storage = self.storage,
            },
        };
        const failed = if (machine.run(.font)) machine.run(.control_values) else |e| e;
        failed catch {
            arena_state.deinit();
            return null;
        };
        self.kept = machine.graphics.kept;
        self.off = self.kept.control & 1 != 0;
        self.arena = arena_state.state;
        return self;
    }

    const max_size = 2048;

    pub fn destroy(self: *Program, allocator: std.mem.Allocator) void {
        self.advances.deinit(allocator);
        // The arena holds this struct too.
        const arena = self.arena;
        arena.promote(allocator).deinit();
    }

    fn twilightZone(self: *const Program, points: [2][]Point, flags: []Flags) state.Zone {
        _ = self;
        return .{ .original = points[0], .points = points[1], .flags = flags };
    }

    fn compatible(self: *const Program) bool {
        return self.kept.control & 4 == 0;
    }

    pub fn advance(self: *Program, allocator: std.mem.Allocator, glyph: u16) error{OutOfMemory}!?f32 {
        if (self.off) return null;
        if (self.compatible()) {
            const m = self.font.horizontalMetrics(glyph) catch return null;
            const bytes = self.font.glyphRange(glyph) catch return null;
            const left = (if (bytes.len >= 10) @as(i16, @bitCast(word(bytes, 2))) else 0) - @as(i32, m.left_side_bearing);
            return pixels(state.mul(left + m.advance_width, self.scale) -% state.mul(left, self.scale));
        }
        if (self.advances.get(glyph)) |known| return known;
        var arena: std.heap.ArenaAllocator = .init(allocator);
        defer arena.deinit();
        const drawn = try self.draw(arena.allocator(), glyph) orelse return null;
        try self.advances.put(allocator, glyph, drawn.advance);
        return drawn.advance;
    }

    /// Null for a glyph that cannot be read.
    pub fn draw(self: *Program, arena: std.mem.Allocator, glyph: u16) error{OutOfMemory}!?Glyph {
        const stack = try arena.alloc(i32, self.limits.stack);
        var loader: Loader = .{
            .program = self,
            .arena = arena,
            .memory = .{
                .stack = stack,
                .functions = self.functions,
                .instructions = self.instructions,
                .cvt = try arena.alloc(i32, self.cvt.len),
                .storage = try arena.alloc(i32, self.storage.len),
            },
            .twilight = .{ try arena.alloc(Point, self.limits.twilight), try arena.alloc(Point, self.limits.twilight) },
            .twilight_flags = try arena.alloc(Flags, self.limits.twilight),
        };
        loader.load(glyph, 0) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            error.Malformed => return null,
        };
        const points = try arena.alloc(hint_outline.Point, loader.points.items.len);
        const left = loader.phantom[0].x;
        for (points, loader.points.items, loader.flags.items) |*to, p, f| {
            to.* = .{ .fx = 0, .fy = 0, .on_curve = f.on_curve, .ox = p.x -% left, .y = p.y };
        }
        const contours = try arena.alloc(hint_outline.Contour, loader.ends.items.len);
        var first: u16 = 0;
        for (contours, loader.ends.items) |*c, end| {
            c.* = .{ .first = first, .last = end };
            first = end + 1;
        }
        const width = if (self.compatible()) null else self.storedWidth(glyph);
        return .{
            .outline = .{ .units_per_em = self.font.head.units_per_em, .points = points, .contours = contours },
            .advance = width orelse pixels(loader.phantom[1].x -% left),
        };
    }

    /// The width that the font lists for this size.
    fn storedWidth(self: *const Program, glyph: u16) ?f32 {
        const table = self.font.lookupTable("hdmx".*) orelse return null;
        if (table.len < 8) return null;
        const size: usize = std.mem.readInt(u32, table[4..8], .big);
        for (0..word(table, 2)) |i| {
            const at = 8 + i *| size;
            if (at >= table.len) return null;
            if (table[at] != self.kept.ppem) continue;
            const place = at +| 2 +| glyph;
            return if (place < table.len and glyph + @as(usize, 2) < size) @floatFromInt(table[place]) else null;
        }
        return null;
    }
};

fn pixels(v: i32) f32 {
    return @floatFromInt(state.round(v) >> 6);
}

fn axisCount(font: ttf.Font) u16 {
    const table = font.lookupTable("fvar".*) orelse return 0;
    return if (table.len < 16) 0 else @min(word(table, 8), 64);
}

const Loader = struct {
    program: *Program,
    arena: std.mem.Allocator,
    memory: bytecode.Memory,
    twilight: [2][]Point,
    twilight_flags: []Flags,
    points: std.ArrayList(Point) = .empty,
    flags: std.ArrayList(Flags) = .empty,
    ends: std.ArrayList(u16) = .empty,
    /// Where the glyph starts and ends on the line, and above and below it.
    phantom: [phantom_count]Point = @splat(.{}),
    components: usize = 0,

    fn load(self: *Loader, glyph: u16, depth: usize) Error!void {
        const font = self.program.font;
        const bytes = font.glyphRange(glyph) catch return error.Malformed;
        const metrics = font.horizontalMetrics(glyph) catch return error.Malformed;
        const left = (if (bytes.len >= 10) @as(i32, @as(i16, @bitCast(word(bytes, 2)))) else 0) - metrics.left_side_bearing;
        const vertical = verticalExtent(font);
        const phantom = [phantom_count]Point{
            .{ .x = left },
            .{ .x = left + metrics.advance_width },
            .{ .y = vertical[0] },
            .{ .y = vertical[1] },
        };
        const contours: i16 = if (bytes.len < 10) 0 else @bitCast(word(bytes, 0));
        if (contours > 0) return self.loadSimple(bytes, @intCast(contours), phantom);
        for (&self.phantom, phantom) |*p, unscaled| p.* = self.scaled(unscaled);
        if (contours < 0) try self.loadComposite(bytes, depth);
    }

    fn verticalExtent(font: ttf.Font) [2]i32 {
        if (font.lookupTable("OS/2".*)) |os2| if (os2.len >= 72) {
            return .{ @as(i16, @bitCast(word(os2, 68))), @as(i16, @bitCast(word(os2, 70))) };
        };
        return .{ font.hhea.ascent, font.hhea.descent };
    }

    fn scaled(self: *const Loader, p: Point) Point {
        return .{ .x = state.mul(p.x, self.program.scale), .y = state.mul(p.y, self.program.scale) };
    }

    fn loadSimple(self: *Loader, bytes: []const u8, contour_count: usize, phantom: [phantom_count]Point) Error!void {
        var source: std.ArrayList(ttf.Point) = .empty;
        var ends: std.ArrayList(u16) = .empty;
        ttf.decodeSimpleGlyph(self.arena, bytes, contour_count, .{}, &source, &ends) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => return error.Malformed,
        };
        const count = source.items.len;
        const base = self.points.items.len;
        if (base + count > ttf.max_points or self.ends.items.len + ends.items.len > ttf.max_contours) return error.Malformed;
        const unscaled = try self.arena.alloc(Point, count + phantom_count);
        for (unscaled[0..count], source.items) |*to, p| to.* = .{ .x = hint_outline.Outline.unit(p.x), .y = hint_outline.Outline.unit(p.y) };
        unscaled[count..][0..phantom_count].* = phantom;
        const points = try self.arena.alloc(Point, unscaled.len);
        for (points, unscaled) |*to, p| to.* = self.scaled(p);
        const flags = try self.arena.alloc(Flags, unscaled.len);
        @memset(flags, .{});
        for (flags[0..count], source.items) |*f, p| f.on_curve = p.on_curve;
        self.phantom = points[count..][0..phantom_count].*;

        const at = 10 + contour_count * 2;
        const code = bytes[at + 2 ..][0..word(bytes, at)];
        if (!self.program.off) {
            if (code.len > 0) {
                try self.run(code, unscaled, points, flags, ends.items, false);
            } else if (!self.program.compatible()) {
                for (&self.phantom) |*p| p.* = rounded(p.*);
            }
        }
        try self.points.appendSlice(self.arena, points[0..count]);
        try self.flags.appendSlice(self.arena, flags[0..count]);
        for (ends.items) |end| try self.ends.append(self.arena, @intCast(base + end));
    }

    fn rounded(p: Point) Point {
        return .{ .x = state.round(p.x), .y = state.round(p.y) };
    }

    /// Lets a glyph's instructions move `points`, the last of which are the phantom ones.
    fn run(self: *Loader, code: []const u8, unscaled: []const Point, points: []Point, flags: []Flags, ends: []const u16, composite: bool) error{OutOfMemory}!void {
        const program = self.program;
        const original = try self.arena.dupe(Point, points);
        for (points[points.len - phantom_count ..]) |*p| p.* = rounded(p.*);
        @memcpy(self.memory.cvt, program.cvt);
        @memcpy(self.memory.storage, program.storage);
        for (self.twilight, program.twilight) |to, from| @memcpy(to, from);
        @memcpy(self.twilight_flags, program.twilight_flags);
        var machine: bytecode.Machine = .{
            .code = .{ program.code[0], program.code[1], code },
            .axes = program.axes,
            .memory = self.memory,
            .graphics = .{
                .kept = program.kept,
                .composite = composite,
                .zones = .{
                    program.twilightZone(self.twilight, self.twilight_flags),
                    .{ .unscaled = unscaled, .original = original, .points = points, .flags = flags, .contours = ends },
                },
            },
        };
        // What a program did before it failed stays, as in FreeType.
        machine.run(.glyph) catch {};
        if (!machine.graphics.compatible) self.phantom = points[points.len - phantom_count ..][0..phantom_count].*;
    }

    fn loadComposite(self: *Loader, bytes: []const u8, depth: usize) Error!void {
        if (depth >= ttf.max_composite_depth) return error.Malformed;
        const base = self.points.items.len;
        const base_end = self.ends.items.len;
        var at: usize = 10;
        var has_code = false;
        while (true) {
            const component = Component.read(bytes, &at) orelse return error.Malformed;
            self.components += 1;
            if (self.components > ttf.max_composite_components) return error.Malformed;
            const own = self.phantom;
            const start = self.points.items.len;
            try self.load(component.glyph, depth + 1);
            if (component.flags & Component.use_my_metrics == 0) self.phantom = own;
            const added = self.points.items[start..];
            if (component.transform) |t| for (added) |*p| {
                p.* = .{
                    .x = state.mul(p.x, t[0]) +% state.mul(p.y, t[2]),
                    .y = state.mul(p.x, t[1]) +% state.mul(p.y, t[3]),
                };
            };
            const offset: Point = if (component.flags & Component.offsets != 0) blk: {
                var p: Point = .{ .x = component.a, .y = component.b };
                if (component.transform) |t| if (component.flags & (Component.scaled_offset | Component.unscaled_offset) == Component.scaled_offset) {
                    p = .{ .x = state.mul(p.x, length(t[0], t[2])), .y = state.mul(p.y, length(t[3], t[1])) };
                };
                p = self.scaled(p);
                if (component.flags & Component.round_offset != 0 and !self.program.off) p.y = state.round(p.y);
                break :blk p;
            } else blk: {
                const i = base + @as(usize, @intCast(component.a));
                const j = start + @as(usize, @intCast(component.b));
                if (i >= self.points.items.len or j >= self.points.items.len) return error.Malformed;
                const to = self.points.items[i];
                const from = self.points.items[j];
                break :blk .{ .x = to.x -% from.x, .y = to.y -% from.y };
            };
            for (added) |*p| p.* = .{ .x = p.x +% offset.x, .y = p.y +% offset.y };
            has_code = has_code or component.flags & Component.instructions != 0;
            if (component.flags & Component.more == 0) break;
        }
        if (!has_code or self.program.off or at + 2 > bytes.len) return;
        const code = bytes[at + 2 ..];
        const code_len = word(bytes, at);
        if (code_len == 0 or code_len > code.len) return;

        const count = self.points.items.len - base;
        const points = try self.arena.alloc(Point, count + phantom_count);
        @memcpy(points[0..count], self.points.items[base..]);
        points[count..][0..phantom_count].* = self.phantom;
        const flags = try self.arena.alloc(Flags, points.len);
        @memset(flags, .{});
        for (flags[0..count], self.flags.items[base..]) |*f, from| f.on_curve = from.on_curve;
        const ends = try self.arena.dupe(u16, self.ends.items[base_end..]);
        for (ends) |*end| end.* -= @intCast(base);
        // The parts are where they are; their design no longer counts.
        const unscaled = try self.arena.dupe(Point, points);
        try self.run(code[0..code_len], unscaled, points, flags, ends, true);
        @memcpy(self.points.items[base..], points[0..count]);
        @memcpy(self.flags.items[base..], flags[0..count]);
    }

    fn length(a: i32, b: i32) i32 {
        const x: i32 = @intCast(@abs(a));
        const y: i32 = @intCast(@abs(b));
        return if (x > y) x + ((3 * y) >> 3) else y + ((3 * x) >> 3);
    }
};

const Component = struct {
    glyph: u16,
    flags: u16,
    a: i32,
    b: i32,
    /// 16.16: how much of x and y goes to x, then to y, in the order of the file.
    transform: ?[4]i32,

    const words = 0x1;
    const offsets = 0x2;
    const round_offset = 0x4;
    const one_scale = 0x8;
    const more = 0x20;
    const two_scales = 0x40;
    const matrix = 0x80;
    const instructions = 0x100;
    const use_my_metrics = 0x200;
    const scaled_offset = 0x800;
    const unscaled_offset = 0x1000;

    fn read(bytes: []const u8, at: *usize) ?Component {
        if (at.* + 4 > bytes.len) return null;
        const flags = word(bytes, at.*);
        const glyph = word(bytes, at.* + 2);
        const argument_size: usize = if (flags & words != 0) 4 else 2;
        const numbers: usize = if (flags & one_scale != 0) 1 else if (flags & two_scales != 0) 2 else if (flags & matrix != 0) 4 else 0;
        const arguments = at.* + 4;
        const start = arguments + argument_size;
        const end = start + numbers * 2;
        if (end > bytes.len) return null;
        const signed = flags & offsets != 0;
        const a: i32, const b: i32 = if (flags & words != 0) blk: {
            const x = word(bytes, arguments);
            const y = word(bytes, arguments + 2);
            break :blk if (signed) .{ @as(i16, @bitCast(x)), @as(i16, @bitCast(y)) } else .{ x, y };
        } else blk: {
            const x = bytes[arguments];
            const y = bytes[arguments + 1];
            break :blk if (signed) .{ @as(i8, @bitCast(x)), @as(i8, @bitCast(y)) } else .{ x, y };
        };
        var v: [4]i32 = undefined;
        for (v[0..numbers], 0..) |*n, i| n.* = @as(i32, @as(i16, @bitCast(word(bytes, start + i * 2)))) * 4;
        at.* = end;
        return .{ .glyph = glyph, .flags = flags, .a = a, .b = b, .transform = switch (numbers) {
            0 => null,
            1 => .{ v[0], 0, 0, v[0] },
            2 => .{ v[0], 0, 0, v[1] },
            else => v,
        } };
    }
};
