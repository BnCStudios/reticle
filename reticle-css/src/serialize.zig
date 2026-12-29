//! Computed values as the text that scripts read.

const std = @import("std");
const background_text = @import("background_text.zig");
const color_mod = @import("color.zig");
const computed_math = @import("computed_math.zig");
const computed_style = @import("computed_style.zig");
const computed_values = @import("computed_values.zig");
const decorations = @import("properties/text.zig");
const grammar = @import("properties/grammar.zig");
const image_text = @import("image_text.zig");
const individual_transforms = @import("specified/individual_transforms.zig");
const length_value = @import("length_value.zig");
const logical = @import("logical.zig");
const media_query = @import("media_query.zig");
const property_table = @import("property_table.zig");
const source_text = @import("source_text.zig");
const tokenizer = @import("tokenizer.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const ComputedStyle = computed_style.ComputedStyle;
const eql = std.ascii.eqlIgnoreCase;
const matchesAny = source_text.matchesAnyIgnoreCase;

/// The computed value of a longhand or custom property. Empty when there is no such property.
pub fn computedValue(a: Allocator, style: *const ComputedStyle, name: []const u8, media: media_query.MediaContext) Error![]const u8 {
    if (std.mem.startsWith(u8, name, "--")) return style.getCustomProp(name) orelse "";
    const named = property_table.find(name) orelse return "";
    const property = property_table.find(logical.physicalName(style, named.name)).?;
    const raw = source_text.trimCss(style.properties.get(property.name) orelse property.initial orelse return "");
    const ctx = style.lengthContext(media);
    return switch (property.kind) {
        .text => collapsed(a, raw),
        .keyword => std.ascii.allocLowerString(a, try collapsed(a, raw)),
        .number => numberText(a, if (std.mem.eql(u8, property.name, "font-weight"))
            computed_values.fontWeight(raw)
        else
            std.fmt.parseFloat(f32, raw) catch return property.initial.?),
        .integer => std.fmt.allocPrint(a, "{d}", .{std.fmt.parseInt(i32, raw, 10) catch return property.initial.?}),
        .opacity => numberText(a, parseOpacity(raw) orelse 1),
        .length => lengthText(a, property, raw, ctx, style),
        .line_width => lineWidthText(a, property.name, raw, ctx, style),
        .line_height => blk: {
            if (length_value.parseLength(raw)) |len| break :blk pxText(a, len.toPx(ctx));
            const factor = std.fmt.parseFloat(f32, raw) catch break :blk "normal";
            break :blk pxText(a, factor * style.font_size);
        },
        .length_pair => pairText(a, raw, ctx),
        .color => colorText(a, usedColor(style, property.name, media.color_scheme)),
        .paint => if (color_mod.parseColor(raw) == null) collapsed(a, raw) else colorText(a, usedColor(style, property.name, media.color_scheme)),
        .alignment => alignmentText(a, property, raw),
        .decoration_line => decorationLineText(a, raw),
        .image => image_text.imagesText(a, style, property.name, media, null),
        .background_position => layersText(a, style, raw, ctx, background_text.position),
        .background_size => layersText(a, style, raw, ctx, background_text.size),
        .background_repeat => layersText(a, style, raw, ctx, background_text.repeat),
        .background_keyword => layersText(a, style, raw, ctx, background_text.keyword),
        .font_family => familyText(a, raw),
        .individual_transform => try individual_transforms.computed(a, property.name, raw, ctx) orelse "none",
        .shadow => shadowText(a, style, raw, ctx, media.color_scheme, if (std.mem.eql(u8, property.name, "box-shadow")) 4 else 3),
    };
}

/// A shorthand from the values of its longhands in `style`, or empty when it cannot say them.
pub fn joinShorthand(a: Allocator, style: *const ComputedStyle, property: *const grammar.Property, values: []const []const u8) Error![]const u8 {
    const same = std.mem.eql;
    switch (property.join) {
        .none => return "",
        .list => return std.mem.join(a, " ", values),
        .pair => return if (same(u8, values[0], values[1])) values[0] else std.mem.join(a, " ", values),
        .box => return boxText(a, values[0..4].*),
        .outline => return std.mem.join(a, " ", &.{ values[2], values[1], values[0] }),
        .radii => {
            var pairs: [2][4][]const u8 = undefined;
            for (values, 0..) |value, i| {
                const toks = try grammar.splitValueTokens(a, value);
                pairs[0][i] = toks[0];
                pairs[1][i] = toks[toks.len - 1];
            }
            const horizontal = try boxText(a, pairs[0]);
            const vertical = try boxText(a, pairs[1]);
            return if (same(u8, horizontal, vertical)) horizontal else std.mem.join(a, " / ", &.{ horizontal, vertical });
        },
        .decoration => {
            var parts: std.ArrayList([]const u8) = .empty;
            if (!same(u8, values[0], "none")) try parts.append(a, values[0]);
            if (!same(u8, values[3], "auto")) try parts.append(a, values[3]);
            if (!same(u8, values[1], "solid")) try parts.append(a, values[1]);
            if (!eql(style.getOrInitial("text-decoration-color"), "currentcolor")) try parts.append(a, values[2]);
            return if (parts.items.len == 0) "none" else std.mem.join(a, " ", parts.items);
        },
        .background => {
            var out: std.ArrayList(u8) = .empty;
            var rest: [8][]const u8 = values[0..8].*;
            while (true) {
                var layer: [8][]const u8 = undefined;
                var more = false;
                // The lists have the same length.
                for (layer[1..], rest[1..]) |*of_layer, *list| {
                    const comma = source_text.findTopLevelComma(list.*);
                    of_layer.* = source_text.trimCss(if (comma) |c| list.*[0..c] else list.*);
                    if (comma) |c| list.* = list.*[c + 1 ..];
                    more = more or comma != null;
                }
                if (!more) try out.print(a, "{s} ", .{values[0]});
                try out.print(a, "{s} {s} {s} {s} / {s} {s} {s}", .{ layer[1], layer[4], layer[5], layer[2], layer[3], layer[6], layer[7] });
                if (!more) return out.items;
                try out.appendSlice(a, ", ");
            }
        },
        .font => {
            var parts: std.ArrayList([]const u8) = .empty;
            if (!same(u8, values[0], "normal")) try parts.append(a, values[0]);
            if (!same(u8, values[1], "400")) try parts.append(a, values[1]);
            try parts.append(a, values[2]);
            if (!same(u8, values[3], "normal")) try parts.appendSlice(a, &.{ "/", values[3] });
            try parts.append(a, values[4]);
            return std.mem.join(a, " ", parts.items);
        },
        .container => return if (same(u8, values[1], "normal")) values[0] else std.mem.join(a, " / ", values),
        .border => {
            for (values[3..], 3..) |v, i| if (!same(u8, v, values[i % 3])) return "";
            return std.mem.join(a, " ", values[0..3]);
        },
        .lines => {
            var len = values.len;
            while (len > 1) : (len -= 1) {
                const mirrored = values[if (len > 2) len - 3 else 0];
                const implied = if (@import("properties/grid.zig").isLineName(mirrored)) mirrored else "auto";
                if (!same(u8, values[len - 1], implied)) break;
            }
            return std.mem.join(a, " / ", values[0..len]);
        },
    }
}

fn boxText(a: Allocator, values: [4][]const u8) Error![]const u8 {
    const same = std.mem.eql;
    const len: usize = if (!same(u8, values[1], values[3])) 4 else if (!same(u8, values[0], values[2])) 3 else if (!same(u8, values[0], values[1])) 2 else 1;
    return std.mem.join(a, " ", values[0..len]);
}

/// The values for the layers of the background image. Too few are repeated, and the others dropped.
fn layersText(
    a: Allocator,
    style: *const ComputedStyle,
    raw: []const u8,
    ctx: length_value.LengthContext,
    comptime layerText: fn (Allocator, []const []const u8, length_value.LengthContext) Error!?[]const u8,
) Error![]const u8 {
    var layers: std.ArrayList([]const u8) = .empty;
    var rest = raw;
    while (true) {
        const comma = source_text.findTopLevelComma(rest);
        const toks = try grammar.splitValueTokens(a, if (comma) |c| rest[0..c] else rest);
        try layers.append(a, try layerText(a, toks, ctx) orelse return collapsed(a, raw));
        rest = rest[(comma orelse break) + 1 ..];
    }
    var out: std.ArrayList(u8) = .empty;
    var images: ?[]const u8 = style.getOrInitial("background-image");
    var i: usize = 0;
    while (images) |left| : (i += 1) {
        if (i > 0) try out.appendSlice(a, ", ");
        try out.appendSlice(a, layers.items[i % layers.items.len]);
        images = if (source_text.findTopLevelComma(left)) |c| left[c + 1 ..] else null;
    }
    return out.items;
}

fn decorationLineText(a: Allocator, raw: []const u8) Error![]const u8 {
    const lines = decorations.decorationLines(raw) orelse
        return if (matchesAny(raw, &.{ "spelling-error", "grammar-error" })) std.ascii.allocLowerString(a, raw) else "none";
    var names: std.ArrayList([]const u8) = .empty;
    inline for (comptime std.meta.fieldNames(decorations.DecorationLines)) |name| {
        if (@field(lines, name)) try names.append(a, name);
    }
    return std.mem.join(a, " ", names.items);
}

const generic_families = [_][]const u8{
    "serif", "sans-serif", "monospace", "cursive", "fantasy", "system-ui", "math",
};

/// Quotes stay only around names that are no single identifier or that mean something else without.
fn familyText(a: Allocator, raw: []const u8) Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var rest = raw;
    while (true) {
        const comma = source_text.findTopLevelComma(rest);
        const text = source_text.trimCss(if (comma) |c| rest[0..c] else rest);
        const quoted = text.len > 1 and (text[0] == '"' or text[0] == '\'') and text[text.len - 1] == text[0];
        const name = try tokenizer.unescapeString(a, if (quoted) text else try collapsed(a, text));
        if (out.items.len > 0) try out.appendSlice(a, ", ");
        try out.appendSlice(a, try familyName(a, name, quoted));
        rest = rest[(comma orelse break) + 1 ..];
    }
    return out.items;
}

