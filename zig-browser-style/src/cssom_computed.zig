//! Computed style for the bounded fresh-target declaration profile. Layout
//! properties and contextual units without corresponding metrics are refused.
const std = @import("std");
const values = @import("cssom_values.zig");
const Tokens = @import("visual_values.zig").Tokens;
const Extra = @import("computed_extra.zig");
const GridResolved = @import("cssom_grid_resolved.zig");
const BorderEdges = @import("cssom_border_edges.zig");
const Color = @import("color_cssom.zig");
const Scheme = @import("color_scheme.zig");
const S = values.Serial;
const Fault = values.Fault;
const one = values.one;
const number = @import("font_length.zig").number;

const SafeArea = [4]u16;

fn atEnvStart(raw: []const u8, cursor: usize) bool {
    if (cursor != 0) {
        const preceding = raw[cursor - 1];
        if (std.ascii.isAlphanumeric(preceding) or preceding == '_' or preceding == '-' or preceding >= 0x80) return false;
    }
    return std.ascii.startsWithIgnoreCase(raw[cursor..], "env(");
}

/// The bounded computed environment path has only an explicitly supplied
/// four-sided safe-area snapshot. An indexed name cannot select a scalar;
/// absent names yield their fallback (or make the declaration invalid).
fn substituteEnvironment(raw: []const u8, safe_area: SafeArea, depth: usize) Fault!?S {
    if (depth > 4 or raw.len > values.max_input) return error.Unsupported;
    var out: S = .{};
    var cursor: usize = 0;
    while (cursor < raw.len) {
        if (atEnvStart(raw, cursor)) {
            const start = cursor + 4;
            cursor = start;
            var nested: usize = 0;
            var comma: ?usize = null;
            while (cursor < raw.len) : (cursor += 1) switch (raw[cursor]) {
                '(' => {
                    if (nested == 8) return error.Unsupported;
                    nested += 1;
                },
                ')' => {
                    if (nested == 0) break;
                    nested -= 1;
                },
                ',' => if (nested == 0 and comma == null) {
                    comma = cursor;
                },
                '"', '\'', '\\', '{', '}' => return error.Unsupported,
                else => {},
            };
            if (cursor == raw.len) return error.Invalid;
            const prefix = input(raw[start .. comma orelse cursor]);
            const parts = try pieces(prefix);
            const items = parts.slice();
            if (items.len > 5) return error.Unsupported;
            const name = items[0];
            for (name, 0..) |byte, i| {
                if (!(std.ascii.isAlphabetic(byte) or byte == '-' or byte == '_' or i > 0 and std.ascii.isDigit(byte))) return error.Unsupported;
            }
            for (items[1..]) |index| {
                if (index.len == 0) return error.Unsupported;
                for (index) |byte| if (!std.ascii.isDigit(byte)) return error.Unsupported;
            }
            const names = [_][]const u8{ "safe-area-inset-top", "safe-area-inset-right", "safe-area-inset-bottom", "safe-area-inset-left" };
            const px: ?u16 = if (items.len == 1) for (names, safe_area) |side, n| {
                // Environment names are custom identifiers, not CSS keywords.
                if (std.mem.eql(u8, side, name)) break n;
            } else null else null;
            if (px) |n| {
                try out.num(@floatFromInt(n));
                try out.add("px");
            } else if (comma) |delimiter| {
                const replaced = (try substituteEnvironment(input(raw[delimiter + 1 .. cursor]), safe_area, depth + 1)) orelse return null;
                try out.add(replaced.slice());
            } else return null;
            cursor += 1;
            continue;
        }
        if (raw[cursor] == '\\' or raw[cursor] == '"' or raw[cursor] == '\'' or
            std.mem.startsWith(u8, raw[cursor..], "/*")) return error.Unsupported;
        try out.add(raw[cursor..][0..1]);
        cursor += 1;
    }
    return out;
}

pub const Declaration = struct { selector: []const u8, property: []const u8, value: []const u8, @"inline": bool = false, important: bool = false };
pub const GridChildBox = struct {
    pub const Axis = struct {
        preferred: []const u8,
        minimum: []const u8 = "0px",
        maximum: []const u8 = "none",
    };
    // Source witness: one ordinary direct grid child with empty contents,
    // default auto-placement, and no inset, border, padding or margins.
    width: Axis,
    height: Axis,
};
pub const LogicalFlowWitness = struct {
    pub const Child = struct { width: ?[]const u8 = null, height: ?[]const u8 = null };
    // Ordinary same-writing-mode flow. If present, the direct child is
    // empty and has no framing, insets, margins or generated content.
    child: ?Child = null,
};
pub const Context = struct {
    viewport_width: u32 = 1280,
    viewport_height: u32 = 720,
    safe_area_css_px: ?SafeArea = null,
    target_tag: []const u8 = "div",
    target_sibling_index: ?u32 = null,
    target_sibling_count: ?u32 = null,
    /// DOM witness of no element children or non-whitespace text; the
    /// scoped setup also rejects generated content and other layout effects.
    target_empty_grid: bool = false,
    single_grid_child: ?GridChildBox = null,
    positioned_grid_children: []const GridResolved.PositionedChild = &.{},
    target_parent: []const u8 = "body",
    target_ancestry: []const []const u8 = &.{},
    /// A real direct HTML parent in the ordinary horizontal flow profile.
    /// No used dimensions are supplied; the parent CSS winner resolves below.
    logical_flow: ?LogicalFlowWitness = null,
    border_target_class: ?[]const u8 = null,
    ordinary_flow_parent_tag: ?enum { div, section, article, main } = null,
    setup: []const Declaration = &.{},
    inline_history: []const Extra.Inline = &.{},
    preferred_color_scheme: Scheme.Scheme = .light,
};
pub const Status = enum { valid, invalid, unsupported };
pub const Result = struct {
    status: Status,
    supported: bool = false,
    computed_property_exposed: bool = false,
    computed: S = .{},
    computed_roundtrip: S = .{},
};

const Mode = enum { identity, container_value, justification, text_justify, wrap, length, gap, indent, font_size, font_stretch, line_height, font_weight, factor, opacity, integer, color_scheme, decor_line, underline_position, font_style, list_style_type, time_list, clip_rect, scroll_spacing, extra };
const Property = struct { name: []const u8, initial: []const u8, inherited: bool = false, mode: Mode = .identity };
const properties = [_]Property{
    .{ .name = "overscroll-behavior", .initial = "auto" },
    .{ .name = "overscroll-behavior-x", .initial = "auto" },
    .{ .name = "overscroll-behavior-y", .initial = "auto" },
    .{ .name = "overscroll-behavior-inline", .initial = "auto" },
    .{ .name = "overscroll-behavior-block", .initial = "auto" },
    .{ .name = "clip", .initial = "auto", .mode = .clip_rect },
    .{ .name = "scroll-margin", .initial = "0px", .mode = .scroll_spacing },
    .{ .name = "scroll-margin-top", .initial = "0px", .mode = .scroll_spacing },
    .{ .name = "scroll-margin-right", .initial = "0px", .mode = .scroll_spacing },
    .{ .name = "scroll-margin-bottom", .initial = "0px", .mode = .scroll_spacing },
    .{ .name = "scroll-margin-left", .initial = "0px", .mode = .scroll_spacing },
    .{ .name = "scroll-padding", .initial = "auto", .mode = .scroll_spacing },
    .{ .name = "scroll-padding-top", .initial = "auto", .mode = .scroll_spacing },
    .{ .name = "scroll-padding-right", .initial = "auto", .mode = .scroll_spacing },
    .{ .name = "scroll-padding-bottom", .initial = "auto", .mode = .scroll_spacing },
    .{ .name = "scroll-padding-left", .initial = "auto", .mode = .scroll_spacing },
    .{ .name = "isolation", .initial = "auto" },
    .{ .name = "visibility", .initial = "visible", .inherited = true },
    .{ .name = "animation-fill-mode", .initial = "none" },
    .{ .name = "animation-play-state", .initial = "running" },
    .{ .name = "grid-gap", .initial = "normal", .mode = .gap },
    .{ .name = "grid-column-gap", .initial = "normal", .mode = .length },
    .{ .name = "grid-row-gap", .initial = "normal", .mode = .length },
    .{ .name = "column-gap", .initial = "normal", .mode = .length },
    .{ .name = "row-gap", .initial = "normal", .mode = .length },
    .{ .name = "gap", .initial = "normal", .mode = .gap },
    .{ .name = "justify-content", .initial = "normal", .mode = .justification },
    .{ .name = "flex-basis", .initial = "auto", .mode = .length },
    .{ .name = "flex-direction", .initial = "row" },
    .{ .name = "flex-flow", .initial = "row nowrap" },
    .{ .name = "flex-wrap", .initial = "nowrap", .mode = .wrap },
    .{ .name = "flex-grow", .initial = "0", .mode = .factor },
    .{ .name = "flex-shrink", .initial = "1", .mode = .factor },
    .{ .name = "font-style", .initial = "normal", .inherited = true, .mode = .font_style },
    .{ .name = "font-size", .initial = "16px", .inherited = true, .mode = .font_size },
    .{ .name = "line-height", .initial = "normal", .inherited = true, .mode = .line_height },
    .{ .name = "font-stretch", .initial = "100%", .inherited = true, .mode = .font_stretch },
    .{ .name = "font-weight", .initial = "400", .inherited = true, .mode = .font_weight },
    .{ .name = "font-kerning", .initial = "auto", .inherited = true },
    .{ .name = "font-optical-sizing", .initial = "auto", .inherited = true },
    .{ .name = "font-variant-caps", .initial = "normal", .inherited = true },
    .{ .name = "font-variant-east-asian", .initial = "normal", .inherited = true },
    .{ .name = "font-variant-ligatures", .initial = "normal", .inherited = true },
    .{ .name = "font-variant-numeric", .initial = "normal", .inherited = true },
    .{ .name = "font-variant-position", .initial = "normal", .inherited = true },
    .{ .name = "forced-color-adjust", .initial = "auto", .inherited = true },
    .{ .name = "color-scheme", .initial = "normal", .inherited = true, .mode = .color_scheme },
    .{ .name = "list-style-type", .initial = "disc", .inherited = true, .mode = .list_style_type },
    .{ .name = "list-style-position", .initial = "outside", .inherited = true },
    .{ .name = "position", .initial = "static" },
    .{ .name = "z-index", .initial = "auto", .mode = .integer },
    .{ .name = "order", .initial = "0", .mode = .integer },
    .{ .name = "box-sizing", .initial = "content-box" },
    .{ .name = "border-collapse", .initial = "separate", .inherited = true },
    .{ .name = "caption-side", .initial = "top", .inherited = true },
    .{ .name = "empty-cells", .initial = "show", .inherited = true },
    .{ .name = "table-layout", .initial = "auto" },
    .{ .name = "text-decoration-line", .initial = "none", .mode = .decor_line },
    .{ .name = "text-decoration-skip-ink", .initial = "auto", .inherited = true },
    .{ .name = "text-decoration-style", .initial = "solid" },
    .{ .name = "text-decoration-thickness", .initial = "auto", .mode = .length },
    .{ .name = "text-underline-offset", .initial = "auto", .inherited = true, .mode = .length },
    .{ .name = "text-underline-position", .initial = "auto", .inherited = true, .mode = .underline_position },
    .{ .name = "hyphens", .initial = "manual", .inherited = true },
    .{ .name = "line-break", .initial = "auto", .inherited = true },
    .{ .name = "overflow-wrap", .initial = "normal", .inherited = true },
    .{ .name = "text-indent", .initial = "0px", .inherited = true, .mode = .indent },
    .{ .name = "text-justify", .initial = "auto", .inherited = true, .mode = .text_justify },
    .{ .name = "text-wrap", .initial = "wrap", .inherited = true },
    .{ .name = "text-wrap-mode", .initial = "wrap", .inherited = true },
    .{ .name = "text-wrap-style", .initial = "auto", .inherited = true },
    .{ .name = "white-space-collapse", .initial = "collapse", .inherited = true },
    .{ .name = "white-space", .initial = "normal", .inherited = true },
    .{ .name = "word-break", .initial = "normal", .inherited = true },
    .{ .name = "backface-visibility", .initial = "visible" },
    .{ .name = "user-select", .initial = "auto" },
    .{ .name = "direction", .initial = "ltr", .inherited = true },
    .{ .name = "writing-mode", .initial = "horizontal-tb", .inherited = true },
    .{ .name = "scroll-behavior", .initial = "auto" },
    .{ .name = "opacity", .initial = "1", .mode = .opacity },
    .{ .name = "background-blend-mode", .initial = "normal" },
    .{ .name = "mix-blend-mode", .initial = "normal" },
    .{ .name = "animation-delay", .initial = "0s", .mode = .time_list },
    .{ .name = "animation-duration", .initial = "auto", .mode = .time_list },
    .{ .name = "animation-direction", .initial = "normal" },
    .{ .name = "animation-composition", .initial = "replace" },
    .{ .name = "animation-iteration-count", .initial = "1", .mode = .extra },
    .{ .name = "-webkit-line-clamp", .initial = "none", .mode = .extra },
    .{ .name = "text-overflow", .initial = "clip" },
    .{ .name = "transition-duration", .initial = "0s", .mode = .time_list },
    .{ .name = "transition-delay", .initial = "0s", .mode = .time_list },
    .{ .name = "transition-behavior", .initial = "normal" },
    .{ .name = "scroll-snap-type", .initial = "none" },
    .{ .name = "scroll-snap-stop", .initial = "normal" },
    .{ .name = "scroll-snap-align", .initial = "none" },
    .{ .name = "box-decoration-break", .initial = "slice" },
    .{ .name = "clear", .initial = "none" },
    .{ .name = "field-sizing", .initial = "fixed" },
    .{ .name = "float", .initial = "none" },
    .{ .name = "font-variant-emoji", .initial = "normal", .inherited = true },
    .{ .name = "letter-spacing", .initial = "normal", .inherited = true, .mode = .length },
    .{ .name = "outline-style", .initial = "none" },
    .{ .name = "overflow-anchor", .initial = "auto" },
    .{ .name = "reading-flow", .initial = "normal" },
    .{ .name = "text-orientation", .initial = "mixed", .inherited = true },
    .{ .name = "word-spacing", .initial = "normal", .inherited = true, .mode = .length },
    .{ .name = "clip-rule", .initial = "nonzero", .inherited = true },
    .{ .name = "column-fill", .initial = "balance" },
    .{ .name = "column-rule-style", .initial = "none" },
    .{ .name = "column-span", .initial = "none" },
    .{ .name = "image-orientation", .initial = "from-image", .inherited = true },
    .{ .name = "image-rendering", .initial = "auto", .inherited = true },
    .{ .name = "interpolate-size", .initial = "numeric-only", .inherited = true },
    .{ .name = "mask-type", .initial = "luminance" },
    .{ .name = "overlay", .initial = "none" },
    .{ .name = "scroll-marker-group", .initial = "none" },
    .{ .name = "text-box-trim", .initial = "none", .inherited = true },
    .{ .name = "unicode-bidi", .initial = "normal" },
};
fn same(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
fn word(raw: []const u8, list: []const u8) ?[]const u8 {
    var it = std.mem.tokenizeScalar(u8, list, ' ');
    while (it.next()) |w| if (same(w, raw)) return w;
    return null;
}
fn property(name: []const u8) ?Property {
    if (values.containerInitial(name)) |initial| return .{ .name = name, .initial = initial, .mode = .container_value };
    if (same(name, "border-shape")) return .{ .name = name, .initial = "none", .mode = .extra };
    if (values.cornerShapeArity(name) != null) return .{ .name = name, .initial = "superellipse(1)", .mode = .extra };
    if (values.gapRuleInitial(name)) |initial| return .{ .name = name, .initial = initial, .mode = .extra };
    // Explicit extra mappings supersede older incomplete identity spellings
    // (for example normal word spacing resolves to 0px).
    if (Extra.descriptor(name)) |p| return .{ .name = name, .initial = p.initial, .inherited = p.inherited, .mode = .extra };
    for (properties) |p| if (same(p.name, name)) return p;
    return null;
}
fn input(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, " \r\t\n\x0c");
}

