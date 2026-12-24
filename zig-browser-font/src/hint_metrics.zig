//! What the automatic hinter knows about a font: which script each glyph
//! belongs to, how thick that script's strokes are, and the heights (baseline,
//! x-height, capital height) that its letters share.
//!
//! Derived from skrifa's autohinter, Copyright 2019 Fontations Developers (see
//! LICENSE.skrifa beside this package's sources), which follows FreeType's.

const std = @import("std");
const ttf = @import("ttf.zig");
const hint_outline = @import("hint_outline.zig");
const hint_segments = @import("hint_segments.zig");

const multiply = hint_outline.multiply;

/// In the order in which a glyph that several scripts share is claimed.
pub const Script = enum(u8) {
    cyrillic,
    greek,
    latin,
    subscript,
    superscript,

    const Letters = struct {
        /// The first of these that the font has gives the usual stroke.
        standard: []const u8,
        heights: []const Height,
    };

    const Height = struct {
        letters: []const u8,
        top: bool = false,
        /// Text is scaled a little so that this height falls on a whole pixel.
        x_height: bool = false,
    };

    fn letters(self: Script) Letters {
        return switch (self) {
            .latin => .{ .standard = "oO0", .heights = &.{
                .{ .letters = "THEZOCQS", .top = true },
                .{ .letters = "HEZLOCUS" },
                .{ .letters = "fijkdbh", .top = true },
                .{ .letters = "uvxzoesc", .top = true, .x_height = true },
                .{ .letters = "nrxzoesc" },
                .{ .letters = "pqgjy" },
            } },
            .subscript => .{ .standard = "ₒ₀", .heights = &.{
                .{ .letters = "₀₃₅₇₈", .top = true },
                .{ .letters = "₀₁₂₃₈" },
                .{ .letters = "ᵢⱼₕₖₗ", .top = true },
                .{ .letters = "ₐₑₒₓₙₛᵥᵤᵣ", .top = true, .x_height = true },
                .{ .letters = "ₐₑₒₓₙₛᵥᵤᵣ" },
                .{ .letters = "ᵦᵧᵨᵩₚ" },
            } },
            .superscript => .{ .standard = "ᵒᴼ⁰", .heights = &.{
                .{ .letters = "⁰³⁵⁷ᵀᴴᴱᴼ", .top = true },
                .{ .letters = "⁰¹²³ᴱᴸᴼᵁ" },
                .{ .letters = "ᵇᵈᵏʰʲᶠⁱ", .top = true },
                .{ .letters = "ᵉᵒʳˢˣᶜᶻ", .top = true, .x_height = true },
                .{ .letters = "ᵉᵒʳˢˣᶜᶻ" },
                .{ .letters = "ᵖʸᵍ" },
            } },
            .greek => .{ .standard = "οΟ", .heights = &.{
                .{ .letters = "ΓΒΕΖΘΟΩ", .top = true },
                .{ .letters = "ΒΔΖΞΘΟ" },
                .{ .letters = "βθδζλξ", .top = true },
                .{ .letters = "αειοπστω", .top = true, .x_height = true },
                .{ .letters = "αειοπστω" },
                .{ .letters = "βγημρφχψ" },
            } },
            .cyrillic => .{ .standard = "оО", .heights = &.{
                .{ .letters = "БВЕПЗОСЭ", .top = true },
                .{ .letters = "БВЕШЗОСЭ" },
                .{ .letters = "хпншезос", .top = true, .x_height = true },
                .{ .letters = "хпншезос" },
                .{ .letters = "руф" },
            } },
        };
    }
};

/// A height that letters share. Round letters reach a little further than flat
/// ones: `overshoot` instead of `reference`.
pub const Blue = struct {
    reference: i32,
    overshoot: i32,
    lowest: i32,
    highest: i32,
    top: bool,
    x_height: bool,
};

const max_blues = 6;

pub const Metrics = struct {
    /// Font units; 0 when the font has no usual stroke.
    max_width: i32 = 0,
    edge_distance: i32,
    blues: [max_blues]Blue = undefined,
    blue_count: u8 = 0,
};