/// One family. `quoted`: whether it was a string, and so no keyword.
pub fn familyName(a: Allocator, name: []const u8, quoted: bool) Error![]const u8 {
    const generic = matchesAny(name, &generic_families);
    if (generic and !quoted) return std.ascii.allocLowerString(a, name);
    if (!generic and isIdentifier(name) and !grammar.isCssWideKeyword(name) and !eql(name, "default")) return name;
    var out: std.ArrayList(u8) = .empty;
    try appendString(a, &out, name);
    return out.items;
}

/// Whether `name` can be written without quotes and escapes, which `--` at the start can not.
fn isIdentifier(name: []const u8) bool {
    const start = if (name.len > 1 and name[0] == '-') name[1..] else name;
    if (start.len == 0 or start[0] == '-' or std.ascii.isDigit(start[0])) return false;
    for (name) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c >= 0x80)) return false;
    return true;
}

/// A CSS string with its quotes.
pub fn appendString(a: Allocator, out: *std.ArrayList(u8), text: []const u8) Error!void {
    try out.append(a, '"');
    for (text) |c| {
        if (c == '"' or c == '\\') {
            try out.appendSlice(a, &.{ '\\', c });
        } else if (c < 0x20 or c == 0x7f) {
            try out.print(a, "\\{x} ", .{c});
        } else try out.append(a, c);
    }
    try out.append(a, '"');
}