const Pieces = struct {
    tokens: [16][]const u8 = undefined,
    size: usize = 0,
    fn slice(p: *const Pieces) []const []const u8 {
        return p.tokens[0..p.size];
    }
};
fn pieces(raw: []const u8) Fault!Pieces {
    var tokenizer: Tokens = .{ .raw = raw };
    var out: Pieces = .{};
    while (tokenizer.next() catch return error.Unsupported) |piece| {
        if (out.size == out.tokens.len) return error.Unsupported;
        out.tokens[out.size] = piece;
        out.size += 1;
    }
    if (out.size == 0) return error.Invalid;
    return out;
}
fn lookupWide(raw: []const u8) ?[]const u8 {
    return word(raw, "initial inherit unset revert revert-layer");
}
fn wide(raw: []const u8, p: Property, parent: S) Fault!?S {
    const w = lookupWide(raw) orelse return null;
    if (same(w, "inherit") or (p.inherited and !same(w, "initial"))) return parent;
    return try one(p.initial);
}
fn appendPart(out: *S, part: []const u8) Fault!void {
    if (out.len != 0) try out.add(" ");
    try out.add(part);
}
const Additional = struct { name: []const u8, lexicon: []const u8 };
const additional_keywords = [_]Additional{
    .{ .name = "caption-side", .lexicon = "top bottom" },
    .{ .name = "text-decoration-style", .lexicon = "solid double dotted dashed wavy" },
    .{ .name = "text-decoration-skip-ink", .lexicon = "auto none all" },
    .{ .name = "white-space", .lexicon = "normal pre nowrap pre-wrap pre-line break-spaces" },
    .{ .name = "clip-rule", .lexicon = "nonzero evenodd" },
    .{ .name = "column-fill", .lexicon = "auto balance balance-all" },
    .{ .name = "column-rule-style", .lexicon = "none hidden dotted dashed solid double groove ridge inset outset" },
    .{ .name = "column-span", .lexicon = "none all" },
    .{ .name = "image-orientation", .lexicon = "none from-image" },
    .{ .name = "image-rendering", .lexicon = "auto smooth high-quality crisp-edges pixelated" },
    .{ .name = "interpolate-size", .lexicon = "numeric-only allow-keywords" },
    .{ .name = "mask-type", .lexicon = "luminance alpha" },
    .{ .name = "overlay", .lexicon = "none auto" },
    .{ .name = "scroll-marker-group", .lexicon = "none before after" },
    .{ .name = "text-box-trim", .lexicon = "none trim-start trim-end trim-both" },
    .{ .name = "unicode-bidi", .lexicon = "normal embed isolate bidi-override isolate-override plaintext" },
};
fn canonical(p: Property, raw: []const u8) Fault!S {
    for (additional_keywords) |entry| if (same(entry.name, p.name)) {
        if (word(raw, entry.lexicon)) |key| return one(key);
        // This lane does not classify newer grammar or context-dependent aliases.
        return error.Unsupported;
    };
    return switch (values.specified(p.name, raw)) {
        .valid => |s| s,
        .invalid => error.Invalid,
        .unsupported => error.Unsupported,
    };
}
fn alignment(p: Property, raw: []const u8) Fault!S {
    const first = try pieces(raw);
    const t = first.slice();
    if (t.len > 2) return error.Invalid;
    const last = t[t.len - 1];
    const alias: ?[]const u8 = if (word(last, "flex-start flow-start") != null) "flow-start" else if (word(last, "flex-end flow-end") != null) "flow-end" else null;
    if (alias) |a| {
        var out: S = .{};
        if (t.len == 2) try out.add(word(t[0], "safe unsafe") orelse return error.Invalid);
        try appendPart(&out, a);
        return out;
    }
    return canonical(p, raw);
}
fn wrap(raw: []const u8) Fault!S {
    const list = try pieces(raw);
    const t = list.slice();
    if (t.len == 1) return one(word(t[0], "nowrap wrap wrap-reverse balance") orelse return error.Invalid);
    if (t.len != 2) return error.Invalid;
    const dir = if (same(t[0], "balance")) t[1] else if (same(t[1], "balance")) t[0] else return error.Invalid;
    return one(if (same(dir, "wrap")) "balance" else if (same(dir, "wrap-reverse")) "wrap-reverse balance" else return error.Invalid);
}
fn decor(raw: []const u8, mode: Mode) Fault!S {
    const list = try pieces(raw);
    const t = list.slice();
    if (t.len == 1) if (word(t[0], if (mode == .decor_line) "none spelling-error grammar-error" else "auto")) |keyword| return one(keyword);
    const order: []const []const u8 = if (mode == .decor_line) &.{ "underline", "overline", "line-through", "blink" } else &.{ "under", "from-font", "left", "right" };
    var mask: u8 = 0;
    for (t) |token| {
        for (order, 0..) |key, i| {
            if (same(token, key)) {
                const bit: u8 = @as(u8, 1) << @intCast(i);
                if (mask & bit != 0) return error.Invalid;
                mask |= bit;
                break;
            }
        } else return error.Invalid;
    }
    if (mode == .underline_position and (mask & 3 == 3 or mask & 12 == 12)) return error.Invalid;
    var out: S = .{};
    for (order, 0..) |key, i| if (mask & (@as(u8, 1) << @intCast(i)) != 0) {
        try appendPart(&out, key);
    };
    return out;
}
fn scheme(raw: []const u8) Fault!S {
    const s = Scheme.parse(raw) catch |err| return if (err == error.InvalidSyntax) error.Invalid else error.Unsupported;
    if (s.normal) return one("normal");
    var serialized: S = .{};
    for (s.list()) |item| try appendPart(&serialized, switch (item) {
        .known => |k| @tagName(k),
        .custom => |name| name,
    });
    if (s.only) try appendPart(&serialized, "only");
    return serialized;
}

fn contains(raw: []const u8, token: []const u8) bool {
    if (raw.len < token.len) return false;
    for (0..raw.len - token.len + 1) |i| if (same(raw[i..][0..token.len], token)) return true;
    return false;
}

fn ordinary(p: Property, raw: []const u8, ctx: values.LengthContext) Fault!S {
    if (raw.len > values.max_input or (p.mode != .extra and p.mode != .container_value and std.mem.indexOfScalar(u8, raw, '\\') != null) or contains(raw, "var(") or contains(raw, "env(")) return error.Unsupported;
    return switch (p.mode) {
        .time_list => values.timeValueWithContext(raw, p.name, ctx),
        .container_value => values.containerValue(p.name, raw),
        .clip_rect => values.computeClipRect(raw, ctx),
        .scroll_spacing => values.computedScrollSpacing(p.name, raw, ctx),
        .extra => if (same(p.name, "border-shape")) values.borderShapeValue(raw, ctx) else if (values.cornerShapeArity(p.name) != null) values.cornerShapeValue(p.name, raw, ctx) else if (values.gapRuleInitial(p.name) != null) values.gapRuleValue(p.name, raw, ctx) else Extra.compute(p.name, raw, ctx, null),
        .identity => canonical(p, raw),
        .justification => alignment(p, raw),
        .wrap => wrap(raw),
        .font_style => fontStyle(raw, ctx),
        .list_style_type => values.markerTypeValue(raw),
        .text_justify => if (same(raw, "distribute")) one("inter-character") else canonical(p, raw),
        .color_scheme => scheme(raw),
        .decor_line, .underline_position => decor(raw, p.mode),
        .length => blk: {
            const keywords = if (same(p.name, "flex-basis")) "auto content fit-content min-content max-content" else if (same(p.name, "text-decoration-thickness")) "auto from-font" else if (same(p.name, "text-underline-offset")) "auto" else "normal";
            if (word(raw, keywords)) |w| break :blk one(w);
            break :blk values.resolveLength(raw, ctx, !same(p.name, "text-underline-offset") and !same(p.name, "letter-spacing") and !same(p.name, "word-spacing") and !same(p.name, "text-decoration-thickness"), null);
        },
        .font_size => fontSize(raw, ctx),
        .line_height => values.computedLineHeight(raw, ctx),
        .font_stretch => values.fontStretchValue(raw, ctx),
        .gap, .indent => blk: {
            const syntax = try canonical(p, raw);
            const list = try pieces(syntax.slice());
            var out: S = .{};
            var previous: S = .{};
            for (list.slice(), 0..) |part, i| {
                const next = if (word(part, "normal hanging each-line")) |w| try one(w) else try values.resolveLength(part, ctx, p.mode == .gap, null);
                if (p.mode == .gap and i == 1 and same(previous.slice(), next.slice())) break;
                try appendPart(&out, next.slice());
                previous = next;
            }
            break :blk out;
        },
        .font_weight, .factor, .integer, .opacity => blk: {
            if (p.mode == .integer and same(raw, "auto") and same(p.name, "z-index")) break :blk one("auto");
            const numeric_value = if (p.mode == .opacity) try values.alphaNumeric(raw, 0) else if (p.mode == .font_weight and same(raw, "normal")) 400 else if (p.mode == .font_weight and same(raw, "bold")) 700 else try values.numeric(raw, ctx);
            const n = if (std.math.isNan(numeric_value)) 0 else numeric_value;
            if (p.mode == .font_weight and !math(raw) and (same(raw, "bolder") or same(raw, "lighter"))) return error.Unsupported;
            if (p.mode == .factor and n < 0 and !math(raw)) return error.Invalid;
            if (p.mode == .font_weight and (n < 1 or n > 1000) and !math(raw)) return error.Invalid;
            if (p.mode == .integer and !math(raw) and (std.mem.indexOfAny(u8, raw, ".eE") != null or @trunc(n) != n)) return error.Invalid;
            var out: S = .{};
            try out.num(switch (p.mode) {
                .opacity => std.math.clamp(n, 0, 1),
                .font_weight => std.math.clamp(n, 1, 1000),
                .factor => @max(0, n),
                .integer => std.math.clamp(@floor(n + 0.5), -2147483648, 2147483647),
                else => unreachable,
            });
            break :blk out;
        },
    };
}
fn math(raw: []const u8) bool {
    return values.startsNumericMath(raw);
}

fn fontSize(raw: []const u8, ctx: values.LengthContext) Fault!S {
    const keywords = [_]struct { key: []const u8, size: u8 }{ .{ .key = "xx-small", .size = 9 }, .{ .key = "x-small", .size = 10 }, .{ .key = "small", .size = 13 }, .{ .key = "medium", .size = 16 }, .{ .key = "large", .size = 18 }, .{ .key = "x-large", .size = 24 }, .{ .key = "xx-large", .size = 32 }, .{ .key = "xxx-large", .size = 48 } };
    for (keywords) |k| if (same(raw, k.key)) {
        var out: S = .{};
        try out.num(@floatFromInt(k.size));
        try out.add("px");
        return out;
    };
    if (word(raw, "smaller larger math") != null) return error.Unsupported;
    return values.resolveLength(raw, ctx, true, ctx.em);
}

const Path = struct {
    names: [10][]const u8 = undefined,
    count: usize,
    fn nodeFor(path: Path, selector: []const u8) ?usize {
        if (same(selector, "html") or same(selector, ":root")) return 0;
        if (same(selector, "body")) return 1;
        if (selector.len < 2 or selector[0] != '#') return null;
        for (path.names[2..path.count], 2..) |name, i| if (std.mem.eql(u8, selector[1..], name)) return i;
        return null;
    }
};
fn matchRank(selector: []const u8, inline_style: bool) u8 {
    if (inline_style) return 3;
    if (selector[0] == '#' or selector[0] == ':') return 2;
    return 1;
}
fn makePath(ctx: Context) Fault!Path {
    if (ctx.viewport_width == 0 or ctx.viewport_height == 0 or ctx.viewport_width > 16384 or ctx.viewport_height > 16384) return error.Unsupported;
    if (ctx.inline_history.len > 100 or ctx.setup.len > 32 or ctx.target_ancestry.len > 7 or word(ctx.target_tag, "div span") == null) return error.Unsupported;
    var path: Path = .{ .count = ctx.target_ancestry.len + 3 };
    path.names[0] = "html";
    path.names[1] = "body";
    for (ctx.target_ancestry, 2..) |name, i| {
        if (name.len == 0 or name.len > 48 or word(name, "html body target") != null) return error.Unsupported;
        for (name) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-') return error.Unsupported;
        for (path.names[2..i]) |previous| if (std.mem.eql(u8, previous, name)) return error.Unsupported;
        path.names[i] = name;
    }
    if (!std.mem.eql(u8, ctx.target_parent, path.names[path.count - 2])) return error.Unsupported;
    path.names[path.count - 1] = "target";
    return path;
}
fn winning(ctx: Context, path: Path, node: usize, name: []const u8, direct: ?[]const u8) ?[]const u8 {
    if (direct != null and node + 1 == path.count) return direct;
    var rank: u8 = 0;
    var won: ?[]const u8 = null;
    for (ctx.setup) |d| {
        if (!same(d.property, name) or path.nodeFor(d.selector) != node) continue;
        const this_rank = matchRank(d.selector, d.@"inline");
        if (this_rank >= rank) {
            rank = this_rank;
            won = d.value;
        }
    }
    return won;
}
fn cascadeValue(p: Property, raw: ?[]const u8, parent: S, ctx: values.LengthContext) Fault!S {
    const declaration = input(raw orelse {
        if (p.inherited) return parent;
        return (try values.gapRuleComputedInitial(p.name, ctx)) orelse one(p.initial);
    });
    if (Extra.borderColorShorthand(p.name)) {
        if (try wide(declaration, p, parent)) |result| return result;
        return Extra.borderColorValue(p.name, declaration, ctx, false);
    }
    if (values.gapNeedsColor(p.name)) {
        if (lookupWide(declaration)) |keyword| {
            if (same(keyword, "inherit")) return parent;
            return (try values.gapRuleComputedInitial(p.name, ctx)).?;
        }
    }
    if (try wide(declaration, p, parent)) |result| return result;
    return ordinary(p, declaration, ctx);
}
fn isAbsolute(value: []const u8) bool {
    return word(input(value), "absolute fixed") != null;
}
/// Bounded box measurement for the simple profile only: a selected block
/// containing block with definite content width and zero framing. Measuring
/// against these source-backed constraints avoids inventing a viewport/parent
/// width and handles a positioned descendant skipping static ancestors.
fn containingInline(ctx: Context, path: Path, lengths: values.LengthContext) Fault!?f64 {
    const target = path.count - 1;
    const target_position = winning(ctx, path, target, "position", null) orelse "static";
    if (!isAbsolute(target_position)) {
        if (ctx.ordinary_flow_parent_tag == null) return null;
        if (target < 3 or !same(target_position, "static") or !same(ctx.target_tag, "div"))
            return error.Unsupported;
        const parent = target - 1;
        // Setup admits only ordinary style declarations in this scope.
        // Reuse the width winner; never borrow measured dimensions or
        // resolve a percentage against the target's own width.
        if (winning(ctx, path, parent, "will-change", null)) |hint|
            if (!same(input(hint), "auto")) return error.Unsupported;
        if (winning(ctx, path, parent, "position", null)) |position|
            if (word(input(position), "static relative") == null) return error.Unsupported;
        const width = winning(ctx, path, parent, "width", null) orelse return error.Unsupported;
        return explicitPx(width) orelse return error.Unsupported;
    }
    var index = target;
    while (index > 1) {
        index -= 1;
        const hint = winning(ctx, path, index, "will-change", null) orelse "auto";
        const position = winning(ctx, path, index, "position", null) orelse "static";
        if (!same(hint, "auto") and !same(hint, "transform")) return error.Unsupported;
        const positioned = word(position, "relative absolute fixed sticky") != null;
        if (word(position, "relative absolute fixed sticky static") == null) return error.Unsupported;
        if (!same(hint, "transform") and (!positioned or same(target_position, "fixed"))) continue;
        const width = winning(ctx, path, index, "width", null) orelse return error.Unsupported;
        // Parent-relative units need its actual font, not the tested target's.
        // This tranche handles only explicitly definite pixel dimensions.
        if (width.len < 3 or !same(width[width.len - 2 ..], "px")) return error.Unsupported;
        const px = number(width[0 .. width.len - 2]) orelse return error.Unsupported;
        if (px < 0 or px > 1e7) return error.Unsupported;
        _ = lengths;
        return px;
    }
    return null;
}
fn explicitPx(raw: []const u8) ?f64 {
    const x = input(raw);
    if (x.len <= 2 or !same(x[x.len - 2 ..], "px")) return null;
    const n = number(x[0 .. x.len - 2]) orelse return null;
    return if (n >= 0 and n < 1e7) n else null;
}
fn measuredGridAxis(source: GridChildBox.Axis) Fault!u32 {
    const preferred = explicitPx(source.preferred) orelse return error.Unsupported;
    const minimum = explicitPx(source.minimum) orelse return error.Unsupported;
    const upper = if (same(input(source.maximum), "none")) null else explicitPx(source.maximum) orelse return error.Unsupported;
    return GridResolved.basis64(@max(minimum, if (upper) |max| @min(preferred, max) else preferred));
}
fn isShadowName(name: []const u8) bool {
    return word(name, "box-shadow text-shadow") != null;
}

