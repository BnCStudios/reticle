//! Bounded computed CSS box-shadow list, independent of layout and painting.
//! Input is already resolved by var(); supported layers keep author order.
//! This is not CSSOM serialization and does not grant any painter authority.
const std = @import("std");
const font = @import("font_length.zig");
const Tokens = @import("visual_values.zig").Tokens;
const color = @import("color_cssom.zig");

pub const Error = error{ UnsupportedValue, LayerLimit };
pub const Layer = struct {
    x: i32,
    y: i32,
    blur: u32,
    spread: i32,
    rgba: [4]u8,
};
pub const Bases = struct { em: f64, rem: f64 };
pub const Stack = struct {
    storage: [2]Layer = @splat(.{ .x = 0, .y = 0, .blur = 0, .spread = 0, .rgba = @splat(0) }),
    live_len: u8 = 0,
    source_len: u8 = 0,
    live_source_mask: u8 = 0,

    pub fn authorOrder(stack: *const Stack) []const Layer {
        return stack.storage[0..stack.live_len];
    }
    pub fn paintOrder(stack: *const Stack) BackToFront {
        return .{ .layers = stack.authorOrder() };
    }
};
pub const BackToFront = struct {
    layers: []const Layer,
    pub fn next(self: *BackToFront) ?Layer {
        if (self.layers.len == 0) return null;
        const i = self.layers.len - 1;
        const layer = self.layers[i];
        self.layers = self.layers[0..i];
        return layer;
    }
};

fn integer(n: font.Length, bases: Bases) Error!i32 {
    if (n.unit == .percent) return error.UnsupportedValue;
    const px = n.resolve(bases.em, bases.rem);
    if (!std.math.isFinite(px) or @abs(px) > font.max_px or @trunc(px) != px)
        return error.UnsupportedValue;
    return @intFromFloat(px);
}

fn explicitlyTransparent(raw: []const u8) bool {
    if (std.ascii.eqlIgnoreCase(raw, "transparent")) return true;
    if ((raw.len != 5 and raw.len != 9) or raw[0] != '#') return false;
    for (raw[1..]) |c| if (!std.ascii.isHex(c)) return false;
    return if (raw.len == 5) raw[4] == '0' else std.mem.eql(u8, raw[7..], "00");
}

fn simpleSrgbLiteral(raw: []const u8) bool {
    if (std.ascii.eqlIgnoreCase(raw, "black")) return true;
    if (raw[0] == '#') {
        if (raw.len != 4 and raw.len != 5 and raw.len != 7 and raw.len != 9) return false;
        for (raw[1..]) |c| if (!std.ascii.isHex(c)) return false;
        return true;
    }
    const rgba = std.ascii.startsWithIgnoreCase(raw, "rgba(");
    if (!rgba and !std.ascii.startsWithIgnoreCase(raw, "rgb(")) return false;
    if (raw[raw.len - 1] != ')') return false;
    var components = std.mem.splitScalar(u8, raw[if (rgba) @as(usize, 5) else 4 .. raw.len - 1], ',');
    var count: usize = 0;
    while (components.next()) |component| : (count += 1) {
        if (font.number(std.mem.trim(u8, component, " \t\r\n\x0c")) == null) return false;
    }
    return count == if (rgba) @as(usize, 4) else 3;
}