/// At most six significant digits.
pub fn writeNumber(w: *std.Io.Writer, value: f32) std.Io.Writer.Error!void {
    if (value == 0 or !std.math.isFinite(value)) return w.writeByte('0');
    var buf: [64]u8 = undefined;
    const text = std.fmt.bufPrint(&buf, "{e:.5}", .{value}) catch unreachable;
    const mark = std.mem.findScalar(u8, text, 'e').?;
    const exponent = std.fmt.parseInt(i32, text[mark + 1 ..], 10) catch unreachable;
    if (exponent >= -4 and exponent < 6) {
        // The digits that remain after the decimal point. The product is exact in 64 bits.
        const decimals: usize = @intCast(5 - exponent);
        const scale = std.math.pow(u64, 10, decimals);
        const exact = @as(f64, @abs(value)) * @as(f64, @floatFromInt(scale));
        var digits: u64 = @intFromFloat(exact);
        const rest = exact - @floor(exact);
        // Halves go to the even digit.
        if (rest > 0.5 or (rest == 0.5 and digits % 2 == 1)) digits += 1;
        var fixed: [64]u8 = undefined;
        const text_of = std.fmt.bufPrint(&fixed, "{s}{d}.{d:0>[3]}", .{ if (value < 0) "-" else "", digits / scale, digits % scale, decimals }) catch unreachable;
        return w.writeAll(withoutZeros(text_of));
    }
    try w.print("{s}e{c}{d:0>2}", .{ withoutZeros(text[0..mark]), @as(u8, if (exponent < 0) '-' else '+'), @abs(exponent) });
}