fn computedCore(prop: Property, raw: []const u8, ctx: Context) Fault!S {
    const path = try makePath(ctx);
    const transform = values.isTransformList(prop.name) or values.isTransformOrigin(prop.name);
    const active_filter = values.isFilterProperty(prop.name);
    const active_shadow = isShadowName(prop.name);
    const active_emphasis = same(prop.name, "text-emphasis");
    const active_border_color = Extra.borderColorShorthand(prop.name);
    const template_tracks = Extra.isGridTemplateTrack(prop.name);
    const physical_inset = word(prop.name, "top right bottom left") != null;
    const contextual_timing = prop.mode == .time_list or same(prop.name, "animation-iteration-count");
    // These evaluators share finite typed math and can resolve cqw
    // against a witnessed, definite content width on an eligible ancestor.
    const query_basis = prop.mode == .font_stretch or prop.mode == .line_height or active_filter or transform or contextual_timing or values.gridPlacementName(prop.name) or word(prop.name, "perspective -webkit-perspective border-image-outset border-image-slice border-image-width " ++
        "counter-increment counter-reset counter-set font-feature-settings font-variation-settings zoom tab-size flex " ++
        "transition-timing-function animation-timing-function") != null;
    // Each helper leaves a target inline declaration behind. An admitted family
    // may ignore unrelated sides only when its own setter fully overwrites the
    // queried components and there is no dependency on the previous sides.
    if (ctx.inline_history.len > 0) {
        const group = Extra.stateGroup(prop.name) orelse return error.Unsupported;
        for (ctx.inline_history) |d| {
            if (Extra.stateGroup(d.property) != group or d.value.len > values.max_input) return error.Unsupported;
        }
        if (group == .overflow and !same(prop.name, "overflow")) {
            if (ctx.setup.len != 0 or lookupWide(input(raw)) != null) return error.Unsupported;
            return Extra.overflowValue(prop.name, input(raw), try Extra.incomingOverflow(prop.name, ctx.inline_history));
        }
    }

    for (ctx.setup) |d| {
        if (path.nodeFor(d.selector) == null or d.value.len > values.max_input) return error.Unsupported;
        // Inherited transforms/origins may require recomputing percentages
        // against the child; a parent resolved matrix is not that value.
        if (transform and (values.isTransformList(d.property) or values.isTransformOrigin(d.property)) and path.nodeFor(d.selector).? + 1 < path.count) return error.Unsupported;
        if (!same(d.property, prop.name) and !same(d.property, "font-size") and !same(d.property, "color") and !same(d.property, "color-scheme")) {
            // Outline thickness and offset are distinct from the border
            // box, and neither computed value depends on outline-style.
            // A shorthand outline can write the queried width, so it is
            // deliberately not admitted as independent setup.
            if (word(prop.name, "outline-width outline-offset") != null and
                word(d.property, "outline-style border-top-style border-right-style border-bottom-style border-left-style " ++
                    "border-top-width border-right-width border-bottom-width border-left-width") != null) continue;
            if (word(prop.name, "rule-width row-rule-width column-rule-width") != null and
                word(d.property, "row-rule-style column-rule-style") != null and path.nodeFor(d.selector).? + 1 == path.count and
                word(d.value, "solid dotted dashed double groove ridge inset outset") != null) continue;
            // A non-grid's serialized computed tracks do not use its
            // rectangular size or the opposite track declaration.
            if (template_tracks and (Extra.isGridTemplateTrack(d.property) or
                (path.nodeFor(d.selector).? + 1 == path.count and
                    word(d.property, "display width height min-width min-height max-width max-height") != null))) continue;
            if (same(d.property, "writing-mode") and (same(d.value, "horizontal-tb") or
                ((active_emphasis or same(prop.name, "text-emphasis-style")) and word(d.value, "vertical-lr vertical-rl") != null))) continue;
            if (same(d.property, "direction") and same(d.value, "ltr")) continue;
            // text-fit serialization preserves percentages and never uses the
            // line-height to derive a length; these witnesses are safe here.
            if (same(prop.name, "content") and same(d.property, "display") and same(input(d.value), "none") and path.nodeFor(d.selector).? + 1 == path.count) continue;
            if (same(prop.name, "text-fit") and same(d.property, "line-height") and
                (same(d.value, "normal") or (number(d.value) orelse -1) >= 0)) continue;
            if (query_basis and path.nodeFor(d.selector).? + 1 < path.count and
                (same(d.property, "width") or same(d.property, "container-type"))) continue;
            if (transform and word(d.property, "width height") != null) continue;
            if (Extra.needsContainingInline(prop.name) and word(d.property, "width will-change position") != null) continue;
            // CSSOM on static elements exposes the computed value. Do not
            // invent a used offset for any positioning scheme in this lane.
            if (physical_inset and same(d.property, "position") and same(input(d.value), "static")) continue;
            if (same(prop.name, "z-index") and same(d.property, "position") and word(d.value, "static relative absolute fixed sticky") != null) continue;
            return error.Unsupported;
        }
    }
    var grid_axis: ?u32 = null;
    var grid_child_extent: ?u32 = null;
    var grid_other_axis: ?u32 = null;
    if (template_tracks) {
        const target = path.count - 1;
        if (winning(ctx, path, target, "display", null)) |decl| {
            const terminal = input(decl);
            if (word(terminal, "grid inline-grid") != null) {
                if (@as(u8, @intFromBool(ctx.target_empty_grid)) + @intFromBool(ctx.single_grid_child != null) +
                    @intFromBool(ctx.positioned_grid_children.len != 0) != 1 or !same(ctx.target_tag, "div"))
                    return error.Unsupported;
                const columns = same(prop.name, "grid-template-columns");
                const axis = if (columns) "width" else "height";
                const min_axis = if (columns) "min-width" else "min-height";
                const max_axis = if (columns) "max-width" else "max-height";
                grid_axis = try measuredGridAxis(.{
                    .preferred = winning(ctx, path, target, axis, null) orelse return error.Unsupported,
                    .minimum = winning(ctx, path, target, min_axis, null) orelse "0px",
                    .maximum = winning(ctx, path, target, max_axis, null) orelse "none",
                });
                if (ctx.positioned_grid_children.len != 0) {
                    const other = if (columns) "height" else "width";
                    const other_min = if (columns) "min-height" else "min-width";
                    const other_max = if (columns) "max-height" else "max-width";
                    if (winning(ctx, path, target, other, null)) |preferred| grid_other_axis = try measuredGridAxis(.{
                        .preferred = preferred,
                        .minimum = winning(ctx, path, target, other_min, null) orelse "0px",
                        .maximum = winning(ctx, path, target, other_max, null) orelse "none",
                    });
                }
                if (ctx.single_grid_child) |child|
                    grid_child_extent = try measuredGridAxis(if (columns) child.width else child.height);
            } else if (word(terminal, "block inline inline-block flow-root none contents") == null) return error.Unsupported;
        }
    }
    const font = property("font-size").?;
    var parent_style = try one(prop.initial);
    var parent_font = try one(font.initial);
    var root_font: f64 = 16;
    var vertical_writing = false;
    var current_color = try one("rgb(0, 0, 0)");
    const scheme_prop = property("color-scheme").?;
    var inherited_scheme = try one(scheme_prop.initial);
    var query_container_width: ?f64 = null;
    for (0..path.count) |node| {
        const px = parent_font.slice();
        const em = number(px[0 .. px.len - 2]) orelse return error.Unsupported;
        var lengths: values.LengthContext = .{ .em = em, .rem = root_font, .viewport_width = @floatFromInt(ctx.viewport_width), .viewport_height = @floatFromInt(ctx.viewport_height) };
        if (active_emphasis or same(prop.name, "text-emphasis-style")) {
            if (winning(ctx, path, node, "writing-mode", null)) |wm| vertical_writing = !same(wm, "horizontal-tb");
            lengths.vertical_writing = vertical_writing;
        }
        if (node + 1 == path.count) {
            lengths.sibling_index = ctx.target_sibling_index;
            lengths.sibling_count = ctx.target_sibling_count;
        }
        const font_raw = winning(ctx, path, node, "font-size", if (prop.mode == .font_size) raw else null);
        const node_font = cascadeValue(font, font_raw, parent_font, lengths) catch |err| return if (prop.mode == .font_size and node + 1 == path.count) err else error.Unsupported;
        const size = node_font.slice();
        lengths.em = number(size[0 .. size.len - 2]) orelse return error.Unsupported;
        if (node == 0) {
            root_font = lengths.em;
            lengths.rem = root_font;
        }
        if (active_filter or active_shadow or active_emphasis or active_border_color or same(prop.name, "text-decoration") or values.gapNeedsColor(prop.name)) {
            inherited_scheme = try cascadeValue(scheme_prop, winning(ctx, path, node, "color-scheme", null), inherited_scheme, lengths);
            const scheme_value = Scheme.parse(inherited_scheme.slice()) catch return error.Unsupported;
            const active_scheme = Scheme.choose(&scheme_value, .{ .preferred = ctx.preferred_color_scheme }).scheme;
            if (node == 0) current_color = try concreteColor("CanvasText", null, lengths.em, active_scheme);
            lengths.filter_color_scheme = active_scheme;
            if (winning(ctx, path, node, "color", null)) |decl| {
                const value = input(decl);
                if (lookupWide(value)) |kw| {
                    if (same(kw, "initial")) current_color = try concreteColor("CanvasText", null, lengths.em, active_scheme);
                } else current_color = try concreteColor(value, current_color.slice(), lengths.em, active_scheme);
            }
            lengths.current_color = current_color.slice();
        }
        if (transform) {
            if (winning(ctx, path, node, "width", null)) |raw_width| lengths.transform_width = explicitPx(raw_width);
            if (winning(ctx, path, node, "height", null)) |raw_height| lengths.transform_height = explicitPx(raw_height);
        }
        if (query_basis) {
            lengths.container_width = query_container_width;
            // Only eligible horizontal query containers with positive,
            // definite pixel content widths are measured in this profile.
            // An unsupported closer eligible box shadows a farther box.
            if (winning(ctx, path, node, "container-type", null)) |container_type| {
                if (word(input(container_type), "inline-size size") != null) {
                    query_container_width = if (winning(ctx, path, node, "width", null)) |width| explicitPx(width) else null;
                } else if (!same(input(container_type), "normal")) return error.Unsupported;
            }
        }
        const chosen = winning(ctx, path, node, prop.name, raw);
        if (node + 1 == path.count and Extra.needsContainingInline(prop.name) and lookupWide(input(raw)) == null) {
            const basis = try containingInline(ctx, path, lengths);
            return Extra.compute(prop.name, input(raw), lengths, basis);
        }
        parent_style = if (prop.mode == .font_size) node_font else cascadeValue(prop, chosen, parent_style, lengths) catch |err| return if (node + 1 == path.count) err else error.Unsupported;
        if (prop.mode == .line_height and node + 1 == path.count) {
            if (number(parent_style.slice())) |multiplier| {
                var resolved: S = .{};
                try resolved.num(multiplier * lengths.em);
                try resolved.add("px");
                return resolved;
            }
        }
        if (node + 1 == path.count) if (grid_axis) |available| {
            if (ctx.positioned_grid_children.len != 0) {
                const columns = same(prop.name, "grid-template-columns");
                const other = property(if (columns) "grid-template-rows" else "grid-template-columns").?;
                var incoming = winning(ctx, path, node, other.name, null);
                for (ctx.inline_history) |decl| {
                    if (same(decl.property, other.name)) incoming = decl.value;
                }
                if (incoming) |decl| if (lookupWide(input(decl)) != null) return error.Unsupported;
                const computed_other = try cascadeValue(other, incoming, try one(other.initial), lengths);
                return GridResolved.positioned(parent_style.slice(), available, computed_other.slice(), grid_other_axis, columns, ctx.positioned_grid_children, lengths);
            }
            return GridResolved.value(parent_style.slice(), available, grid_child_extent, lengths);
        };
        if (active_border_color and node + 1 == path.count)
            return Extra.borderColorValue(prop.name, parent_style.slice(), lengths, true);
        if (active_emphasis and node + 1 == path.count)
            return Extra.emphasisShorthand(parent_style.slice(), lengths, true);
        if (active_shadow and node + 1 == path.count)
            return values.computedShadows(parent_style.slice(), same(prop.name, "box-shadow"), lengths, true);
        parent_font = node_font;
    }
    if (values.isTransformOrigin(prop.name) and lookupWide(input(raw)) != null) {
        const target = path.count - 1;
        var lengths: values.LengthContext = .{};
        if (winning(ctx, path, target, "width", null)) |w| lengths.transform_width = explicitPx(w);
        if (winning(ctx, path, target, "height", null)) |h| lengths.transform_height = explicitPx(h);
        return values.computedOrigin(prop.name, parent_style.slice(), lengths);
    }
    return parent_style;
}