pub const Scale = struct {
    /// 16.16, from font units to 1/64 pixels.
    x: i32,
    y: i32,
    blues: [max_blues]Fitted = @splat(.{}),

    pub const Fitted = struct { reference: i32 = 0, overshoot: i32 = 0, active: bool = false };

    /// Without hinting.
    pub fn plain(size: f32, units_per_em: u16) Scale {
        const v = hint_outline.divide(@intFromFloat(size * 64.0), units_per_em);
        return .{ .x = v, .y = v };
    }

    pub fn init(metrics: *const Metrics, size: f32, units_per_em: u16) Scale {
        var self: Scale = .plain(size, units_per_em);
        const blues = metrics.blues[0..metrics.blue_count];
        for (blues) |b| if (b.x_height) {
            const height = multiply(self.y, b.overshoot);
            const fitted = (height +| 40) & ~@as(i32, 63);
            if (height == fitted) break;
            const scale = hint_outline.scaled(self.y, fitted, height);
            var tallest: i32 = units_per_em;
            for (blues) |other| tallest = @max(tallest, other.highest, -other.lowest);
            // Not where the tallest letter would grow or shrink by two pixels.
            if (@abs(multiply(tallest, scale -| self.y)) < 128) self.y = scale;
            break;
        };
        for (blues, self.blues[0..blues.len]) |b, *out| {
            const distance = multiply(b.reference - b.overshoot, self.y);
            if (@abs(distance) > 48) continue;
            const apart: i32 = if (@abs(distance) < 32) 0 else if (@abs(distance) < 48) 32 else 64;
            const reference = (multiply(self.y, b.reference) +| 32) & ~@as(i32, 63);
            out.* = .{
                .reference = reference,
                .overshoot = if (distance < 0) reference +| apart else reference -| apart,
                .active = true,
            };
        }
        return self;
    }
};

pub fn measure(arena: std.mem.Allocator, font: ttf.Font, script: Script) error{OutOfMemory}!Metrics {
    const units: i32 = font.head.units_per_em;
    const letters = script.letters();
    var self: Metrics = .{ .edge_distance = @divTrunc(hint_segments.constant(units, 50), 5) };
    var standard = std.unicode.Utf8View.initUnchecked(letters.standard).iterator();
    while (standard.nextCodepoint()) |c| {
        var outline = try load(arena, font, c) orelse continue;
        outline.analyze();
        const segments = try hint_segments.segments(arena, &outline) orelse break;
        hint_segments.link(&outline, segments, 0);
        var widths: [16]i32 = undefined;
        var count: usize = 0;
        for (segments, 0..) |s, i| {
            const other = s.link orelse continue;
            if (other <= i or segments[other].link != @as(u16, @intCast(i))) continue;
            if (count == widths.len) break;
            widths[count] = @intCast(@abs(s.pos - segments[other].pos));
            count += 1;
        }
        if (count == 0) {
            widths[0] = 0;
            count = 1;
        }
        count = mergeWidths(widths[0..count], @divTrunc(units, 100));
        self.max_width = widths[count - 1];
        self.edge_distance = @divTrunc(widths[0], 5);
        break;
    }
    for (letters.heights) |height| {
        self.blues[self.blue_count] = try findBlue(arena, font, height) orelse continue;
        self.blue_count += 1;
    }
    separate(self.blues[0..self.blue_count]);
    return self;
}

fn load(arena: std.mem.Allocator, font: ttf.Font, c: u21) error{OutOfMemory}!?hint_outline.Outline {
    const glyph = font.glyphIndex(c);
    if (glyph == 0) return null;
    const source = font.decodeGlyph(arena, glyph) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return null,
    };
    if (source.isEmpty()) return null;
    return try .init(arena, source, font.head.units_per_em);
}

/// Sorts the widths and averages those that lie close together.
fn mergeWidths(widths: []i32, threshold: i32) usize {
    if (widths.len <= 1) return widths.len;
    std.mem.sort(i32, widths, {}, std.sort.asc(i32));
    var start: usize = 0;
    var value = widths[0];
    const last = widths.len - 1;
    var i: usize = 1;
    while (i < widths.len) : (i += 1) {
        if (widths[i] - value <= threshold and i != last) continue;
        if (widths[i] - value <= threshold) i += 1;
        var sum: i32 = 0;
        for (widths[start..i]) |*w| {
            sum += w.*;
            w.* = 0;
        }
        // FreeType divides by the position, not by how many it added up.
        widths[start] = @divTrunc(sum, @as(i32, @intCast(i)));
        if (i < last) {
            start = i + 1;
            value = widths[start];
        }
    }
    var count: usize = 1;
    for (widths[1..]) |w| if (w != 0) {
        widths[count] = w;
        count += 1;
    };
    return count;
}