const ParsedLayer = struct { layer: Layer, decimal_alpha: ?f64 };
fn parseLayer(raw: []const u8, bases: Bases, max_blur: u16) Error!?ParsedLayer {
    // Existing term scanner does not split inside rgb(...). The accepted
    // grammar is ordered lengths then one explicit bounded sRGB color.
    var tokens: Tokens = .{ .raw = raw };
    var geometry: [4]i32 = @splat(0);
    var total: usize = 0;
    while (try tokens.next()) |term| {
        if (font.parse(term)) |n| {
            if (total == geometry.len or (total == 2 and n.magnitude < 0))
                return error.UnsupportedValue;
            geometry[total] = try integer(n, bases);
            total += 1;
            continue;
        }
        if (total < 2 or (try tokens.next()) != null or geometry[2] > max_blur) return error.UnsupportedValue;
        if (explicitlyTransparent(term)) {
            // Proof of zero ink is deliberately stricter than RGBA8 rounding.
            // These certified placeholders are valid zero-geometry terms only.
            if (!std.meta.eql(geometry, [4]i32{ 0, 0, 0, 0 })) return error.UnsupportedValue;
            return null;
        }
        if (!simpleSrgbLiteral(term)) return error.UnsupportedValue;
        const rgba = color.paintSolidBackground(term, .{}) orelse return error.UnsupportedValue;
        if (rgba[3] == 0) return error.UnsupportedValue;
        const alpha = if (std.ascii.startsWithIgnoreCase(term, "rgba(")) blk: {
            const comma = std.mem.lastIndexOfScalar(u8, term, ',') orelse return error.UnsupportedValue;
            break :blk font.number(std.mem.trim(u8, term[comma + 1 .. term.len - 1], " \t\r\n\x0c"));
        } else null;
        return .{ .layer = .{ .x = geometry[0], .y = geometry[1], .blur = @intCast(geometry[2]), .spread = geometry[3], .rgba = rgba }, .decimal_alpha = alpha };
    }
    return error.UnsupportedValue;
}

pub fn parseResolved(raw: []const u8, bases: Bases) Error!Stack {
    return parseResolvedBounded(raw, bases, 32, null);
}

/// This type retains source material without conferring paint authority. The
/// transparent slots are proved zero geometry; the one live slot is not.
pub const ObservedExterior = struct {
    layer: Layer,
    source_len: u8,
    live_source_mask: u8,
    decimal_alpha: f64,
};

pub fn observeExterior(raw: []const u8, bases: Bases) Error!ObservedExterior {
    var alpha: [2]?f64 = @splat(null);
    const stack = try parseResolvedBounded(raw, bases, 64, &alpha);
    if (stack.live_len != 1 or stack.source_len < 2) return error.UnsupportedValue;
    const layer = stack.storage[0];
    const decimal_alpha = alpha[0] orelse return error.UnsupportedValue;
    if (@abs(layer.x) > 64 or @abs(layer.y) > 64 or @abs(layer.spread) > 64 or
        layer.blur == 0 or !std.math.isFinite(decimal_alpha) or decimal_alpha <= 0 or decimal_alpha > 1)
        return error.UnsupportedValue;
    return .{ .layer = layer, .source_len = stack.source_len, .live_source_mask = stack.live_source_mask, .decimal_alpha = decimal_alpha };
}

fn parseResolvedBounded(raw: []const u8, bases: Bases, max_blur: u16, alpha: ?*[2]?f64) Error!Stack {
    if (raw.len == 0 or raw.len > 1024 or
        !std.math.isFinite(bases.em) or !std.math.isFinite(bases.rem) or
        bases.em <= 0 or bases.rem <= 0 or bases.em > font.max_px or bases.rem > font.max_px)
        return error.UnsupportedValue;
    // This tiny list scanner only recognizes real top-level separators.
    // Quotes, escapes, comments and unexpected non-CSS trivia stay held.
    var out: Stack = .{};
    var depth: u4 = 0;
    var start: usize = 0;
    for (0..raw.len + 1) |i| {
        if (i == raw.len or (raw[i] == ',' and depth == 0)) {
            if (depth != 0) return error.UnsupportedValue;
            if (out.source_len == 8) return error.LayerLimit;
            out.source_len += 1;
            if (try parseLayer(raw[start..i], bases, max_blur)) |parsed| {
                if (out.live_len == out.storage.len) return error.LayerLimit;
                out.storage[out.live_len] = parsed.layer;
                if (alpha) |values| values[out.live_len] = parsed.decimal_alpha;
                out.live_source_mask |= @as(u8, 1) << @intCast(out.source_len - 1);
                out.live_len += 1;
            }
            start = i + 1;
            continue;
        }
        switch (raw[i]) {
            '(' => {
                if (depth == 8) return error.UnsupportedValue;
                depth += 1;
            },
            ')' => {
                if (depth == 0) return error.UnsupportedValue;
                depth -= 1;
            },
            0...8, 11, 14...31, 127, '\\', '"', '\'', '[', ']', '{', '}', '/' => return error.UnsupportedValue,
            else => {},
        }
    }
    return out;
}