fn colorInitial(name: []const u8) ?[]const u8 {
    if (same(name, "color")) return "CanvasText";
    if (same(name, "background-color")) return "transparent";
    if (word(name, "flood-color stop-color") != null) return "black";
    if (same(name, "lighting-color")) return "white";
    if (Color.isProperty(name) and !same(name, "outline-color")) return "currentcolor";
    return null;
}
fn concreteColor(raw: []const u8, current: ?[]const u8, font: f64, scheme_used: Scheme.Scheme) Fault!S {
    return switch (Color.computed(raw, .{ .current = current, .font_px = font, .scheme = scheme_used })) {
        .valid => |v| one(v.slice()),
        .invalid => error.Invalid,
        .unsupported => error.Unsupported,
    };
}
fn colorCore(name: []const u8, initial: []const u8, raw: []const u8, ctx: Context) Fault!S {
    const deferred_decoration_color = word(name, "text-decoration-color text-emphasis-color") != null;
    if (ctx.inline_history.len != 0) {
        const border_color_side = Extra.stateGroup(name) == .border_color;
        if (!deferred_decoration_color and !border_color_side) return error.Unsupported;
        for (ctx.inline_history) |d| {
            // The new side setter overwrites that side; unrelated
            // declarations and opaque shorthand resets aren't admitted.
            const owned = if (border_color_side) Extra.stateGroup(d.property) == .border_color else same(d.property, name);
            if (!owned or d.value.len > values.max_input) return error.Unsupported;
        }
    }
    const path = try makePath(ctx);
    for (ctx.setup) |d| {
        if (path.nodeFor(d.selector) == null or d.value.len > values.max_input) return error.Unsupported;
        if (!same(d.property, name) and !same(d.property, "font-size") and !same(d.property, "color") and !same(d.property, "color-scheme")) return error.Unsupported;
    }
    const font = property("font-size").?;
    const scheme_prop = property("color-scheme").?;
    const primary = same(name, "color");
    const inheriting = primary or same(name, "text-emphasis-color") or same(name, "-webkit-text-stroke-color") or same(name, "-webkit-text-fill-color");
    var parent_font = try one(font.initial);
    var parent_color = try concreteColor("CanvasText", null, 16, .light);
    var parent_property = parent_color;
    var parent_scheme = try one(scheme_prop.initial);
    var root_font: f64 = 16;
    for (0..path.count) |node| {
        const is_target = node + 1 == path.count;
        const fp = parent_font.slice();
        var lengths: values.LengthContext = .{ .em = number(fp[0 .. fp.len - 2]) orelse return error.Unsupported, .rem = root_font, .viewport_width = @floatFromInt(ctx.viewport_width), .viewport_height = @floatFromInt(ctx.viewport_height) };
        const node_font = cascadeValue(font, winning(ctx, path, node, "font-size", null), parent_font, lengths) catch return error.Unsupported;
        const fp_out = node_font.slice();
        lengths.em = number(fp_out[0 .. fp_out.len - 2]) orelse return error.Unsupported;
        if (node == 0) root_font = lengths.em;
        const node_scheme = cascadeValue(scheme_prop, winning(ctx, path, node, "color-scheme", null), parent_scheme, lengths) catch return error.Unsupported;
        const scheme_value = Scheme.parse(node_scheme.slice()) catch return error.Unsupported;
        const used_scheme = Scheme.choose(&scheme_value, .{ .preferred = ctx.preferred_color_scheme }).scheme;
        const current_init = try concreteColor("CanvasText", null, lengths.em, used_scheme);
        const color_raw = winning(ctx, path, node, "color", if (primary) raw else null);
        const inherited_color = if (node == 0) current_init else parent_color;
        const node_color = if (color_raw) |decl| c: {
            const decl_value = input(decl);
            if (lookupWide(decl_value)) |keyword| break :c if (same(keyword, "initial")) current_init else inherited_color;
            break :c concreteColor(decl_value, inherited_color.slice(), lengths.em, used_scheme) catch |err| return if (is_target and primary) err else error.Unsupported;
        } else inherited_color;
        const own_color_raw = winning(ctx, path, node, name, raw);
        const node_property = if (primary) node_color else if (own_color_raw) |decl| c: {
            const decl_value = input(decl);
            if (lookupWide(decl_value)) |keyword| {
                if (node != 0 and (same(keyword, "inherit") or (inheriting and !same(keyword, "initial")))) break :c parent_property;
                break :c if (deferred_decoration_color) try one(initial) else try concreteColor(initial, node_color.slice(), lengths.em, used_scheme);
            }
            if (deferred_decoration_color and same(decl_value, "currentcolor")) break :c try one("currentcolor");
            break :c concreteColor(decl_value, node_color.slice(), lengths.em, used_scheme) catch |err| return if (is_target) err else error.Unsupported;
        } else if (inheriting and node != 0) parent_property else if (deferred_decoration_color) try one(initial) else try concreteColor(initial, node_color.slice(), lengths.em, used_scheme);
        if (is_target and deferred_decoration_color and same(node_property.slice(), "currentcolor")) return node_color;
        parent_color = node_color;
        parent_property = node_property;
        parent_scheme = node_scheme;
        parent_font = node_font;
    }
    return parent_property;
}
fn computedColor(name: []const u8, initial: []const u8, raw: []const u8, ctx: Context) Result {
    const validated = Color.specified(raw);
    if (validated != .valid) return .{ .status = if (validated == .invalid) .invalid else .unsupported, .computed_property_exposed = true };
    const primary = colorCore(name, initial, raw, ctx) catch |err| return .{ .status = if (err == error.Invalid) .invalid else .unsupported, .supported = true, .computed_property_exposed = true };
    const roundtrip = colorCore(name, initial, primary.slice(), ctx) catch return .{ .status = .unsupported, .supported = true, .computed_property_exposed = true, .computed = primary };
    return .{ .status = .valid, .supported = true, .computed_property_exposed = true, .computed = primary, .computed_roundtrip = roundtrip };
}
fn isOverscrollName(name: []const u8) bool {
    return word(name, "overscroll-behavior overscroll-behavior-x overscroll-behavior-y overscroll-behavior-inline overscroll-behavior-block") != null;
}

const grid_component_names = [6][]const u8{
    "grid-template-rows", "grid-template-columns", "grid-template-areas",
    "grid-auto-rows",     "grid-auto-columns",     "grid-auto-flow",
};

fn gridShorthandOnNonGrid(name: []const u8, ctx: Context) Fault!S {
    if (ctx.inline_history.len != 0) return error.Unsupported;
    const path = try makePath(ctx);
    const full = same(name, "grid");
    const count: usize = if (full) 6 else 3;
    // Font/display are the last two slots. All collected declarations
    // are already resolved selector matches on the bounded ancestry.
    var previous: [8]S = undefined;
    for (grid_component_names, 0..) |n, i| previous[i] = try one(property(n).?.initial);
    previous[6] = try one("16px");
    previous[7] = try one("block");
    var rem: f64 = 16;
    for (0..path.count) |node| {
        var won: [8]?S = @splat(null);
        var scores: [8]u16 = @splat(0);
        for (ctx.setup) |decl| {
            const matched = path.nodeFor(decl.selector) orelse return error.Unsupported;
            if (matched != node) continue;
            const rank = @as(u16, matchRank(decl.selector, decl.@"inline")) + (if (decl.important) @as(u16, 256) else 0);
            const text = input(decl.value);
            if (text.len > values.max_input or word(text, "revert revert-layer") != null) return error.Unsupported;
            if (word(decl.property, "grid grid-template")) |shorthand| {
                const n: usize = if (same(shorthand, "grid")) 6 else 3;
                const parts = if (lookupWide(text) != null) @as([6]S, @splat(try one(text))) else values.gridTemplateComponents(shorthand, text) catch |e| if (e == error.Invalid) continue else return e;
                for (parts[0..n], 0..) |part, i| if (i < count and rank >= scores[i]) {
                    won[i] = part;
                    scores[i] = rank;
                };
                continue;
            }
            const idx = idx: {
                for (grid_component_names, 0..) |component, i| if (same(component, decl.property)) break :idx i;
                if (same(decl.property, "font-size")) break :idx 6;
                if (same(decl.property, "display")) break :idx 7;
                return error.Unsupported;
            };
            if (idx < 6 and idx >= count) continue;
            const specified_value = values.specified(decl.property, text);
            const parsed = switch (specified_value) {
                .valid => |value| value,
                .invalid => continue,
                .unsupported => return error.Unsupported,
            };
            if (rank >= scores[idx]) {
                won[idx] = parsed;
                scores[idx] = rank;
            }
        }
        const pf = previous[6].slice();
        var lengths: values.LengthContext = .{
            .em = number(pf[0 .. pf.len - 2]) orelse return error.Unsupported,
            .rem = rem,
            .viewport_width = @floatFromInt(ctx.viewport_width),
            .viewport_height = @floatFromInt(ctx.viewport_height),
        };
        previous[6] = try cascadeValue(property("font-size").?, if (won[6]) |*v| v.slice() else null, previous[6], lengths);
        const fp = previous[6].slice();
        lengths.em = number(fp[0 .. fp.len - 2]) orelse return error.Unsupported;
        if (node == 0) rem = lengths.em;
        lengths.rem = rem;
        for (grid_component_names[0..count], 0..) |component, i|
            previous[i] = try cascadeValue(property(component).?, if (won[i]) |*v| v.slice() else null, previous[i], lengths);
        if (won[7]) |*display| {
            const raw_display = display.slice();
            if (!same(raw_display, "inherit")) previous[7] = if (lookupWide(raw_display) != null) try one("block") else display.*;
        } else previous[7] = try one("block");
    }
    if (word(previous[7].slice(), "grid inline-grid") != null) return error.Unsupported;
    if (full) {
        // Chromium's resolved grid value exposes all six computed
        // components in this order; the specified CSSOM getter instead
        // uses the declaration shorthand's round-trippable spelling.
        var out: S = .{};
        for ([_]usize{ 0, 1, 2, 5, 3, 4 }, 0..) |idx, i| {
            if (i != 0) try out.add(" / ");
            try out.add(previous[idx].slice());
        }
        return out;
    }
    var parts: [3][]const u8 = undefined;
    for (previous[0..3], 0..) |*v, i| parts[i] = v.slice();
    return (try values.gridTemplateFromComponents(name, &parts)) orelse .{};
}

/// Read an author cascade without injecting a new declaration. Active
/// grid shorthands need used-axis witnesses and remain outside this API.
pub fn computedGridShorthand(name: []const u8, ctx: Context) Result {
    if (word(name, "grid grid-template") == null) return .{ .status = .unsupported };
    const value = gridShorthandOnNonGrid(name, ctx) catch return .{ .status = .unsupported, .computed_property_exposed = true };
    return .{ .status = .valid, .supported = true, .computed_property_exposed = true, .computed = value };
}

const CoupledAxes = struct {
    shorthand: []const u8,
    names: [2][]const u8,
    initial: [2][]const u8,
    intrinsic: bool = false,
};
const coupled_axes = [_]CoupledAxes{
    .{ .shorthand = "place-content", .names = .{ "align-content", "justify-content" }, .initial = .{ "normal", "normal" } },
    .{ .shorthand = "place-items", .names = .{ "align-items", "justify-items" }, .initial = .{ "normal", "legacy" } },
    .{ .shorthand = "place-self", .names = .{ "align-self", "justify-self" }, .initial = .{ "auto", "auto" } },
    .{ .shorthand = "contain-intrinsic-size", .names = .{ "contain-intrinsic-width", "contain-intrinsic-height" }, .initial = .{ "none", "none" }, .intrinsic = true },
};

fn coupledGroup(name: []const u8) ?CoupledAxes {
    for (coupled_axes) |group| if (same(group.shorthand, name) or same(group.names[0], name) or same(group.names[1], name)) return group;
    return null;
}

fn axisWords(group: CoupledAxes, name: []const u8, raw: []const u8) Fault![2]?S {
    const token = input(raw);
    if (word(token, "revert revert-layer") != null) return error.Unsupported;
    const shared = same(name, group.shorthand);
    if (lookupWide(token)) |kw| {
        const value = try one(kw);
        return .{ if (shared or same(group.names[0], name)) value else null, if (shared or same(group.names[1], name)) value else null };
    }
    if (shared) {
        const result = if (group.intrinsic) try values.intrinsicSizeAxes(token, true, null) else try values.alignmentShorthandComponents(name, token);
        return .{ result[0], result[1] };
    }
    const lane: usize = if (same(name, group.names[0])) 0 else 1;
    var result: [2]?S = .{ null, null };
    result[lane] = switch (values.specified(name, token)) {
        .valid => |v| v,
        .invalid => return error.Invalid,
        .unsupported => return error.Unsupported,
    };
    return result;
}

fn projectAxis(group: CoupledAxes, lane: usize, raw: []const u8, previous: S, lengths: values.LengthContext) Fault!S {
    const v = if (lookupWide(raw)) |kw| v: {
        if (same(kw, "inherit")) return previous;
        break :v group.initial[lane];
    } else raw;
    if (group.intrinsic) return values.intrinsicSize(v, false, lengths);
    if (same(group.names[lane], "justify-items") and same(v, "legacy")) {
        if (std.mem.startsWith(u8, previous.slice(), "legacy ")) return previous;
        return one("normal");
    }
    const key = if (std.mem.lastIndexOfScalar(u8, v, ' ')) |space| space + 1 else 0;
    if (word(v[key..], "flex-start flex-end") != null) {
        var out = try one(v[0..key]);
        try out.add(if (same(v[key..], "flex-start")) "flow-start" else "flow-end");
        return out;
    }
    return one(v);
}