fn withoutZeros(text: []const u8) []const u8 {
    if (std.mem.findScalar(u8, text, '.') == null) return text;
    return std.mem.trimEnd(u8, std.mem.trimEnd(u8, text, "0"), ".");
}

fn numberText(a: Allocator, value: f32) Error![]const u8 {
    return numberWith(a, value, "");
}

pub fn pxText(a: Allocator, value: f32) Error![]const u8 {
    return numberWith(a, value, "px");
}

pub fn numberWith(a: Allocator, value: f32, unit: []const u8) Error![]const u8 {
    var buf: [80]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    writeNumber(&w, value) catch unreachable;
    w.writeAll(unit) catch unreachable;
    return a.dupe(u8, w.buffered());
}

fn collapsed(a: Allocator, raw: []const u8) Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(a);
    var quote: u8 = 0;
    for (raw, 0..) |c, i| {
        if (quote != 0) {
            if (c == quote and raw[i - 1] != '\\') quote = 0;
        } else if (c == '"' or c == '\'') {
            quote = c;
        } else if (std.ascii.isWhitespace(c)) {
            if (out.items.len > 0 and out.items[out.items.len - 1] != ' ') try out.append(a, ' ');
            continue;
        }
        try out.append(a, c);
    }
    return out.toOwnedSlice(a);
}

fn parseOpacity(raw: []const u8) ?f32 {
    const v = if (raw.len > 0 and raw[raw.len - 1] == '%')
        (std.fmt.parseFloat(f32, raw[0 .. raw.len - 1]) catch return null) / 100
    else
        std.fmt.parseFloat(f32, raw) catch return null;
    if (std.math.isNan(v)) return null;
    return std.math.clamp(v, 0, 1);
}

fn lengthText(a: Allocator, property: *const grammar.Property, raw: []const u8, ctx: length_value.LengthContext, style: *const ComputedStyle) Error![]const u8 {
    const len = length_value.parseLength(raw) orelse {
        // The automatic minimum size exists only in flex and grid containers.
        if (eql(raw, "auto") and std.mem.startsWith(u8, property.name, "min-") and !style.flex_or_grid_item) return "0px";
        return std.ascii.allocLowerString(a, raw);
    };
    if (!len.dependsOnPercentage()) return pxText(a, std.math.clamp(len.toPx(ctx), -computed_math.max_px, computed_math.max_px));
    if (len.has_math_expr) return collapsed(a, raw);
    if (!len.is_calc) return numberWith(a, len.value, "%");
    var fixed = len;
    fixed.calc_terms.percent = 0;
    const px = fixed.toPx(ctx);
    return std.fmt.allocPrint(a, "calc({s} {c} {s})", .{
        try numberWith(a, len.calc_terms.percent, "%"),
        @as(u8, if (px < 0) '-' else '+'),
        try pxText(a, @abs(px)),
    });
}

/// The used width of a border or outline, a whole number of pixels.
pub fn lineWidth(raw: []const u8, ctx: length_value.LengthContext) f32 {
    if (eql(raw, "thin")) return 1;
    if (eql(raw, "thick")) return 5;
    const len = length_value.parseLength(raw) orelse return 3;
    const px = len.toPx(ctx);
    return if (px <= 0) 0 else @max(1, @floor(px));
}

fn lineWidthText(a: Allocator, name: []const u8, raw: []const u8, ctx: length_value.LengthContext, style: *const ComputedStyle) Error![]const u8 {
    if (std.mem.startsWith(u8, name, "border-")) {
        var buf: [32]u8 = undefined;
        const edge = name[0 .. name.len - "width".len];
        const line_style = style.getOrInitial(std.fmt.bufPrint(&buf, "{s}style", .{edge}) catch unreachable);
        if (matchesAny(line_style, &.{ "none", "hidden" })) return "0px";
    }
    return pxText(a, lineWidth(raw, ctx));
}