const fixture_bases: Bases = .{ .em = 16, .rem = 16 };
test "both actual exterior layers survive CSS-order canonicalization" {
    const stack = try parseResolved("0 0 #0000 , 0 0 #0000 , 0 16px 32px -16px rgba(0,0,0,.1),0 0 0 1px rgba(0,0,0,.1)", fixture_bases);
    try std.testing.expectEqual(@as(u8, 4), stack.source_len);
    const first: Layer = .{ .x = 0, .y = 16, .blur = 32, .spread = -16, .rgba = .{ 0, 0, 0, 26 } };
    const second: Layer = .{ .x = 0, .y = 0, .blur = 0, .spread = 1, .rgba = .{ 0, 0, 0, 26 } };
    try std.testing.expectEqualSlices(Layer, &.{ first, second }, stack.authorOrder());
    var back = stack.paintOrder();
    try std.testing.expectEqual(second, back.next().?);
    try std.testing.expectEqual(first, back.next().?);
    try std.testing.expect(back.next() == null);
}

test "relative bases resolve once, signs and slots survive ordered compaction" {
    const stack = try parseResolved("-1em .5rem 2px +1px #ff000080, 0 0 TRANSPARENT, 2px 4px black", .{ .em = 12, .rem = 20 });
    try std.testing.expectEqualSlices(Layer, &.{
        .{ .x = -12, .y = 10, .blur = 2, .spread = 1, .rgba = .{ 255, 0, 0, 128 } },
        .{ .x = 2, .y = 4, .blur = 0, .spread = 0, .rgba = .{ 0, 0, 0, 255 } },
    }, stack.authorOrder());
    var reverse = stack.paintOrder();
    try std.testing.expectEqual(@as(i32, 2), reverse.next().?.x);
    try std.testing.expectEqual(@as(i32, -12), reverse.next().?.x);
    try std.testing.expectEqual(@as(usize, 0), (try parseResolved("0 0 #a2c0, 0 0 #12feab00", fixture_bases)).authorOrder().len);
}

test "no malformed, mixed, rounded-zero or visually untyped layer is elided" {
    for ([_][]const u8{
        "",                           "none, 0 0 black",         "0 0 black, ",                                                    "0 0 black,,0 0 black",
        "0 0 rgba(0,0,0,.1",          "0 0 rgba(0,0,0,.1))",     "0 0 rgb(1, 2,)",                                                 "0 0 rgba(0,0,0,.00001)",
        "0 0 rgba(0,0,0,0)",          "0 0 #ZZZ0",               "2px 0 #0000",                                                    "0 0 -1px black",
        "0 0 -.001px black",          "0 0 33px black",          "1% 0 black",                                                     ".11em 0 black",
        "0 0 black, inset 0 0 black", "0 0 currentColor",        "0 0 light-dark(black,white)",                                    "0 0 black 0",
        "0 0 black /* nope */",       "0 0 RGB(from red r g b)", "0 0 rgb(calc(calc(calc(calc(calc(calc(calc(calc(1)))))))) 0 0)",
    }) |raw| try std.testing.expectError(error.UnsupportedValue, parseResolved(raw, fixture_bases));
    try std.testing.expectError(error.UnsupportedValue, parseResolved("0 0 black", .{ .em = 0, .rem = 16 }));
}

test "all source and live caps apply without truncating or merging" {
    const p = "0 0 #0000";
    try std.testing.expectError(error.LayerLimit, parseResolved("0 0 black,0 0 black,0 0 black", fixture_bases));
    const eight = p ++ "," ++ p ++ "," ++ p ++ "," ++ p ++ "," ++ p ++ "," ++ p ++ "," ++ p ++ "," ++ p;
    try std.testing.expectEqual(@as(u8, 8), (try parseResolved(eight, fixture_bases)).source_len);
    try std.testing.expectError(error.LayerLimit, parseResolved(eight ++ "," ++ p, fixture_bases));
    const over: [1025]u8 = @splat(' ');
    try std.testing.expectError(error.UnsupportedValue, parseResolved(&over, fixture_bases));
}