fn computedCoupled(group: CoupledAxes, name: []const u8, raw: []const u8, ctx: Context) Fault!S {
    // A setter for either property is explicitly supplied here. Unknown
    // inline histories must not masquerade as a clean declaration set.
    if (ctx.inline_history.len != 0 or raw.len > values.max_input) return error.Unsupported;
    const path = try makePath(ctx);
    const direct = try axisWords(group, name, raw);
    var prev: [2]S = .{ try one(if (group.intrinsic) "none" else group.initial[0]), try one(if (same(group.initial[1], "legacy")) "normal" else group.initial[1]) };
    var font_size = try one("16px");
    var rem: f64 = 16;
    for (0..path.count) |node| {
        var winners: [2]?S = .{ null, null };
        var scores: [2]u16 = .{ 0, 0 };
        for (ctx.setup) |decl| {
            const subject = path.nodeFor(decl.selector) orelse return error.Unsupported;
            if (subject != node) continue;
            if (same(decl.property, "font-size")) {
                if (decl.important or decl.value.len > values.max_input) return error.Unsupported;
                continue;
            }
            if (coupledGroup(decl.property)) |other| {
                if (!same(other.shorthand, group.shorthand)) continue;
            } else return error.Unsupported;
            if (decl.value.len > values.max_input) return error.Unsupported;
            const parts = axisWords(group, decl.property, decl.value) catch |e| if (e == error.Invalid) continue else return e;
            const rank = @as(u16, matchRank(decl.selector, decl.@"inline")) + (if (decl.important) @as(u16, 256) else 0);
            for (parts, 0..) |part, i| if (part != null and rank >= scores[i]) {
                scores[i] = rank;
                winners[i] = part;
            };
        }
        if (node + 1 == path.count) {
            for (direct, 0..) |part, i| if (part != null and scores[i] < 256) {
                winners[i] = part;
            };
        }
        const f = font_size.slice();
        var lengths: values.LengthContext = .{
            .em = number(f[0 .. f.len - 2]) orelse return error.Unsupported,
            .rem = rem,
            .viewport_width = @floatFromInt(ctx.viewport_width),
            .viewport_height = @floatFromInt(ctx.viewport_height),
        };
        if (group.intrinsic) {
            font_size = try cascadeValue(property("font-size").?, winning(ctx, path, node, "font-size", null), font_size, lengths);
            const np = font_size.slice();
            lengths.em = number(np[0 .. np.len - 2]) orelse return error.Unsupported;
            if (node == 0) rem = lengths.em;
            lengths.rem = rem;
        }
        for (&prev, 0..) |*old, i| old.* = try projectAxis(group, i, if (winners[i]) |*v| v.slice() else group.initial[i], old.*, lengths);
    }
    if (same(group.names[0], name)) return prev[0];
    if (same(group.names[1], name)) return prev[1];
    var out = prev[0];
    if (!same(prev[0].slice(), prev[1].slice())) {
        try out.add(" ");
        try out.add(prev[1].slice());
    }
    return out;
}

/// The computed scroll-control registry is independently enumerable.
pub fn scrollControlProperties() []const []const u8 {
    return &Extra.scroll_control_properties;
}

const DisplayInputs = [_][]const u8{ "display", "-webkit-box-orient", "-webkit-line-clamp" };
fn displayInputValue(name: []const u8, raw: []const u8) Fault!S {
    const token = input(raw);
    if (lookupWide(token)) |kw| {
        if (word(kw, "revert revert-layer") != null or (same(name, "display") and same(kw, "inherit"))) return error.Unsupported;
        return one(kw);
    }
    if (same(name, "-webkit-line-clamp")) return Extra.compute(name, token, .{}, null);
    return switch (values.specified(name, token)) {
        .valid => |result| result,
        .invalid => error.Invalid,
        .unsupported => error.Unsupported,
    };
}

fn cssomDisplay(raw: []const u8, ctx: Context) Fault!S {
    const path = try makePath(ctx);
    if (ctx.inline_history.len != 0) return error.Unsupported;
    var inherited = [3]S{ try one("inline"), try one("horizontal"), try one("none") };
    const defaults = [_][]const u8{ "inline", "horizontal", "none" };
    for (0..path.count) |node| {
        const target = node + 1 == path.count;
        var chosen: [3]?S = @splat(null);
        var ranks: [3]u16 = @splat(0);
        for (ctx.setup) |decl| {
            const found = path.nodeFor(decl.selector) orelse return error.Unsupported;
            if (found != node) continue;
            if (same(decl.property, "writing-mode")) {
                // Legacy box-orient treats block-axis/vertical as the
                // same compatibility token, independent of writing mode.
                if (word(input(decl.value), "horizontal-tb vertical-lr vertical-rl sideways-lr sideways-rl") == null) return error.Unsupported;
                continue;
            }
            const slot = idx: {
                for (DisplayInputs, 0..) |name, i| if (same(decl.property, name)) break :idx i;
                // Display blockification based on positioned/floated or
                // flex-parent contexts is outside this bounded getter.
                return error.Unsupported;
            };
            if (decl.value.len > values.max_input) return error.Unsupported;
            const rank = @as(u16, matchRank(decl.selector, decl.@"inline")) + (if (decl.important) @as(u16, 256) else 0);
            if (rank >= ranks[slot]) {
                chosen[slot] = displayInputValue(decl.property, decl.value) catch |err| if (err == error.Invalid) continue else return err;
                ranks[slot] = rank;
            }
        }
        if (target and ranks[0] < 256) chosen[0] = try displayInputValue("display", raw);
        for (&inherited, &chosen, defaults) |*prev, *candidate, initial| {
            if (candidate.*) |*c| {
                if (lookupWide(c.slice())) |kw| {
                    if (!same(kw, "inherit")) prev.* = try one(initial);
                } else prev.* = c.*;
            } else prev.* = try one(initial);
        }
        const display = &inherited[0];
        if (word(inherited[1].slice(), "vertical block-axis") != null and !same(inherited[2].slice(), "none")) {
            if (same(display.slice(), "-webkit-box")) display.* = try one("flow-root");
            if (same(display.slice(), "-webkit-inline-box")) display.* = try one("inline-block");
        }
        if (!target and word(display.slice(), "flex inline-flex grid inline-grid") != null) return error.Unsupported;
    }
    return inherited[0];
}

/// A pseudo declaration's resize computed value is based on that pseudo's
/// own CSS, not the originating box's used resize affordance. No other
/// pseudo properties or generated layout are implied by this entry point.
pub fn computedPseudo(selector: []const u8, name: []const u8, raw: []const u8, originating: Context) Result {
    if (word(selector, "::before ::after") == null or !same(name, "resize") or lookupWide(input(raw)) != null) return .{ .status = .unsupported };
    return computed(name, raw, originating);
}

fn logicalSizeName(name: []const u8) bool {
    return word(name, "inline-size block-size min-inline-size min-block-size") != null;
}
fn cssLayoutPixels(n: f64) Fault!f64 {
    if (!std.math.isFinite(n) or n < 0 or n >= 1e6) return error.Unsupported;
    // Source CSS coordinates enter layout as float precision, while the
    // used size is a nonnegative 1/64 CSS px fixed extent.
    const single: f32 = @floatCast(n);
    return @floor(@as(f64, single) * 64) / 64;
}
fn pixelCSS(n: f64) Fault!S {
    const size = try cssLayoutPixels(n);
    const digits = 6;
    var scale: f64 = 1;
    if (size != 0) {
        var decade: f64 = 100_000;
        for (0..digits + 3) |_| {
            if (size >= decade) break;
            decade /= 10;
            scale *= 10;
        }
    }
    const scaled = size * scale;
    const base = @floor(scaled);
    const frac = scaled - base;
    const rounded = base + @as(f64, if (frac > 0.5 or (frac == 0.5 and @mod(base, 2) != 0)) 1 else 0);
    if (rounded / scale >= 1e6) return error.Unsupported;
    var out: S = .{};
    try out.num(rounded / scale);
    try out.add("px");
    return out;
}
fn logicalSizeCore(name: []const u8, raw: []const u8, ctx: Context) Fault!S {
    const path = try makePath(ctx);
    if (ctx.inline_history.len != 0 or raw.len > values.max_input) return error.Unsupported;
    const minimum = std.ascii.startsWithIgnoreCase(name, "min-");
    if (!minimum and !same(ctx.target_tag, "div")) return error.Unsupported;
    const inline_axis = word(name, "inline-size min-inline-size") != null;
    var font = try one("16px");
    var root_font: f64 = 16;
    var vertical = false;
    var parent_vertical = false;
    var parent_display: []const u8 = "block";
    var parent_width: ?f64 = null;
    var parent_height: ?f64 = null;
    var resolved_lengths: values.LengthContext = undefined;
    const end = path.count - 1;
    for (0..path.count) |node| {
        for (ctx.setup) |d| {
            const subject = path.nodeFor(d.selector) orelse return error.Unsupported;
            if (subject != node) continue;
            if (d.important or d.value.len > values.max_input) return error.Unsupported;
            if (word(d.property, "font-size display width height writing-mode") == null and
                !(minimum and node == end and same(d.property, name)))
                return error.Unsupported;
        }
        const author_mode = winning(ctx, path, node, "writing-mode", null);
        if (author_mode) |mode| {
            const keyword = input(mode);
            if (same(keyword, "horizontal-tb")) vertical = false else if (word(keyword, "vertical-lr vertical-rl") != null) vertical = true else if (!same(keyword, "inherit")) return error.Unsupported;
        }
        const prior = font.slice();
        var lengths: values.LengthContext = .{
            .em = number(prior[0 .. prior.len - 2]) orelse return error.Unsupported,
            .rem = root_font,
            .viewport_width = @floatFromInt(ctx.viewport_width),
            .viewport_height = @floatFromInt(ctx.viewport_height),
        };
        font = try cascadeValue(property("font-size").?, winning(ctx, path, node, "font-size", null), font, lengths);
        const fp = font.slice();
        lengths.em = number(fp[0 .. fp.len - 2]) orelse return error.Unsupported;
        if (node == 0) root_font = lengths.em;
        lengths.rem = root_font;
        const display = input(winning(ctx, path, node, "display", null) orelse "block");
        if (word(display, "block flow-root") == null and
            !(minimum and node == end - 1 and word(display, "flex inline-flex grid inline-grid") != null))
            return error.Unsupported;
        if (node + 1 == end) {
            parent_vertical = vertical;
            parent_display = display;
            // Width/height must be independently definite source declarations,
            // not measured scroll/client/used dimensions from the reference.
            parent_width = if (winning(ctx, path, node, "width", null)) |v| explicitPx(v) else null;
            parent_height = if (winning(ctx, path, node, "height", null)) |v| explicitPx(v) else null;
        }
        if (node == end) resolved_lengths = lengths;
    }

    var source = (switch (values.specified(name, raw)) {
        .valid => |v| v,
        .invalid => return error.Invalid,
        .unsupported => return error.Unsupported,
    });
    if (lookupWide(source.slice())) |kw| {
        if (word(kw, "initial unset") == null) return error.Unsupported;
        source = try one("auto");
    }
    const requested = source.slice();
    if (minimum) {
        if (same(requested, "auto")) {
            return one(if (word(parent_display, "flex inline-flex grid inline-grid") != null) "auto" else "0px");
        }
        return values.computedMaxSize(name, requested, resolved_lengths);
    }
    const witness = ctx.logical_flow orelse return error.Unsupported;
    if (vertical != parent_vertical) return error.Unsupported;
    const width_axis = inline_axis != vertical;
    const parent_axis = if (if (width_axis) parent_width else parent_height) |extent|
        try cssLayoutPixels(extent)
    else
        null;
    const child_axis: ?f64 = if (witness.child) |child| extent: {
        const dim = if (width_axis) child.width else child.height;
        break :extent if (dim) |decl| explicitPx(decl) else null;
    } else 0;
    if (same(requested, "auto")) {
        return pixelCSS(if (inline_axis) parent_axis orelse return error.Unsupported else child_axis orelse return error.Unsupported);
    }
    if (word(requested, "min-content max-content") != null) return pixelCSS(child_axis orelse return error.Unsupported);
    if (std.mem.indexOfScalar(u8, requested, '%') != null and parent_axis == null) return error.Unsupported;
    // Keywords without a certified intrinsic sizing pass remain unsupported.
    if (word(requested, "stretch fit-content -webkit-fill-available -moz-available") != null or
        std.mem.startsWith(u8, requested, "fit-content(")) return error.Unsupported;
    const measured = try values.resolveLength(requested, resolved_lengths, true, parent_axis);
    return pixelCSS(explicitPx(measured.slice()) orelse return error.Unsupported);
}

fn declarationRank(d: Declaration) u16 {
    return @as(u16, matchRank(d.selector, d.@"inline")) + (if (d.important) @as(u16, 256) else 0);
}
fn borderSubject(ctx: Context, path: Path, selector: []const u8) ?usize {
    if (path.nodeFor(selector)) |node| return node;
    const name = ctx.border_target_class orelse return null;
    if (selector.len < 2 or selector[0] != '.' or name.len > 48 or !std.mem.eql(u8, selector[1..], name)) return null;
    for (name) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return null;
    return path.count - 1;
}

fn borderContextWinner(ctx: Context, path: Path, node: usize, name: []const u8) ?[]const u8 {
    var result: ?[]const u8 = null;
    var rank: u16 = 0;
    for (ctx.setup) |d| {
        if (!same(d.property, name) or borderSubject(ctx, path, d.selector) != node) continue;
        const next = declarationRank(d);
        if (next >= rank) {
            rank = next;
            result = input(d.value);
        }
    }
    return result;
}

fn logicalBorderCore(name: []const u8, raw: ?[]const u8, ctx: Context) Fault!S {
    const query = BorderEdges.property(name) orelse return error.Unsupported;
    const path = try makePath(ctx);
    if (ctx.inline_history.len != 0) return error.Unsupported;
    var sizing = BorderEdges.State{};
    var axes = BorderEdges.Edges{};
    var font = try one("16px");
    var rem: f64 = 16;
    var author_scheme = try one("normal");
    var ink = try concreteColor("CanvasText", null, rem, .light);
    for (0..path.count) |node| {
        if (borderContextWinner(ctx, path, node, "writing-mode")) |mode| {
            if (word(mode, "horizontal-tb initial") != null) axes.writing = .horizontal else if (same(mode, "vertical-lr")) axes.writing = .vertical_lr else if (word(mode, "vertical-rl sideways-rl") != null) axes.writing = .vertical_rl else if (same(mode, "sideways-lr")) axes.writing = .sideways_lr else if (word(mode, "inherit unset") == null) return error.Unsupported;
        }
        if (borderContextWinner(ctx, path, node, "direction")) |direction| {
            if (word(direction, "ltr initial") != null) axes.rtl = false else if (same(direction, "rtl")) axes.rtl = true else if (word(direction, "inherit unset") == null) return error.Unsupported;
        }
        const pf = font.slice();
        var lengths: values.LengthContext = .{
            .em = number(pf[0 .. pf.len - 2]) orelse return error.Unsupported,
            .rem = rem,
            .viewport_width = @floatFromInt(ctx.viewport_width),
            .viewport_height = @floatFromInt(ctx.viewport_height),
        };
        font = try cascadeValue(property("font-size").?, borderContextWinner(ctx, path, node, "font-size"), font, lengths);
        const nf = font.slice();
        lengths.em = number(nf[0 .. nf.len - 2]) orelse return error.Unsupported;
        if (node == 0) rem = lengths.em;
        lengths.rem = rem;
        author_scheme = try cascadeValue(property("color-scheme").?, borderContextWinner(ctx, path, node, "color-scheme"), author_scheme, lengths);
        const available = Scheme.parse(author_scheme.slice()) catch return error.Unsupported;
        const selected_scheme = Scheme.choose(&available, .{ .preferred = ctx.preferred_color_scheme }).scheme;
        if (node == 0) ink = try concreteColor("CanvasText", null, lengths.em, selected_scheme);
        if (borderContextWinner(ctx, path, node, "color")) |rc| {
            if (lookupWide(rc)) |keyword| {
                if (same(keyword, "initial")) ink = try concreteColor("CanvasText", null, lengths.em, selected_scheme) else if (word(keyword, "inherit unset") == null) return error.Unsupported;
            } else ink = try concreteColor(rc, ink.slice(), lengths.em, selected_scheme);
        }
        var candidates = BorderEdges.Winners{};
        for (ctx.setup) |d| {
            const subject = borderSubject(ctx, path, d.selector) orelse return error.Unsupported;
            if (subject != node) continue;
            if (d.value.len > values.max_input) return error.Unsupported;
            if (word(d.property, "font-size direction writing-mode color color-scheme") != null) continue;
            if (same(d.property, "zoom") and word(input(d.value), "1 normal") != null) continue;
            const field = BorderEdges.property(d.property) orelse return error.Unsupported;
            if (word(input(d.value), "revert revert-layer") != null) return error.Unsupported;
            candidates.apply(axes, d.property, field, d.value, declarationRank(d)) catch |e| if (e != error.Invalid) return e;
        }
        if (node + 1 == path.count) if (raw) |value| {
            try candidates.apply(axes, name, query, value, 3); // Inline CSS setter.
        };
        try sizing.compute(candidates, lengths, .{ .current = ink.slice(), .font_px = lengths.em, .scheme = selected_scheme });
    }
    return sizing.serialize(query, axes);
}