fn pairText(a: Allocator, raw: []const u8, ctx: length_value.LengthContext) Error![]const u8 {
    var texts: [2][]const u8 = undefined;
    var count: usize = 0;
    const toks = try grammar.splitValueTokens(a, raw);
    for (toks) |t| {
        if (count == 2) break;
        const len = length_value.parseLength(t) orelse return "0px";
        texts[count] = if (len.dependsOnPercentage()) try collapsed(a, t) else try pxText(a, len.toPx(ctx));
        count += 1;
    }
    if (count == 0) return "0px";
    if (count == 1) texts[1] = texts[0];
    if (std.mem.eql(u8, texts[0], texts[1])) return texts[0];
    return std.mem.join(a, " ", &texts);
}

pub fn usedColor(style: *const ComputedStyle, name: []const u8, scheme: media_query.ColorScheme) color_mod.Color {
    const value = color_mod.parseColorWithScheme(style.getOrInitial(name), scheme) orelse
        color_mod.parseColorWithScheme(property_table.initialValue(name) orelse "currentcolor", scheme).?;
    return switch (value) {
        .rgba => |c| c,
        .transparent => .{ .r = 0, .g = 0, .b = 0, .a = 0 },
        .current_color => if (std.mem.eql(u8, name, "color")) .{ .r = 0, .g = 0, .b = 0, .a = 255 } else usedColor(style, "color", scheme),
    };
}

pub fn colorText(a: Allocator, c: color_mod.Color) Error![]const u8 {
    if (c.a == 255) return std.fmt.allocPrint(a, "rgb({d}, {d}, {d})", .{ c.r, c.g, c.b });
    const alpha = @as(f32, @floatFromInt(c.a)) / 255;
    // Two decimals where they stand for the same of the 256 steps.
    const short = @round(alpha * 100) / 100;
    const rounded = if (@round(short * 255) == @as(f32, @floatFromInt(c.a))) short else @round(alpha * 1000) / 1000;
    return std.fmt.allocPrint(a, "rgba({d}, {d}, {d}, {s})", .{ c.r, c.g, c.b, try numberText(a, rounded) });
}

fn alignmentText(a: Allocator, property: *const grammar.Property, raw: []const u8) Error![]const u8 {
    if (eql(raw, "auto")) return property.initial.?;
    const text = try std.ascii.allocLowerString(a, try collapsed(a, raw));
    if (std.mem.eql(u8, text, "first baseline")) return "baseline";
    const at = if (std.mem.findScalarLast(u8, text, ' ')) |i| i + 1 else 0;
    const word = text[at..];
    const written = if (std.mem.eql(u8, word, "flex-start")) "flow-start" else if (std.mem.eql(u8, word, "flex-end")) "flow-end" else return text;
    return std.mem.concat(a, u8, &.{ text[0..at], written });
}

fn shadowText(a: Allocator, style: *const ComputedStyle, raw: []const u8, ctx: length_value.LengthContext, scheme: media_query.ColorScheme, lengths: usize) Error![]const u8 {
    if (eql(raw, "none")) return "none";
    var out: std.ArrayList(u8) = .empty;
    var rest = raw;
    while (true) {
        const comma = source_text.findTopLevelComma(rest);
        const toks = try grammar.splitValueTokens(a, if (comma) |c| rest[0..c] else rest);
        var color = usedColor(style, "color", scheme);
        var inset = false;
        var px: [4]f32 = @splat(0);
        var count: usize = 0;
        for (toks) |t| {
            if (eql(t, "inset")) {
                inset = true;
            } else if (length_value.parseLength(t)) |len| {
                if (count < lengths) px[count] = len.toPx(ctx);
                count += 1;
            } else if (color_mod.parseColorWithScheme(t, scheme)) |c| switch (c) {
                .rgba => |v| color = v,
                .transparent => color = .{ .r = 0, .g = 0, .b = 0, .a = 0 },
                .current_color => {},
            } else return "none";
        }
        if (count < 2) return "none";
        if (out.items.len > 0) try out.appendSlice(a, ", ");
        try out.appendSlice(a, try colorText(a, color));
        for (px[0..lengths]) |v| {
            try out.append(a, ' ');
            try out.appendSlice(a, try pxText(a, v));
        }
        if (inset) try out.appendSlice(a, " inset");
        rest = rest[(comma orelse break) + 1 ..];
    }
    return out.toOwnedSlice(a);
}
