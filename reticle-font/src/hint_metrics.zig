//! What the automatic hinter knows about a font: which script each glyph
//! belongs to, how thick that script's strokes are, and the heights (baseline,
//! x-height, capital height) that its letters share.
//!
//! Derived from skrifa's autohinter, Copyright 2019 Fontations Developers (see
//! LICENSE.skrifa beside this package's sources), which follows FreeType's.

const std = @import("std");
const ttf = @import("ttf.zig");
const hint_outline = @import("hint_outline.zig");
const shape = @import("shape.zig");
const hint_segments = @import("hint_segments.zig");

const multiply = hint_outline.multiply;

/// In the order in which a glyph that several scripts share is claimed.
pub const Script = enum(u8) {
    cyrillic,
    greek,
    hebrew,
    latin,
    subscript,
    superscript,
    /// Scripts that are drawn as designed because we do not know their heights.
    other,
    /// Everything else: arrows, check marks, ideographs.
    symbol,

    const Letters = struct {
        /// The first of these that the font has gives the usual stroke.
        standard: []const u8 = "",
        heights: []const Height = &.{},
        ideographic: bool = false,
    };

    const Height = struct {
        letters: []const u8,
        /// Ideographs with a flat side at this height; `letters` has the others.
        flat: []const u8 = "",
        top: bool = false,
        /// Only flat parts of some length count, if there are any.
        long: bool = false,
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
            .hebrew => .{ .standard = "ם", .heights = &.{
                .{ .letters = "בדהחךכםס", .top = true, .long = true },
                .{ .letters = "בטכםסצ" },
                .{ .letters = "קךןףץ" },
            } },
            .other => .{},
            .symbol => .{ .standard = "田囗", .ideographic = true, .heights = &.{
                .{
                    .letters = "他们你來們到和地对對就席我时時會来為能舰說说这這齊",
                    .flat = "军同已愿既星是景民照现現理用置要軍那配里開雷露面顾",
                    .top = true,
                },
                .{
                    .letters = "个为人他以们你來個們到和大对對就我时時有来為要說说",
                    .flat = "主些因它想意理生當看着置者自著裡过还进進過道還里面",
                },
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

/// The usual strokes along one axis, in font units.
pub const Axis = struct {
    widths: [16]i32 = @splat(0),
    count: u8 = 0,
    standard: i32,
    edge_distance: i32,

    fn unknown(units: i32) Axis {
        const width = hint_segments.constant(units, 50);
        return .{ .standard = width, .edge_distance = @divTrunc(width, 5) };
    }

    /// 0 when the font has no usual stroke.
    pub fn widest(self: *const Axis) i32 {
        return if (self.count > 0) self.widths[self.count - 1] else 0;
    }
};

pub const Metrics = struct {
    ideographic: bool = false,
    /// Of strokes that run up.
    across: Axis,
    /// Of strokes that run to the side.
    up: Axis,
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
        const v = hint_outline.divide(std.math.lossyCast(i32, size * 64.0), units_per_em);
        return .{ .x = v, .y = v };
    }

    pub fn init(metrics: *const Metrics, size: f32, units_per_em: u16) Scale {
        var self: Scale = .plain(size, units_per_em);
        const blues = metrics.blues[0..metrics.blue_count];
        if (metrics.ideographic) {
            for (blues, self.blues[0..blues.len]) |b, *out| out.* = fitIdeographs(b, self.y);
            return self;
        }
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

    fn fitIdeographs(b: Blue, scale: i32) Fitted {
        if (@abs(multiply(b.reference - b.overshoot, scale)) > 48) return .{};
        const reference = (multiply(b.reference, scale) +| 32) & ~@as(i32, 63);
        const apart = hint_outline.divide(reference, scale) -| b.overshoot;
        const pixels = (multiply(@intCast(@min(@abs(apart), std.math.maxInt(i32))), scale) +| 32) & ~@as(i32, 63);
        return .{ .reference = reference, .overshoot = if (apart < 0) reference +| pixels else reference -| pixels, .active = true };
    }
};

pub fn measure(arena: std.mem.Allocator, font: ttf.Font, script: Script) error{OutOfMemory}!Metrics {
    const units: i32 = font.head.units_per_em;
    const letters = script.letters();
    var self: Metrics = .{ .ideographic = letters.ideographic, .across = .unknown(units), .up = .unknown(units) };
    var standard = std.unicode.Utf8View.initUnchecked(letters.standard).iterator();
    while (standard.nextCodepoint()) |c| {
        var outline = try load(arena, font, c) orelse continue;
        outline.analyze();
        self.up = try usualStrokes(arena, &outline) orelse self.up;
        outline.transpose();
        self.across = try usualStrokes(arena, &outline) orelse self.across;
        break;
    }
    for (letters.heights) |height| {
        const blue = if (letters.ideographic) findIdeographBlue(arena, font, height) else findBlue(arena, font, height);
        self.blues[self.blue_count] = try blue orelse continue;
        self.blue_count += 1;
    }
    if (!letters.ideographic) separate(self.blues[0..self.blue_count]);
    return self;
}

fn usualStrokes(arena: std.mem.Allocator, outline: *const hint_outline.Outline) error{OutOfMemory}!?Axis {
    const segments = try hint_segments.segments(arena, outline) orelse return null;
    hint_segments.link(outline, segments, 0);
    var self: Axis = .unknown(outline.units_per_em);
    var count: usize = 0;
    for (segments, 0..) |s, i| {
        const other = s.link orelse continue;
        if (other <= i or segments[other].link != @as(u16, @intCast(i))) continue;
        if (count == self.widths.len) break;
        self.widths[count] = @intCast(@abs(s.pos - segments[other].pos));
        count += 1;
    }
    self.count = @intCast(mergeWidths(self.widths[0..@max(count, 1)], @divTrunc(outline.units_per_em, 100)));
    self.standard = self.widths[0];
    self.edge_distance = @divTrunc(self.standard, 5);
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
        const extreme = findExtreme(&outline, height, &lowest, &highest) orelse continue;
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

fn findIdeographBlue(arena: std.mem.Allocator, font: ttf.Font, height: Script.Height) error{OutOfMemory}!?Blue {
    const full = try middleExtreme(arena, font, height.letters, height.top);
    const flat = try middleExtreme(arena, font, height.flat, height.top);
    var reference = full orelse flat orelse return null;
    var overshoot = flat orelse reference;
    if (overshoot != reference and height.top != (overshoot < reference)) {
        reference = @divTrunc(reference + overshoot, 2);
        overshoot = reference;
    }
    return .{ .reference = reference, .overshoot = overshoot, .lowest = 0, .highest = 0, .top = height.top, .x_height = false };
}

fn middleExtreme(arena: std.mem.Allocator, font: ttf.Font, text: []const u8, top: bool) error{OutOfMemory}!?i32 {
    var found: [32]i32 = undefined;
    var count: usize = 0;
    var letters = std.unicode.Utf8View.initUnchecked(text).iterator();
    while (letters.nextCodepoint()) |c| {
        const outline = try load(arena, font, c) orelse continue;
        if (outline.points.len <= 2) continue;
        var best = outline.points[0].fy;
        for (outline.points[1..]) |p| best = if (top) @max(best, p.fy) else @min(best, p.fy);
        found[count] = best;
        count += 1;
    }
    std.mem.sort(i32, found[0..count], {}, std.sort.asc(i32));
    return if (count == 0) null else found[count / 2];
}

const Extreme = struct { y: i32, round: bool };

/// The highest or lowest point, and whether the outline is curved there.
fn findExtreme(outline: *const hint_outline.Outline, height: Script.Height, lowest: *i32, highest: *i32) ?Extreme {
    const top = height.top;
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
    const on: ?u16 = if (start.on_curve) at else null;
    var part: Part = .{ .y = start.fy, .first = at, .last = at, .on_first = on, .on_last = on };
    var i = at;
    while (true) {
        i = contour.previous(i);
        const p = points[i];
        const rise: i32 = @intCast(@abs(p.fy - start.fy));
        if (rise > 5 and @abs(p.fx - start.fx) <= 20 * rise) break;
        part.first = i;
        if (p.on_curve) {
            part.on_first = i;
            if (part.on_last == null) part.on_last = i;
        }
        if (i == at) break;
    }
    i = at;
    while (true) {
        i = contour.next(i);
        const p = points[i];
        const rise: i32 = @intCast(@abs(p.fy - start.fy));
        if (rise > 5 and @abs(p.fx - start.fx) <= 20 * rise) break;
        part.last = i;
        if (p.on_curve) {
            part.on_last = i;
            if (part.on_first == null) part.on_first = i;
        }
        if (i == at) break;
    }
    if (height.long and part.isShort(outline, contour) and !part.lengthen(outline, contour, at, i)) return null;
    const flat = part.on_first != null and part.on_last != null and
        @abs(points[part.on_last.?].fx - points[part.on_first.?].fx) > @divTrunc(outline.units_per_em, 14);
    return .{ .y = part.y, .round = !flat and (!points[part.first].on_curve or !points[part.last].on_curve) };
}

/// Points of a contour that lie at about the same height.
const Part = struct {
    y: i32,
    first: u16,
    last: u16,
    on_first: ?u16,
    on_last: ?u16,

    fn isShort(self: Part, outline: *const hint_outline.Outline, contour: hint_outline.Contour) bool {
        const points = outline.points;
        if (@abs(points[self.last].fx - points[self.first].fx) >= @divTrunc(outline.units_per_em, 25)) return false;
        const count = contour.last - contour.first;
        const span = if (self.first <= self.last) self.last - self.first else count + 1 - (self.first - self.last);
        return span + 2 <= count;
    }

    /// Looks near the extreme point `at` for a longer part that runs the same
    /// way. `beyond` is the point after this part. False when no way is clear.
    fn lengthen(self: *Part, outline: *const hint_outline.Outline, contour: hint_outline.Contour, at: u16, beyond: u16) bool {
        const points = outline.points;
        var before = contour.previous(at);
        while (points[before].fx == points[at].fx) : (before = contour.previous(before)) {
            if (before == at) return false;
        }
        const rightwards = points[before].fx < points[at].fx;
        const stop = self.first;
        var first = self.last;
        var last = first;
        var on: [2]?u16 = @splat(null);
        var fresh = true;
        while (true) {
            if (fresh) {
                first = last;
                on = @splat(if (points[first].on_curve) first else null);
                fresh = false;
            }
            last = contour.next(last);
            const a = points[first];
            const b = points[last];
            const rise: i32 = @intCast(@abs(b.fy - a.fy));
            if (@abs(self.y - a.fy) > @divTrunc(outline.units_per_em, 4) or (rise > 5 and @abs(b.fx - a.fx) <= 20 * rise)) {
                fresh = true;
            } else {
                if (b.on_curve) on = .{ on[0] orelse last, last };
                if ((a.fx < b.fx) == rightwards and @abs(b.fx - a.fx) >= @divTrunc(outline.units_per_em, 25)) {
                    while (true) {
                        last = contour.next(last);
                        // As in FreeType, `beyond` and not `last` is compared.
                        if (@abs(points[last].fy - a.fy) > 5 and @abs(points[beyond].fx - a.fx) <= 20 * rise) {
                            last = contour.previous(last);
                            break;
                        }
                        on = .{ if (points[last].on_curve) on[0] orelse last else on[0], last };
                        if (last == stop) break;
                    }
                    self.* = .{ .y = a.fy, .first = first, .last = last, .on_first = on[0], .on_last = on[1] };
                    return true;
                }
            }
            if (last == stop) return true;
        }
    }
};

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

pub const Style = struct {
    script: Script = .symbol,
    non_base: bool = false,
};

/// The style of every glyph.
pub fn styles(allocator: std.mem.Allocator, font: ttf.Font, tables: *const shape.Tables) error{OutOfMemory}![]Style {
    const out = try allocator.alloc(Style, font.num_glyphs);
    @memset(out, .{});
    for (unknown) |r| for (r[0]..@as(usize, r[1]) + 1) |c| {
        const glyph = font.glyphIndex(@intCast(c));
        if (glyph != 0) out[glyph].script = .other;
    };
    for (ranges) |r| for (r.first..@as(usize, r.last) + 1) |c| {
        const glyph = font.glyphIndex(@intCast(c));
        if (glyph == 0) continue;
        const style = &out[glyph];
        if (@backingInt(r.script) > @backingInt(style.script)) continue;
        style.* = .{ .script = r.script, .non_base = r.non_base or style.non_base };
    };
    var ligatures = tables.ligatureGlyphs();
    while (ligatures.next()) |glyph| {
        if (glyph < out.len and out[glyph].script == .symbol) out[glyph].script = .latin;
    }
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
    .{ .first = 0x0590, .last = 0x0590, .script = .hebrew },
    .{ .first = 0x0591, .last = 0x05BF, .script = .hebrew, .non_base = true },
    .{ .first = 0x05C0, .last = 0x05C0, .script = .hebrew },
    .{ .first = 0x05C1, .last = 0x05C2, .script = .hebrew, .non_base = true },
    .{ .first = 0x05C3, .last = 0x05C3, .script = .hebrew },
    .{ .first = 0x05C4, .last = 0x05C5, .script = .hebrew, .non_base = true },
    .{ .first = 0x05C6, .last = 0x05C6, .script = .hebrew },
    .{ .first = 0x05C7, .last = 0x05C7, .script = .hebrew, .non_base = true },
    .{ .first = 0x05C8, .last = 0x05FF, .script = .hebrew },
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
    .{ .first = 0xFB1D, .last = 0xFB1D, .script = .hebrew },
    .{ .first = 0xFB1E, .last = 0xFB1E, .script = .hebrew, .non_base = true },
    .{ .first = 0xFB1F, .last = 0xFB4F, .script = .hebrew },
    .{ .first = 0x1D400, .last = 0x1D7FF, .script = .latin },
};

/// The characters of scripts that are not listed above.
const unknown = [_][2]u21{
    .{ 0x0530, 0x058F },
    .{ 0x0600, 0x06FF },
    .{ 0x0750, 0x07FF },
    .{ 0x08A0, 0x093B },
    .{ 0x093D, 0x0950 },
    .{ 0x0953, 0x0963 },
    .{ 0x0966, 0x10CD },
    .{ 0x10D0, 0x10FF },
    .{ 0x1200, 0x167F },
    .{ 0x1740, 0x175F },
    .{ 0x1780, 0x194F },
    .{ 0x19E0, 0x19FF },
    .{ 0x1B80, 0x1BBF },
    .{ 0x1C50, 0x1C7F },
    .{ 0x1C90, 0x1CCF },
    .{ 0x20B9, 0x20B9 },
    .{ 0x2C00, 0x2C5F },
    .{ 0x2C80, 0x2D2D },
    .{ 0x2D30, 0x2DDF },
    .{ 0xA4D0, 0xA63F },
    .{ 0xA6A0, 0xA6FF },
    .{ 0xA800, 0xA82F },
    .{ 0xA880, 0xA92F },
    .{ 0xA9E0, 0xA9FF },
    .{ 0xAA60, 0xAADF },
    .{ 0xAB00, 0xAB2F },
    .{ 0xAB70, 0xABBF },
    .{ 0xFB13, 0xFB17 },
    .{ 0xFB50, 0xFDFF },
    .{ 0xFE70, 0xFEFF },
    .{ 0x102A0, 0x102DF },
    .{ 0x10330, 0x1034F },
    .{ 0x10400, 0x104FF },
    .{ 0x10800, 0x1083F },
    .{ 0x10B00, 0x10B3F },
    .{ 0x10C00, 0x10C4F },
    .{ 0x10D00, 0x10D3F },
    .{ 0x11100, 0x1114F },
    .{ 0x11660, 0x1167F },
    .{ 0x16E40, 0x16E9F },
    .{ 0x1E000, 0x1E02F },
    .{ 0x1E100, 0x1E14F },
    .{ 0x1E900, 0x1E95F },
    .{ 0x1EE00, 0x1EEFF },
};