/// Certify two typed live black layers for a downstream placement proof.
/// Does not promise rounded caster geometry or paint ownership.
pub fn complementaryBlackPair(raw: []const u8, bases: Bases) Error![2]Layer {
    const stack = try parseResolved(raw, bases);
    if (stack.live_len != 2) return error.UnsupportedValue;
    var ring = false;
    var blurred = false;
    for (stack.authorOrder()) |item| {
        if (!std.mem.eql(u8, item.rgba[0..3], &.{ 0, 0, 0 }) or item.rgba[3] == 0 or
            @abs(item.x) > 64 or @abs(item.y) > 64 or @abs(item.spread) > 64)
            return error.UnsupportedValue;
        if (item.blur == 0) {
            if (ring or item.x != 0 or item.y != 0 or item.spread <= 0) return error.UnsupportedValue;
            ring = true;
        } else {
            if (blurred or item.blur < 4 or item.blur % 2 != 0 or item.spread >= 0) return error.UnsupportedValue;
            blurred = true;
        }
    }
    return stack.storage;
}

test "complementary authority is never inferred from a rounded-zero or unsupported layer" {
    for ([_][]const u8{
        "inset 0 0 0 1px black,0 16px 32px -16px black",
        "1px 0 0 1px black,0 16px 32px -16px black",
        "0 0 0 1px black,0 16px 31px -16px black",
        "0 0 0 1px red,0 16px 32px -16px black",
        "0 0 0 1px rgba(0,0,0,.00001),0 16px 32px -16px black",
        "0 0 0 1px black,0 0 0 2px black",
        "0 0 0 1px black",
    }) |raw| try std.testing.expectError(error.UnsupportedValue, complementaryBlackPair(raw, fixture_bases));
}

/// One actual positive-spread exterior layer, plus explicitly transparent
/// source slots. Preserve the authored sparse topology without inventing a
/// synthetic second layer. No permission to paint this as an inset.
pub fn ringWithTransparentSlots(raw: []const u8, bases: Bases) Error!Stack {
    const stack = try parseResolved(raw, bases);
    if (stack.live_len != 1 or stack.source_len < 2) return error.UnsupportedValue;
    const item = stack.storage[0];
    if (item.x != 0 or item.y != 0 or item.blur != 0 or item.spread <= 0 or item.spread > 64)
        return error.UnsupportedValue;
    return stack;
}

test "an authentic exterior ring retains the skipped slots before its live layer" {
    const resolved = try ringWithTransparentSlots("0 0 #0000, 0 0 #0000, 0 0 0 1px rgba(0,0,0,.1)", fixture_bases);
    try std.testing.expectEqual(@as(u8, 3), resolved.source_len);
    try std.testing.expectEqual(@as(u8, 4), resolved.live_source_mask);
    const ring = resolved.authorOrder()[0];
    try std.testing.expectEqual(Layer{ .x = 0, .y = 0, .blur = 0, .spread = 1, .rgba = .{ 0, 0, 0, 26 } }, ring);
    // Changing either transparent source slot into real ink cannot enter
    // this narrower path or borrow its future paint exclusion.
    try std.testing.expectError(error.UnsupportedValue, ringWithTransparentSlots("0 0 #0001, 0 0 #0000, 0 0 0 1px rgba(0,0,0,.1)", fixture_bases));
}

test "observing an authored high blur retains ordered slots without altering the painter grammar" {
    const raw = "0 0 #0000,0 0 #0000,0 25px 50px -12px rgba(0,0,0,.25)";
    const observed = try observeExterior(raw, fixture_bases);
    try std.testing.expectEqual(@as(u8, 3), observed.source_len);
    try std.testing.expectEqual(@as(u8, 4), observed.live_source_mask);
    try std.testing.expectEqual(@as(i32, 25), observed.layer.y);
    try std.testing.expectEqual(@as(i32, -12), observed.layer.spread);
    try std.testing.expectEqual(@as(u32, 50), observed.layer.blur);
    try std.testing.expectEqual(@as(f64, 0.25), observed.decimal_alpha);
    try std.testing.expectError(error.UnsupportedValue, parseResolved(raw, fixture_bases));
    try std.testing.expectError(error.UnsupportedValue, observeExterior("0 0 #0000,1px 0 #0000,0 25px 50px -12px rgba(0,0,0,.25)", fixture_bases));
    try std.testing.expectError(error.UnsupportedValue, observeExterior("0 0 #0000,0 25px 65px -12px rgba(0,0,0,.25)", fixture_bases));
}