pub fn computedBorder(name: []const u8, ctx: Context) Result {
    _ = BorderEdges.property(name) orelse return .{ .status = .unsupported };
    const actual = logicalBorderCore(name, null, ctx) catch return .{ .status = .unsupported, .computed_property_exposed = true };
    return .{ .status = .valid, .supported = true, .computed_property_exposed = true, .computed = actual };
}

pub fn computedBorderWidth(name: []const u8, ctx: Context) Result {
    const field = BorderEdges.property(name) orelse return .{ .status = .unsupported };
    if (field.field != .width) return .{ .status = .unsupported };
    return computedBorder(name, ctx);
}

pub fn computed(name: []const u8, raw: []const u8, ctx: Context) Result {
    if (BorderEdges.property(name)) |desc| if (desc.field == .width) {
        const actual = logicalBorderCore(name, raw, ctx) catch |err| return .{ .status = if (err == error.Invalid) .invalid else .unsupported, .computed_property_exposed = true };
        const again = logicalBorderCore(name, actual.slice(), ctx) catch return .{ .status = .unsupported, .computed = actual, .supported = true, .computed_property_exposed = true };
        return .{ .status = .valid, .supported = true, .computed_property_exposed = true, .computed = actual, .computed_roundtrip = again };
    };
    if (logicalSizeName(name)) {
        const primary = logicalSizeCore(name, raw, ctx) catch |err| return .{ .status = if (err == error.Invalid) .invalid else .unsupported, .computed_property_exposed = true };
        const roundtrip = logicalSizeCore(name, primary.slice(), ctx) catch return .{ .status = .unsupported, .computed = primary, .supported = true, .computed_property_exposed = true };
        return .{ .status = .valid, .computed = primary, .computed_roundtrip = roundtrip, .supported = true, .computed_property_exposed = true };
    }
    if (same(name, "display")) {
        const used = cssomDisplay(raw, ctx) catch |err| return .{ .status = if (err == error.Invalid) .invalid else .unsupported, .computed_property_exposed = true };
        const roundtrip = cssomDisplay(used.slice(), ctx) catch return .{ .status = .unsupported, .computed = used, .supported = true, .computed_property_exposed = true };
        return .{ .status = .valid, .computed = used, .computed_roundtrip = roundtrip, .supported = true, .computed_property_exposed = true };
    }
    if (coupledGroup(name)) |group| {
        const result = computedCoupled(group, name, raw, ctx) catch |err| return .{ .status = if (err == error.Invalid) .invalid else .unsupported, .computed_property_exposed = true };
        // The browser helper's second assignment starts at the same source
        // cascade, not at a reset ancestry or an oracle-sized value.
        const again = computedCoupled(group, name, result.slice(), ctx) catch return .{ .status = .unsupported, .supported = true, .computed_property_exposed = true, .computed = result };
        return .{ .status = .valid, .supported = true, .computed_property_exposed = true, .computed = result, .computed_roundtrip = again };
    }
    // This isolated CSSOM profile does not resolve cross-axis declarations
    // against an element's writing mode. Do not invent a cascade winner.
    if (isOverscrollName(name)) {
        for (ctx.setup) |d| {
            if (isOverscrollName(d.property) and !same(d.property, name))
                return .{ .status = .unsupported, .computed_property_exposed = true };
        }
        for (ctx.inline_history) |d| {
            if (isOverscrollName(d.property))
                return .{ .status = .unsupported, .computed_property_exposed = true };
        }
    }
    if (values.gapRuleInitial(name) == null and !Extra.borderColorShorthand(name)) {
        if (colorInitial(name)) |initial| return computedColor(name, initial, raw, ctx);
    }
    const p = property(name) orelse return .{ .status = .unsupported };
    var environment: ?S = null;
    if (contains(raw, "env(")) {
        if (word(p.name, "margin margin-top margin-right margin-bottom margin-left") == null) return .{ .status = .unsupported, .computed_property_exposed = true };
        const safe_area = ctx.safe_area_css_px orelse return .{ .status = .unsupported, .computed_property_exposed = true };
        environment = substituteEnvironment(raw, safe_area, 0) catch return .{ .status = .unsupported, .computed_property_exposed = true };
    }
    const target = if (environment) |*e| if (e.len == 0) p.initial else e.slice() else if (contains(raw, "env(")) p.initial else raw;
    const value = computedCore(p, target, ctx);
    const primary = value catch |err| if (environment != null and err == error.Invalid)
        computedCore(p, p.initial, ctx) catch return .{ .status = .unsupported, .computed_property_exposed = true }
    else
        return .{ .status = if (err == error.Invalid) .invalid else .unsupported, .computed_property_exposed = true };
    const roundtrip = computedCore(p, primary.slice(), ctx) catch return .{ .status = .unsupported, .supported = true, .computed_property_exposed = true, .computed = primary };
    return .{ .status = .valid, .supported = true, .computed_property_exposed = true, .computed = primary, .computed_roundtrip = roundtrip };
}

fn check(p: []const u8, raw: []const u8, ctx: Context, wanted: []const u8) !void {
    const r = computed(p, raw, ctx);
    try std.testing.expectEqual(Status.valid, r.status);
    try std.testing.expect(r.supported and r.computed_property_exposed);
    try std.testing.expectEqualStrings(wanted, r.computed.slice());
    try std.testing.expectEqualStrings(wanted, r.computed_roundtrip.slice());
}
test "font inheritance and contextual percentage math retain layout dependency" {
    const c: Context = .{ .target_parent = "container", .target_ancestry = &.{"container"}, .setup = &.{
        .{ .selector = ":root", .property = "font-size", .value = "20px" },
        .{ .selector = "#container", .property = "font-size", .value = "2rem" },
        .{ .selector = "#target", .property = "font-size", .value = "50%" },
    } };
    try check("row-gap", "calc(10px + 0.5em)", c, "20px");
    try check("font-size", "1.5em", c, "60px");
    try check("font-size", "inherit", c, "40px");
    try check("column-gap", "calc(10px - 1em)", c, "0px");
    try check("text-indent", "each-line hanging calc(10px - 1em)", c, "-10px hanging each-line");
    try check("flex-basis", "calc(0% + 1em)", c, "calc(0% + 20px)");
    try check("text-decoration-thickness", "calc(200% - 0px)", c, "200%");
    try std.testing.expectEqual(Status.unsupported, computed("width", "20px", c).status);
}
test "computed wide keywords inherit only as required and serialize actual computed aliases" {
    const c: Context = .{ .setup = &.{.{ .selector = "body", .property = "visibility", .value = "collapse" }} };
    try check("visibility", "unset", c, "collapse");
    try check("visibility", "initial", c, "visible");
    try check("justify-content", "safe flex-start", .{}, "safe flow-start");
    try check("text-justify", "distribute", .{}, "inter-character");
    try check("color-scheme", "only light dark", .{}, "light dark only");
    try check("opacity", "calc(100% + 100%)", .{}, "1");
    try check("z-index", "calc(3 - 2)", .{}, "1");
}

fn angle(raw: []const u8) Fault!f64 {
    var i = raw.len;
    while (i > 0 and std.ascii.isAlphabetic(raw[i - 1])) i -= 1;
    const n = number(raw[0..i]) orelse return error.Unsupported;
    if (i == raw.len and n == 0) return 0;
    const suffix = word(raw[i..], "deg rad grad turn") orelse return error.Unsupported;
    return n * @as(f64, if (same(suffix, "deg")) 1 else if (same(suffix, "rad")) 180.0 / std.math.pi else if (same(suffix, "grad")) 0.9 else 360);
}
fn obliqueAngle(raw: []const u8, ctx: values.LengthContext) Fault!f64 {
    if (!math(raw)) return angle(raw);
    if (raw[raw.len - 1] != ')') return error.Unsupported;
    const inside = input(raw[5 .. raw.len - 1]);
    if (inside.len > 6 and same(inside[0..5], "sign(")) {
        var depth: usize = 1;
        var i: usize = 5;
        while (i < inside.len) : (i += 1) {
            if (inside[i] == '(') depth += 1;
            if (inside[i] == ')') depth -= 1;
            if (depth == 0) break;
        }
        if (i == inside.len) return error.Unsupported;
        const rest = input(inside[i + 1 ..]);
        if (rest.len == 0 or rest[0] != '*') return error.Unsupported;
        return (try values.signedContextFactor(inside[5..i], ctx)) * try angle(input(rest[1..]));
    }
    return angle(inside);
}
fn fontStyle(raw: []const u8, ctx: values.LengthContext) Fault!S {
    const p = try pieces(raw);
    const tokens = p.slice();
    if (tokens.len == 1) return one(word(tokens[0], "normal italic oblique") orelse return error.Unsupported);
    if (tokens.len != 2 or !same(tokens[0], "oblique")) return error.Unsupported;
    const n = try obliqueAngle(tokens[1], ctx);
    if (!math(tokens[1]) and (n < -90 or n > 90)) return error.Invalid;
    const resolved = std.math.clamp(n, -90, 90);
    if (resolved == 14) return one("oblique");
    var out = try one("oblique ");
    try out.num(resolved);
    try out.add("deg");
    return out;
}

test "font angle sign and anonymous list counter styles use independent typed algorithms" {
    try check("font-style", "oblique calc(sign(1rem - 1px) * 10deg)", .{}, "oblique 10deg");
    try check("font-style", "oblique .125turn", .{}, "oblique 45deg");
    try check("list-style-type", "symbols(alphabetic 'zero' 'one')", .{}, "symbols(alphabetic \"zero\" \"one\")");
    try check("list-style-type", "MyCounter", .{}, "MyCounter");
}

test "computed currentcolor resolves inherited for color and own color for paints" {
    const c: Context = .{ .target_parent = "container", .target_ancestry = &.{"container"}, .setup = &.{
        .{ .selector = "#container", .property = "color", .value = "red" },
        .{ .selector = "#target", .property = "color", .value = "lime" },
    } };
    try check("color", "currentcolor", c, "rgb(255, 0, 0)");
    try check("background-color", "currentcolor", c, "rgb(0, 255, 0)");
    try check("column-rule-color", "currentcolor", c, "rgb(0, 255, 0)");
    try check("transition-duration", "500ms", .{}, "0.5s");
}

test "ordered inline replay preserves adjacent dependencies and refuses unknown state" {
    const yes: Context = .{ .inline_history = &.{.{ .property = "overflow-y", .value = "scroll" }} };
    try check("overflow-x", "visible", yes, "auto");
    const box: Context = .{ .inline_history = &.{.{ .property = "scroll-padding-inline", .value = "10px 20%" }} };
    try check("scroll-padding-inline-end", "5%", box, "5%");
    try std.testing.expectEqual(Status.unsupported, computed("scroll-padding-top", "1px", yes).status);
}

test "absolute containing block geometry skips an intermediate static block" {
    const c: Context = .{ .target_parent = "parent", .target_ancestry = &.{ "container", "parent" }, .setup = &.{
        .{ .selector = "#container", .property = "will-change", .value = "transform" },
        .{ .selector = "#container", .property = "width", .value = "200px" },
        .{ .selector = "#parent", .property = "width", .value = "0px" },
        .{ .selector = "#target", .property = "position", .value = "absolute" },
        .{ .selector = "#target", .property = "font-size", .value = "40px" },
    } };
    try check("padding", "10px 20% 30% 40px", c, "10px 40px 60px");
    try check("margin-inline-start", "calc(50% - 1em)", c, "60px");
    try std.testing.expectEqual(Status.unsupported, computed("margin-inline", "10%", .{}).status);
}

test "computed aliases and shorthand preserve contextual units and collapse initial components" {
    const c: Context = .{ .setup = &.{.{ .selector = "#target", .property = "font-size", .value = "24px" }} };
    try check("grid-gap", "calc(12px - 1em) normal", c, "0px normal");
    try check("grid-column-gap", "20%", c, "20%");
    try check("columns", "3 0.5em / 2em", c, "12px 3 / 48px");
    try check("column-width", "calc(12px - 1em)", c, "0px");
    try check("contain-intrinsic-size", "auto 1em auto 24px", c, "auto 24px");
    try check("contain", "paint layout style", c, "content");
    try check("contain", "size paint layout style", c, "strict");
    try check("shape-image-threshold", "175%", c, "1");
    try check("shape-margin", "50%", c, "50%");
}

test "computed physical scroll lengths and clipping share contextual font dimensions" {
    const ctx: Context = .{ .setup = &.{.{ .selector = "#target", .property = "font-size", .value = "40px" }} };
    try check("clip", "rect(10px, 20px, calc(-1em + 10px), 1em)", ctx, "rect(10px, 20px, -30px, 40px)");
    try check("scroll-margin", "1em -2em 1em -2em", ctx, "40px -80px");
    try check("scroll-padding", "auto 2em 10% 2em", ctx, "auto 80px 10%");
    try std.testing.expectEqual(Status.invalid, computed("scroll-margin-left", "5%", ctx).status);
}

test "computed value lanes do not depend on invented layout boxes" {
    const ctx: Context = .{ .setup = &.{.{ .selector = "#target", .property = "font-size", .value = "40px" }} };
    try check("grid-auto-rows", "fit-content(2em) minmax(calc(20px - 1em), 1fr)", ctx, "fit-content(80px) minmax(0px, 1fr)");
    try check("offset-anchor", "right 10% bottom 2em", ctx, "90% calc(100% - 80px)");
    try check("offset-path", "shape(from 1em 50px, vline to 20px)", ctx, "shape(from 40px 50px, vline to 20px)");
}

test "computed text size adjustment requires resolved target tree metadata" {
    try check("text-size-adjust", "none", .{}, "100%");
    try check("text-size-adjust", "calc(10% * sibling-index())", .{ .target_sibling_index = 4 }, "40%");
    try std.testing.expectEqual(Status.unsupported, computed("text-size-adjust", "calc(10% * sibling-index())", .{}).status);
}