fn findBlue(arena: std.mem.Allocator, font: ttf.Font, height: Script.Height) error{OutOfMemory}!?Blue {
    var flats: [16]i32 = undefined;
    var rounds: [16]i32 = undefined;
    var flat_count: usize = 0;
    var round_count: usize = 0;
    var lowest: i32 = std.math.maxInt(i16);
    var highest: i32 = std.math.minInt(i16);
    var letters = std.unicode.Utf8View.initUnchecked(height.letters).iterator();
    while (letters.nextCodepoint()) |c| {
        const outline = try load(arena, font, c) orelse continue;
        if (outline.points.len <= 2) continue;
        const extreme = findExtreme(&outline, height.top, &lowest, &highest);
        if (extreme.round) {
            rounds[round_count] = extreme.y;
            round_count += 1;
        } else {
            flats[flat_count] = extreme.y;
            flat_count += 1;
        }
    }
    if (flat_count + round_count == 0) return null;
    std.mem.sort(i32, flats[0..flat_count], {}, std.sort.asc(i32));
    std.mem.sort(i32, rounds[0..round_count], {}, std.sort.asc(i32));
    var reference = if (flat_count > 0) flats[flat_count / 2] else rounds[round_count / 2];
    var overshoot = if (round_count > 0) rounds[round_count / 2] else reference;
    if (overshoot != reference and height.top != (overshoot > reference)) {
        reference = @divTrunc(reference + overshoot, 2);
        overshoot = reference;
    }
    return .{
        .reference = reference,
        .overshoot = overshoot,
        .lowest = lowest,
        .highest = highest,
        .top = height.top,
        .x_height = height.x_height,
    };
}

const Extreme = struct { y: i32, round: bool };

/// The highest or lowest point, and whether the outline is curved there.
fn findExtreme(outline: *const hint_outline.Outline, top: bool, lowest: *i32, highest: *i32) Extreme {
    var best: ?i32 = null;
    var contour = outline.contours[0];
    var at: u16 = 0;
    for (outline.contours) |c| for (outline.points[c.first .. @as(usize, c.last) + 1], c.first..) |p, i| {
        if (best == null or if (top) p.fy > best.? else p.fy < best.?) {
            best = p.fy;
            contour = c;
            at = @intCast(i);
            if (top) highest.* = @max(highest.*, p.fy) else lowest.* = @min(lowest.*, p.fy);
        } else if (top) {
            lowest.* = @min(lowest.*, p.fy);
        } else {
            highest.* = @max(highest.*, p.fy);
        }
    };
    const points = outline.points;
    const start = points[at];
    var first = at;
    var last = at;
    var on_first: ?u16 = if (start.on_curve) at else null;
    var on_last = on_first;
    var i = at;
    while (true) {
        i = contour.previous(i);
        const p = points[i];
        const rise: i32 = @intCast(@abs(p.fy - start.fy));
        if (rise > 5 and @abs(p.fx - start.fx) <= 20 * rise) break;
        first = i;
        if (p.on_curve) {
            on_first = i;
            if (on_last == null) on_last = i;
        }
        if (i == at) break;
    }
    i = at;
    while (true) {
        i = contour.next(i);
        const p = points[i];
        const rise: i32 = @intCast(@abs(p.fy - start.fy));
        if (rise > 5 and @abs(p.fx - start.fx) <= 20 * rise) break;
        last = i;
        if (p.on_curve) {
            on_last = i;
            if (on_first == null) on_first = i;
        }
        if (i == at) break;
    }
    const flat = on_first != null and on_last != null and
        @abs(points[on_last.?].fx - points[on_first.?].fx) > @divTrunc(outline.units_per_em, 14);
    return .{ .y = start.fy, .round = !flat and (!points[first].on_curve or !points[last].on_curve) };
}

/// Keeps one height from reaching into the next.
fn separate(blues: []Blue) void {
    if (blues.len == 0) return;
    var order: [max_blues]u8 = undefined;
    for (&order, 0..) |*o, i| o.* = @intCast(i);
    for (1..blues.len) |i| {
        var j = i;
        while (j > 0 and inner(blues[order[j]]) < inner(blues[order[j - 1]])) : (j -= 1) std.mem.swap(u8, &order[j], &order[j - 1]);
    }
    for (order[0 .. blues.len - 1], order[1..blues.len]) |a, b| {
        const limit = outer(&blues[b]).*;
        const reach = outer(&blues[a]);
        if (reach.* > limit) reach.* = limit;
    }
}

fn inner(b: Blue) i32 {
    return if (b.top) b.reference else b.overshoot;
}

fn outer(b: *Blue) *i32 {
    return if (b.top) &b.overshoot else &b.reference;
}

pub const Style = packed struct(u8) {
    script: enum(u7) { cyrillic, greek, latin, subscript, superscript, none } = .none,
    non_base: bool = false,
};

/// The style of every glyph that the font's character map reaches.
pub fn styles(allocator: std.mem.Allocator, font: ttf.Font) error{OutOfMemory}![]Style {
    const out = try allocator.alloc(Style, font.num_glyphs);
    @memset(out, .{});
    for (ranges) |r| for (r.first..@as(usize, r.last) + 1) |c| {
        const glyph = font.glyphIndex(@intCast(c));
        if (glyph == 0) continue;
        const style = &out[glyph];
        if (@backingInt(r.script) > @backingInt(style.script)) continue;
        style.* = .{ .script = @fromBackingInt(@intCast(@backingInt(r.script))), .non_base = r.non_base or style.non_base };
    };
    return out;
}

const Range = struct { first: u21, last: u21, script: Script, non_base: bool = false };

const ranges = [_]Range{
    .{ .first = 0x0020, .last = 0x005D, .script = .latin },
    .{ .first = 0x005E, .last = 0x0060, .script = .latin, .non_base = true },
    .{ .first = 0x0061, .last = 0x007D, .script = .latin },
    .{ .first = 0x007E, .last = 0x007E, .script = .latin, .non_base = true },
    .{ .first = 0x007F, .last = 0x007F, .script = .latin },
    .{ .first = 0x00A0, .last = 0x00A7, .script = .latin },
    .{ .first = 0x00A8, .last = 0x00A9, .script = .latin, .non_base = true },
    .{ .first = 0x00AA, .last = 0x00AA, .script = .superscript },
    .{ .first = 0x00AB, .last = 0x00AD, .script = .latin },
    .{ .first = 0x00AE, .last = 0x00B0, .script = .latin, .non_base = true },
    .{ .first = 0x00B1, .last = 0x00B1, .script = .latin },
    .{ .first = 0x00B2, .last = 0x00B3, .script = .superscript },
    .{ .first = 0x00B4, .last = 0x00B4, .script = .latin, .non_base = true },
    .{ .first = 0x00B5, .last = 0x00B7, .script = .latin },
    .{ .first = 0x00B8, .last = 0x00B8, .script = .latin, .non_base = true },
    .{ .first = 0x00B9, .last = 0x00BA, .script = .superscript },
    .{ .first = 0x00BB, .last = 0x00BB, .script = .latin },
    .{ .first = 0x00BC, .last = 0x00BE, .script = .latin, .non_base = true },
    .{ .first = 0x00BF, .last = 0x02AF, .script = .latin },
    .{ .first = 0x02B0, .last = 0x02B8, .script = .superscript },
    .{ .first = 0x02B9, .last = 0x02DF, .script = .latin, .non_base = true },
    .{ .first = 0x02E0, .last = 0x02E4, .script = .superscript },
    .{ .first = 0x02E5, .last = 0x036F, .script = .latin, .non_base = true },
    .{ .first = 0x0370, .last = 0x0379, .script = .greek },
    .{ .first = 0x037A, .last = 0x037A, .script = .greek, .non_base = true },
    .{ .first = 0x037B, .last = 0x0383, .script = .greek },
    .{ .first = 0x0384, .last = 0x0385, .script = .greek, .non_base = true },
    .{ .first = 0x0386, .last = 0x03FF, .script = .greek },
    .{ .first = 0x0400, .last = 0x0482, .script = .cyrillic },
    .{ .first = 0x0483, .last = 0x0489, .script = .cyrillic, .non_base = true },
    .{ .first = 0x048A, .last = 0x052F, .script = .cyrillic },
    .{ .first = 0x1AB0, .last = 0x1ABE, .script = .latin, .non_base = true },
    .{ .first = 0x1C80, .last = 0x1C8F, .script = .cyrillic },
    .{ .first = 0x1D00, .last = 0x1D2B, .script = .latin },
    .{ .first = 0x1D2C, .last = 0x1D61, .script = .superscript },
    .{ .first = 0x1D62, .last = 0x1D6A, .script = .subscript },
    .{ .first = 0x1D6B, .last = 0x1D77, .script = .latin },
    .{ .first = 0x1D78, .last = 0x1D78, .script = .superscript },
    .{ .first = 0x1D79, .last = 0x1D9A, .script = .latin },
    .{ .first = 0x1D9B, .last = 0x1DBF, .script = .superscript },
    .{ .first = 0x1DC0, .last = 0x1DFF, .script = .latin, .non_base = true },
    .{ .first = 0x1E00, .last = 0x1EFF, .script = .latin },
    .{ .first = 0x1F00, .last = 0x1FBC, .script = .greek },
    .{ .first = 0x1FBD, .last = 0x1FC1, .script = .greek, .non_base = true },
    .{ .first = 0x1FC2, .last = 0x1FCC, .script = .greek },
    .{ .first = 0x1FCD, .last = 0x1FCF, .script = .greek, .non_base = true },
    .{ .first = 0x1FD0, .last = 0x1FDC, .script = .greek },
    .{ .first = 0x1FDD, .last = 0x1FDF, .script = .greek, .non_base = true },
    .{ .first = 0x1FE0, .last = 0x1FEC, .script = .greek },
    .{ .first = 0x1FED, .last = 0x1FEF, .script = .greek, .non_base = true },
    .{ .first = 0x1FF0, .last = 0x1FFC, .script = .greek },
    .{ .first = 0x1FFD, .last = 0x1FFE, .script = .greek, .non_base = true },
    .{ .first = 0x1FFF, .last = 0x1FFF, .script = .greek },
    .{ .first = 0x2000, .last = 0x2016, .script = .latin },
    .{ .first = 0x2017, .last = 0x2017, .script = .latin, .non_base = true },
    .{ .first = 0x2018, .last = 0x203D, .script = .latin },
    .{ .first = 0x203E, .last = 0x203E, .script = .latin, .non_base = true },
    .{ .first = 0x203F, .last = 0x206F, .script = .latin },
    .{ .first = 0x2070, .last = 0x207F, .script = .superscript },
    .{ .first = 0x2080, .last = 0x209C, .script = .subscript },
    .{ .first = 0x20A0, .last = 0x20B8, .script = .latin },
    .{ .first = 0x20BA, .last = 0x20CF, .script = .latin },
    .{ .first = 0x2150, .last = 0x218F, .script = .latin },
    .{ .first = 0x2C60, .last = 0x2C7B, .script = .latin },
    .{ .first = 0x2C7C, .last = 0x2C7C, .script = .subscript },
    .{ .first = 0x2C7D, .last = 0x2C7D, .script = .superscript },
    .{ .first = 0x2C7E, .last = 0x2C7F, .script = .latin },
    .{ .first = 0x2DE0, .last = 0x2DFF, .script = .cyrillic, .non_base = true },
    .{ .first = 0x2E00, .last = 0x2E7F, .script = .latin },
    .{ .first = 0xA640, .last = 0xA66E, .script = .cyrillic },
    .{ .first = 0xA66F, .last = 0xA67F, .script = .cyrillic, .non_base = true },
    .{ .first = 0xA680, .last = 0xA69D, .script = .cyrillic },
    .{ .first = 0xA69E, .last = 0xA69F, .script = .cyrillic, .non_base = true },
    .{ .first = 0xA720, .last = 0xA76F, .script = .latin },
    .{ .first = 0xA770, .last = 0xA770, .script = .superscript },
    .{ .first = 0xA771, .last = 0xA787, .script = .latin },
    .{ .first = 0xA788, .last = 0xA788, .script = .latin, .non_base = true },
    .{ .first = 0xA789, .last = 0xA7F7, .script = .latin },
    .{ .first = 0xA7F8, .last = 0xA7F9, .script = .superscript },
    .{ .first = 0xA7FA, .last = 0xA7FA, .script = .latin, .non_base = true },
    .{ .first = 0xA7FB, .last = 0xA7FF, .script = .latin },
    .{ .first = 0xAB30, .last = 0xAB5B, .script = .latin },
    .{ .first = 0xAB5C, .last = 0xAB5F, .script = .superscript },
    .{ .first = 0xAB60, .last = 0xAB6F, .script = .latin },
    .{ .first = 0xFB00, .last = 0xFB06, .script = .latin },
    .{ .first = 0x1D400, .last = 0x1D7FF, .script = .latin },
};