test "emphasis default and spacing are computed only from the target context" {
    const vertical: Context = .{ .setup = &.{.{ .selector = "#target", .property = "writing-mode", .value = "vertical-rl" }} };
    try check("text-emphasis-style", "open", vertical, "open sesame");
    try check("text-emphasis-style", "open circle", vertical, "open circle");
    try check("text-emphasis-style", "open", .{}, "open circle");
    try check("letter-spacing", "0px", .{}, "normal");
    try check("word-spacing", "calc(10px - (5% + 10%)", .{}, "calc(-15% + 10px)");
    try check("position-try", "normal --Option", .{}, "--Option");
}

test "filter computed values inherit current color and use nearest explicit content width" {
    const context: Context = .{ .target_parent = "wrapper", .target_ancestry = &.{ "container", "wrapper" }, .setup = &.{
        .{ .selector = "#container", .property = "color", .value = "purple" },
        .{ .selector = "#container", .property = "container-type", .value = "size" },
        .{ .selector = "#container", .property = "width", .value = "180px" },
        .{ .selector = "#wrapper", .property = "container-type", .value = "inline-size" },
        .{ .selector = "#wrapper", .property = "width", .value = "50px" },
    } };
    try check("filter", "blur(calc(50px + (10px * sign(10cqw - 7px)))) drop-shadow(0 1px)", context, "blur(40px) drop-shadow(rgb(128, 0, 128) 0px 1px 0px)");
    try check("backdrop-filter", "hue-rotate(1turn) sepia(400%) saturate(250%)", .{}, "hue-rotate(360deg) sepia(1) saturate(2.5)");
}

test "resolved transform matrices compose in authored order without guessing a percentage basis" {
    try check("transform", "translate(4px, 7px) rotate(90deg) scale(3, 2)", .{}, "matrix(0, 3, -2, 0, 4, 7)");
    try check("transform", "scale(3, 2) rotate(90deg) translate(4px, 7px)", .{}, "matrix(0, 2, -3, 0, -21, 8)");
    try check("transform", "rotate3d(0, 0, 4, 90deg)", .{}, "matrix(0, 1, -1, 0, 0, 0)");
    try check("-webkit-transform", "translateZ(7px)", .{}, "matrix3d(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 7, 1)");
    try check("transform", "translate(25%, -20%)", .{ .setup = &.{
        .{ .selector = "#target", .property = "width", .value = "80px" },
        .{ .selector = "#target", .property = "height", .value = "30px" },
    } }, "matrix(1, 0, 0, 1, 20, -6)");
    try std.testing.expectEqual(Status.unsupported, computed("transform", "translateX(25%)", .{}).status);
}

test "resolved transform origins use a definite reference box and preserve the depth component" {
    const c: Context = .{ .setup = &.{
        .{ .selector = "#target", .property = "width", .value = "130px" },
        .{ .selector = "#target", .property = "height", .value = "80px" },
        .{ .selector = "#target", .property = "font-size", .value = "16px" },
    } };
    try check("perspective-origin", "bottom 25% right calc(10px + 1em)", c, "104px 60px");
    try check("transform-origin", "center bottom -2em", c, "65px 80px -32px");
    try check("transform-origin", "initial", c, "65px 40px");
    try check("transform", "rotate(60deg)", .{}, "matrix(0.5, 0.866025, -0.866025, 0.5, 0, 0)");
    try check("transform", "matrix(0.0000123456789,0,0,1234567.123,0,0)", .{}, "matrix(1.23457e-05, 0, 0, 1.23457e+06, 0, 0)");
    try std.testing.expectEqual(Status.unsupported, computed("perspective-origin", "center", .{}).status);
}

test "animation timing lists retain fractions and resolve container-scoped signs" {
    try check("animation-iteration-count", "0, infinite, 3.5", .{}, "0, infinite, 3.5");
    try check("animation-iteration-count", "calc(3 - 5)", .{}, "0");
    try check("animation-delay", "calc(10s - 5s), -500ms", .{}, "5s, -0.5s");
    const ctx: Context = .{ .target_parent = "container", .target_ancestry = &.{"container"}, .setup = &.{
        .{ .selector = "#container", .property = "container-type", .value = "inline-size" },
        .{ .selector = "#container", .property = "width", .value = "100px" },
    } };
    try check("animation-delay", "calc(10s + (sign(2cqw - 10px) * 5s))", ctx, "5s");
    try check("animation-iteration-count", "calc(10 + (sign(2cqw - 10px) * 5))", ctx, "5");
    try check("-webkit-line-clamp", "calc(2.5)", .{}, "3");
    try check("-webkit-line-clamp", "none", .{}, "none");
    try check("text-overflow", "ellipsis", .{}, "ellipsis");
}

test "physical inset computed values reuse signed length and symbolic percentages" {
    const ctx: Context = .{ .setup = &.{
        .{ .selector = "#target", .property = "font-size", .value = "40px" },
        .{ .selector = "#target", .property = "position", .value = "static" },
        .{ .selector = "body", .property = "top", .value = "12.25px" },
    } };
    // Narrow the context for testing each offset independently.
    var static_ctx = ctx;
    static_ctx.setup = ctx.setup[0..2];
    for ([_][]const u8{ "top", "right", "bottom", "left" }) |name| {
        try check(name, "AUTO", static_ctx, "auto");
        try check(name, "-2em", static_ctx, "-80px");
        try check(name, "calc(50% - 2em)", static_ctx, "calc(50% - 80px)");
        try check(name, "-40%", static_ctx, "-40%");
        try std.testing.expectEqual(Status.invalid, computed(name, "6px 7px", static_ctx).status);
    }
    try check("top", "inherit", ctx, "12.25px");
    try check("top", "unset", ctx, "auto");
    for ([_][]const u8{ "relative", "absolute", "fixed", "sticky", "var(--pos)" }) |pos| {
        const declaration = [_]Declaration{.{ .selector = "#target", .property = "position", .value = pos }};
        try std.testing.expectEqual(Status.unsupported, computed("left", "10%", .{ .setup = &declaration }).status);
    }
    try std.testing.expectEqual(Status.unsupported, computed("inset-left", "10px", .{}).status);
}

test "bounded cqw context reaches dependent computed property families" {
    const context: Context = .{ .target_parent = "container", .target_ancestry = &.{"container"}, .setup = &.{
        .{ .selector = "#container", .property = "container-type", .value = "inline-size" },
        .{ .selector = "#container", .property = "width", .value = "100px" },
        .{ .selector = "#target", .property = "font-size", .value = "40px" },
    }, .target_sibling_index = 1, .target_sibling_count = 3 };
    try check("font-feature-settings", "\"liga\" calc(10 + (sign(2cqw - 10px) * 5))", context, "\"liga\" 5");
    try check("counter-increment", "sample calc(10 + (sign(2cqw - 10px) * 5))", context, "sample 5");
    try check("counter-set", "sample calc(10 + (sign(2cqw - 10px) * 5))", context, "sample 5");
    try check("counter-reset", "sample calc(10 + (sign(2cqw - 10px) * 5))", context, "sample 5");
    try check("zoom", "calc(100% + (sign(2cqw - 10px) * 50%))", context, "0.5");
    try check("zoom", "calc(1 + (sign(1deg - 1rad) * .5))", context, "0.5");
    try check("tab-size", "calc(10 + (sign(2cqw - 10px) * 5))", context, "5");
    try check("tab-size", "calc(20px - 1em)", context, "0px");
    try check("flex", "2 calc(1 + (sign(2cqw - 10px) * 1)) calc(50% + 0.5em)", context, "2 0 calc(50% + 20px)");
    try check("max-inline-size", "calc(20% + 0.5em)", .{ .setup = context.setup[2..] }, "calc(20% + 20px)");
    try check("border-image-slice", "calc(10 + (sign(2cqw - 10px) * 5)) fill", context, "5 fill");
    try check("border-image-outset", "calc(10 + (sign(2cqw - 10px) * 5)) calc(20px + (sign(2cqw - 10px) * 5px)", context, "5 15px");
    try check("transition-timing-function", "steps(sibling-index(), jump-none)", context, "steps(2, jump-none)");
    try check("animation-timing-function", "steps(calc(2 * sign(1em - 1000px)), start)", context, "steps(1, start)");
    try std.testing.expectEqual(Status.unsupported, computed("zoom", "calc(1 + sign(2cqw - 10px))", .{}).status);
    try std.testing.expectEqual(Status.unsupported, computed("transition-timing-function", "steps(sibling-index())", .{}).status);
    try std.testing.expectEqual(Status.invalid, computed("zoom", "calc(1 + sign(2deg - 1px))", .{}).status);
}

test "computed generated value grammar and stock explicit outline serialization" {
    try check("quotes", "'«' '»'", .{}, "\"«\" \"»\"");
    try check("text-overflow", "'marker string'", .{}, "\"marker string\"");
    try check("list-style-type", "symbols(cyclic '●')", .{}, "symbols(cyclic \"●\")");
    try check("outline", "4px dotted blue", .{}, "rgb(0, 0, 255) dotted 4px");
    try check("outline", "solid 1em #b41", .{}, "rgb(187, 68, 17) solid 16px");
    try std.testing.expectEqual(Status.unsupported, computed("outline", "blue", .{}).status);
}

test "indexed environment lookups preserve supplied scalar values and exact fallback semantics" {
    const context: Context = .{ .safe_area_css_px = .{ 13, 7, 3, 5 } };
    try check("margin-left", "calc(100px + env(safe-area-inset-top, 50px))", context, "113px");
    try check("margin-left", "calc(100px + env(safe-area-inset-top 0, 50px))", context, "150px");
    try check("margin-left", "calc(100px + env(safe-area-inset-top 0 0, 50px))", context, "150px");
    try check("margin-left", "calc(100px + env(safe-area-inset-top 0))", context, "0px");
    try check("margin-left", "env(unknown 0 1, env(safe-area-inset-left))", context, "5px");
    try std.testing.expectEqual(Status.unsupported, computed("margin-left", "env(safe-area-inset-top)", .{}).status);
}

test "computed line height freezes percentages but inherits unitless factors" {
    const setup = [_]Declaration{
        .{ .selector = "body", .property = "font-size", .value = "40px" },
        .{ .selector = "#target", .property = "font-size", .value = "20px" },
        .{ .selector = "body", .property = "line-height", .value = "calc(1.5 + .5)" },
    };
    try check("line-height", "inherit", .{ .setup = &setup }, "40px");
    var percent = setup;
    percent[2].value = "calc(100% + 5px)";
    try check("line-height", "inherit", .{ .setup = &percent }, "45px");
    try check("line-height", "calc(5px - 1em)", .{ .setup = &setup }, "0px");
    try check("line-height", ".5%", .{ .setup = &setup }, "0px");
    try check("line-height", "137.5%", .{ .setup = &setup }, "27.4px");
    try check("line-height", "calc(.5%)", .{ .setup = &setup }, "0px");
    try check("line-height", "calc(.5% + 0px)", .{ .setup = &setup }, "0.1px");
    try check("line-height", "min(137.5%, 200%)", .{ .setup = &setup }, "27.4px");
    try check("line-height", "normal", .{ .setup = &setup }, "normal");
    try std.testing.expectEqual(Status.invalid, computed("line-height", "-.1", .{}).status);
}

test "container CSSOM initial and inherit do not turn noninherited declarations into inherited ones" {
    const ctx: Context = .{ .setup = &.{.{ .selector = "body", .property = "container", .value = "Parent / size" }} };
    try check("container", "inherit", ctx, "Parent / size");
    try check("container", "unset", ctx, "none");
    try check("container-type", "scroll-state size", .{}, "size scroll-state");
    try check("container-name", "\\!Query FoO", .{}, "\\!Query FoO");
}

test "font stretch computes keywords and contextual percentages on an explicit query container" {
    const a: Context = .{ .target_parent = "container", .target_ancestry = &.{"container"}, .setup = &.{
        .{ .selector = "#container", .property = "container-type", .value = "inline-size" },
        .{ .selector = "#container", .property = "width", .value = "100px" },
        .{ .selector = "#container", .property = "font-stretch", .value = "extra-condensed" },
    } };
    try check("font-stretch", "inherit", a, "62.5%");
    try check("font-stretch", "calc(-50%)", .{}, "0%");
    try check("font-stretch", "calc(100% + (5% * sign(2cqw - 10px)))", a, "95%");
}

test "overscroll computed values retain explicit physical and logical axes" {
    try check("overscroll-behavior", "contain none", .{}, "contain none");
    try check("overscroll-behavior", "chain chain", .{}, "chain");
    try check("overscroll-behavior-inline", "initial", .{}, "auto");
    try check("overscroll-behavior-block", "none", .{}, "none");
    const mixed: Context = .{ .setup = &.{.{ .selector = "#target", .property = "overscroll-behavior-inline", .value = "none" }} };
    try std.testing.expectEqual(Status.unsupported, computed("overscroll-behavior-x", "contain", mixed).status);
}

test "outline lengths use signed CSS-pixel snapping independent of the paint style" {
    const c: Context = .{ .setup = &.{
        .{ .selector = "body", .property = "outline-width", .value = "4.9px" },
        .{ .selector = "body", .property = "outline-offset", .value = "-3.9px" },
        .{ .selector = "#target", .property = "font-size", .value = "40px" },
        .{ .selector = "#target", .property = "outline-style", .value = "none" },
        .{ .selector = "#target", .property = "border-left-width", .value = "7px" },
    } };
    const width: Context = .{ .setup = &.{ c.setup[0], c.setup[2], c.setup[3], c.setup[4] } };
    const offset: Context = .{ .setup = &.{ c.setup[1], c.setup[2], c.setup[3], c.setup[4] } };
    try check("outline-width", "inherit", width, "4px");
    try check("outline-width", "0.01px", width, "1px");
    try check("outline-width", "calc(0.5em + 0.99px)", width, "20px");
    try check("outline-width", "calc(10px - 0.5em)", width, "0px");
    try check("outline-width", "initial", width, "3px");
    try check("outline-offset", "inherit", offset, "-3px");
    try check("outline-offset", "-0.01px", offset, "-1px");
    try check("outline-offset", "calc(0.1px - 0.5em)", offset, "-19px");
    try check("outline-offset", "initial", offset, "0px");
    try check("outline", "0.2px dotted blue", .{}, "rgb(0, 0, 255) dotted 1px");
    try std.testing.expectEqual(Status.invalid, computed("outline-width", "-1px", width).status);
    try std.testing.expectEqual(Status.invalid, computed("outline-offset", "calc(5px + 0%)", offset).status);
    try std.testing.expectEqual(Status.unsupported, computed("outline-width", "2px", .{ .setup = &.{
        .{ .selector = "#target", .property = "zoom", .value = "2" },
    } }).status);
}

test "shadow lengths compute on the declaring node and current color resolves on the exposed node" {
    const c: Context = .{ .target_parent = "container", .target_ancestry = &.{"container"}, .setup = &.{
        .{ .selector = "#container", .property = "font-size", .value = "20px" },
        .{ .selector = "#container", .property = "text-shadow", .value = "1em -2em" },
        .{ .selector = "#target", .property = "color", .value = "blue" },
    } };
    try check("text-shadow", "inherit", c, "rgb(0, 0, 255) 20px -40px 0px");
    try check("box-shadow", "1px 2px inset, red -3px 4px calc(1px - 5px) -2px", .{}, "rgb(0, 0, 0) 1px 2px 0px 0px inset, rgb(255, 0, 0) -3px 4px 0px -2px");
    try std.testing.expectEqual(Status.invalid, computed("box-shadow", "1px 2px -3px", .{}).status);
    try std.testing.expectEqual(Status.invalid, computed("box-shadow", "10% 0", .{}).status);
}

test "ordinary direct block resolves percentage margins and padding from real parent content width" {
    const cx: Context = .{ .target_parent = "parent", .target_ancestry = &.{"parent"}, .ordinary_flow_parent_tag = .div, .setup = &.{
        .{ .selector = "#parent", .property = "width", .value = "200px" },
        .{ .selector = "#target", .property = "width", .value = "0px" },
        .{ .selector = "#target", .property = "font-size", .value = "40px" },
    } };
    try check("margin", "30%", cx, "60px");
    try check("margin-top", "calc(10% - 0.25em)", cx, "10px");
    try check("padding", "5% 10%", cx, "10px 20px");
    var no_parent = cx;
    no_parent.ordinary_flow_parent_tag = null;
    try std.testing.expectEqual(Status.unsupported, computed("margin", "30%", no_parent).status);
    var wrong_basis = cx;
    wrong_basis.setup = &.{.{ .selector = "#target", .property = "width", .value = "200px" }};
    try std.testing.expectEqual(Status.unsupported, computed("margin", "30%", wrong_basis).status);
    try std.testing.expectEqual(Status.unsupported, computed("margin", "auto", cx).status);
}

test "decoration computes color at the queried descendant and serializes actual shorthand components" {
    const c: Context = .{ .target_parent = "container", .target_ancestry = &.{"container"}, .setup = &.{
        .{ .selector = "#container", .property = "color", .value = "red" },
        .{ .selector = "#container", .property = "text-decoration-color", .value = "currentcolor" },
        .{ .selector = "#target", .property = "color", .value = "lime" },
    } };
    try check("text-decoration-color", "inherit", c, "rgb(0, 255, 0)");
    try check("text-decoration", "underline red from-font", .{}, "underline from-font rgb(255, 0, 0)");
    try check("text-decoration", "underline calc(0.5em + 2px) dashed currentcolor", .{}, "underline 10px dashed");
}

test "emphasis caches real color and style components with the target currentcolor" {
    try check("text-emphasis", "'*'", .{}, "\"*\" rgb(0, 0, 0)");
    const c: Context = .{ .target_parent = "container", .target_ancestry = &.{"container"}, .setup = &.{
        .{ .selector = "#container", .property = "text-emphasis", .value = "open sesame" },
        .{ .selector = "#target", .property = "color", .value = "lime" },
    } };
    try check("text-emphasis", "inherit", c, "open sesame rgb(0, 255, 0)");
}

test "border color computes each side before equivalent shorthand folding" {
    const context: Context = .{
        .setup = &.{.{ .selector = "#target", .property = "color", .value = "lime" }},
        .inline_history = &.{
            .{ .property = "border-inline-start-color", .value = "blue" },
            .{ .property = "border-color", .value = "red blue yellow" },
        },
    };
    try check("border-color", "currentcolor red lime red", context, "rgb(0, 255, 0) rgb(255, 0, 0)");
    try check("border-block-color", "currentcolor lime", context, "rgb(0, 255, 0)");
    try check("border-inline-color", "transparent rgb(1, 2, 3)", context, "rgba(0, 0, 0, 0) rgb(1, 2, 3)");
    try check("border-inline-end-color", "CurrentColor", context, "rgb(0, 255, 0)");
    try check("border-left-color", "color-mix(in srgb, currentcolor, red)", context, "color(srgb 0.5 0.5 0)");
    try std.testing.expectEqual(.unsupported, computed("border-left-color", "red", .{
        .inline_history = &.{.{ .property = "border", .value = "solid blue" }},
    }).status);
    try std.testing.expectEqual(.invalid, computed("border-inline-color", "red green blue", context).status);
    try std.testing.expectEqual(.invalid, computed("border-color", "red currentcolor potato", context).status);
    try std.testing.expectEqual(.unsupported, computed("border-color", "red var(--unknown)", context).status);
    try std.testing.expectEqual(.unsupported, computed("border-color", "color-mix(in srgb, currentcolor, red)", context).status);
    try std.testing.expectEqual(.unsupported, computed("border-color", "red", .{
        .setup = &.{.{ .selector = "body", .property = "border", .value = "solid blue" }},
    }).status);
}

test "explicit border color inheritance defers currentcolor but does not inherit ordinary initial" {
    const context: Context = .{ .setup = &.{
        .{ .selector = "body", .property = "color", .value = "red" },
        .{ .selector = "body", .property = "border-color", .value = "currentcolor yellow currentcolor" },
        .{ .selector = "#target", .property = "color", .value = "green" },
    } };
    try check("border-color", "inherit", context, "rgb(0, 128, 0) rgb(255, 255, 0)");
    try check("border-color", "unset", context, "rgb(0, 128, 0)");
    try check("border-color", "initial", context, "rgb(0, 128, 0)");
}

test "computed tracks on non-grid nodes preserve symbolic structure and local lengths" {
    const ctx: Context = .{ .setup = &.{
        .{ .selector = "#target", .property = "display", .value = "block" },
        .{ .selector = "#target", .property = "height", .value = "17px" },
        .{ .selector = "#target", .property = "font-size", .value = "12px" },
    }, .inline_history = &.{
        .{ .property = "grid-template-rows", .value = "1px" },
        .{ .property = "grid-template-columns", .value = "1px 2px" },
    } };
    try check("grid-template-columns", "[a] 2em repeat(auto-fill, [Name] 50%) [q] 3px", ctx, "[a] 24px repeat(auto-fill, [Name] 50%) [q] 3px");
    try check("grid-template-rows", "repeat(1, [A B] 20% 2em)", ctx, "repeat(1, [A B] 20% 24px)");
    try check("grid-template-rows", "initial", ctx, "none");
    try std.testing.expectEqual(.invalid, computed("grid-template-columns", "repeat(auto-fill, auto)", ctx).status);
    try std.testing.expectEqual(.unsupported, computed("grid-template-columns", "subgrid [a]", ctx).status);
    try std.testing.expectEqual(.unsupported, computed("grid-template-columns", "10px", .{ .setup = &.{
        .{ .selector = "#target", .property = "display", .value = "grid" },
        .{ .selector = "#target", .property = "width", .value = "50px" },
    } }).status);
    try std.testing.expectEqual(.unsupported, computed("grid-template-columns", "10px", .{
        .inline_history = &.{.{ .property = "grid-template", .value = "1px / 2px" }},
    }).status);
}

test "empty real grid resolves and retains named used slots rather than guessing layout" {
    const ctx: Context = .{
        .target_empty_grid = true,
        .setup = &.{
            .{ .selector = "#target", .property = "display", .value = "grid" },
            .{ .selector = "#target", .property = "width", .value = "100px" },
            .{ .selector = "#target", .property = "font-size", .value = "10px" },
        },
    };
    try check("grid-template-columns", "[a] 1em [b] repeat(auto-fill, [c] 25% [d]) [e] 1em [f]", ctx, "[a] 10px [b c] 25px [d c] 25px [d c] 25px [d e] 10px [f]");
    try check("grid-template-columns", "[a] 1em [b] repeat(auto-fit, [c] 25% [d]) [e] 1em [f]", ctx, "[a] 10px [b c] 0px [d c] 0px [d c] 0px [d e] 10px [f]");
    try check("grid-template-columns", "[a] repeat(2, [b] 1em [c]) [d]", ctx, "[a b] 10px [c b] 10px [c d]");
    try check("grid-template-columns", "none", ctx, "none");
    try check("grid-template-columns", "repeat(calc(1 + 3 * sign(100em - 1px)), 150px)", ctx, "150px 150px 150px 150px");
    try check("grid-template-columns", "repeat(calc(1 - 3 * sign(100em - 1px)), 150px)", ctx, "150px");

    try std.testing.expectEqual(.unsupported, computed("grid-template-columns", "1fr", ctx).status);
    try std.testing.expectEqual(.unsupported, computed("grid-template-rows", "20%", ctx).status);
    var no_proof = ctx;
    no_proof.target_empty_grid = false;
    try std.testing.expectEqual(.unsupported, computed("grid-template-columns", "10px", no_proof).status);
}

test "single witnessed grid child contributes authored clamped measurements" {
    const ctx: Context = .{
        .single_grid_child = .{
            .width = .{ .preferred = "16px", .minimum = "32px", .maximum = "56px" },
            .height = .{ .preferred = "74px", .maximum = "64px" },
        },
        .setup = &.{
            .{ .selector = "#target", .property = "display", .value = "grid" },
            .{ .selector = "#target", .property = "width", .value = "64px" },
            .{ .selector = "#target", .property = "min-width", .value = "128px" },
            .{ .selector = "#target", .property = "height", .value = "128px" },
        },
    };
    try check("grid-template-columns", "repeat(2, minmax(16px, auto))", ctx, "72px 56px");
    try check("grid-template-columns", "repeat(auto-fit, [a] 25%) [z]", ctx, "[a] 32px [a] 0px [a] 0px [a] 0px [z]");
    try check("grid-template-columns", "20px repeat(auto-fit, 25%)", ctx, "20px 0px 0px 0px");
    try check("grid-template-columns", "minmax(16px, max-content) 96px", ctx, "32px 96px");
    try check("grid-template-rows", "fit-content(20%)", ctx, "64px");
    try check("grid-template-rows", "32px 1fr", ctx, "32px 96px");
    try check("grid-template-rows", "none", ctx, "128px");
}

test "positioned grid tracks retain signed leading slots and original line boundaries" {
    const setup: []const Declaration = &.{
        .{ .selector = "#target", .property = "display", .value = "grid" },
        .{ .selector = "#target", .property = "width", .value = "24px" },
        .{ .selector = "#target", .property = "height", .value = "20px" },
    };
    const before: Context = .{ .setup = setup, .positioned_grid_children = &.{.{
        .column_end = "1",
        .width = "36px",
    }} };
    try std.testing.expectEqualStrings("36px [l] 0px 0px [r]", computed("grid-template-columns", "[l] repeat(auto-fit, 10px) [r]", before).computed.slice());
    const after: Context = .{ .setup = setup, .positioned_grid_children = &.{.{
        .column_start = "3",
        .width = "11px",
    }} };
    try check("grid-template-columns", "10px", after, "10px 1.5px 12.5px");
    var bad = before;
    bad.positioned_grid_children = &.{.{ .column_end = "named-line" }};
    try std.testing.expectEqual(.unsupported, computed("grid-template-columns", "10px", bad).status);
}

test "computed non-grid template projects important longhands and local dimensions" {
    const r = computedGridShorthand("grid-template", .{ .setup = &.{
        .{ .selector = "#target", .property = "grid-template", .value = "\"test\" max-content / 2em", .important = true },
        .{ .selector = "#target", .property = "grid-template-rows", .value = "33px", .@"inline" = true },
        .{ .selector = "#target", .property = "font-size", .value = "7px" },
    } });
    try std.testing.expectEqual(Status.valid, r.status);
    try std.testing.expectEqualStrings("\"test\" max-content / 14px", r.computed.slice());
}

test "scoped scroll declarations expose each enumerable computed property" {
    for (scrollControlProperties()) |name| {
        const result = computed(name, "initial", .{});
        try std.testing.expect(result.computed_property_exposed);
        try std.testing.expectEqual(Status.valid, result.status);
    }
    try check("scroll-marker-group", "after", .{}, "after links");
    try check("scroll-marker-group", "before tabs", .{}, "before tabs");
    try std.testing.expectEqual(.invalid, computed("scroll-marker-group", "tabs before", .{}).status);
}

test "legacy display resolves independently of generated resize layout" {
    try check("display", "-webkit-inline-box", .{ .setup = &.{
        .{ .selector = "#target", .property = "-webkit-box-orient", .value = "block-axis" },
        .{ .selector = "#target", .property = "-webkit-line-clamp", .value = "3" },
    } }, "inline-block");
    const pseudo = computedPseudo("::after", "resize", "both", .{});
    try std.testing.expectEqual(Status.valid, pseudo.status);
    try std.testing.expectEqualStrings("both", pseudo.computed.slice());
}

test "logical readback chooses physical basis and intrinsic source according to writing mode" {
    const ctx: Context = .{
        .target_parent = "parent",
        .target_ancestry = &.{"parent"},
        .logical_flow = .{ .child = .{ .width = "20px", .height = "30px" } },
        .setup = &.{
            .{ .selector = "#parent", .property = "writing-mode", .value = "vertical-rl" },
            .{ .selector = "#parent", .property = "width", .value = "80px" },
            .{ .selector = "#parent", .property = "height", .value = "120px" },
        },
    };
    try check("inline-size", "auto", ctx, "120px");
    try check("block-size", "auto", ctx, "20px");
    try check("inline-size", "min-content", ctx, "30px");
    try check("block-size", "25%", ctx, "20px");
    try check("min-block-size", "auto", .{}, "0px");
    try check("min-inline-size", "auto", .{ .setup = &.{.{ .selector = "body", .property = "display", .value = "grid" }} }, "auto");
    try std.testing.expectEqual(Status.unsupported, computed("block-size", "auto", .{}).status);
}

test "logical border readback maps winning physical edge and gates hidden style independently" {
    const ctx: Context = .{ .setup = &.{
        .{ .selector = "#target", .property = "writing-mode", .value = "vertical-rl" },
        .{ .selector = "#target", .property = "direction", .value = "rtl" },
        .{ .selector = "#target", .property = "border-style", .value = "solid" },
        .{ .selector = "#target", .property = "border-width", .value = "1px 2px 3px 4px" },
        .{ .selector = "#target", .property = "border-bottom-width", .value = "7px", .important = true },
        .{ .selector = "#target", .property = "border-top-style", .value = "hidden" },
    } };
    const actual = computedBorderWidth("border-inline-width", ctx);
    try std.testing.expectEqual(Status.valid, actual.status);
    try std.testing.expectEqualStrings("7px 0px", actual.computed.slice());
    try check("border-inline-width", "4px 5px", ctx, "7px 0px");
    try check("border-block-width", "thin thick", ctx, "1px 5px");
}

test "source border style and color share sideways map and exact selector priority" {
    const ctx: Context = .{
        .border_target_class = "fixture",
        .setup = &.{
            .{ .selector = "#target", .property = "border-bottom-style", .value = "double" },
            .{ .selector = ".fixture", .property = "writing-mode", .value = "sideways-lr" },
            .{ .selector = ".fixture", .property = "border-inline-style", .value = "dotted dashed" },
            .{ .selector = ".fixture", .property = "color", .value = "red" },
            .{ .selector = ".fixture", .property = "border-inline-color", .value = "currentcolor blue" },
        },
    };
    const styles = computedBorder("border-inline-style", ctx);
    const colors = computedBorder("border-inline-color", ctx);
    try std.testing.expectEqual(Status.valid, styles.status);
    try std.testing.expectEqualStrings("double dashed", styles.computed.slice());
    try std.testing.expectEqual(Status.valid, colors.status);
    try std.testing.expectEqualStrings("rgb(255, 0, 0) rgb(0, 0, 255)", colors.computed.slice());
}
