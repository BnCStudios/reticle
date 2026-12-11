//! Extra computed declaration families that do not need an invented box.
//! Shorthand serialization expands to component vectors first, then uses
//! CSSOM's minimum equivalent spelling. Percentages stay symbolic by default.
const std = @import("std");
const V = @import("cssom_values.zig");
const Tokens = @import("visual_values.zig").Tokens;
const S = V.Serial;
const F = V.Fault;
const number = @import("font_length.zig").number;
pub const Descriptor = struct { initial: []const u8, inherited: bool = false };
const Group = enum { margin, padding, inset, border_style, scroll_margin, scroll_padding };
const Scope = enum { whole, pair, one };
const Box = struct { group: Group, scope: Scope };

fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
fn word(raw: []const u8, list: []const u8) ?[]const u8 {
    var it = std.mem.tokenizeScalar(u8, list, ' ');
    while (it.next()) |w| if (eq(raw, w)) return w;
    return null;
}
fn trim(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, " \t\r\n\x0c");
}
fn borderStyle(name: []const u8) ?Scope {
    if (eq(name, "border-style")) return .whole;
    if (word(name, "border-block-style border-inline-style") != null) return .pair;
    if (word(name, "border-top-style border-right-style border-bottom-style border-left-style border-block-start-style border-block-end-style border-inline-start-style border-inline-end-style") != null) return .one;
    return null;
}
fn boxKind(name: []const u8) ?Box {
    // Physical inset longhands use their own CSS property names; unlike
    // margin and padding, there are no inset-top etc. declarations.
    if (word(name, "top right bottom left") != null) return .{ .group = .inset, .scope = .one };
    if (borderStyle(name)) |scope| return .{ .group = .border_style, .scope = scope };
    const roots = [_]struct { []const u8, Group }{ .{ "scroll-margin", .scroll_margin }, .{ "scroll-padding", .scroll_padding }, .{ "margin", .margin }, .{ "padding", .padding }, .{ "inset", .inset } };
    for (roots) |entry| {
        const root = entry[0];
        if (name.len < root.len or !eq(name[0..root.len], root)) continue;
        if (name.len == root.len) return .{ .group = entry[1], .scope = .whole };
        const part = name[root.len..];
        if (word(part, "-block -inline") != null) return .{ .group = entry[1], .scope = .pair };
        if (word(part, "-top -right -bottom -left -block-start -block-end -inline-start -inline-end") != null) {
            if (entry[1] == .inset and word(part, "-top -right -bottom -left") != null) return null;
            return .{ .group = entry[1], .scope = .one };
        }
    }
    return null;
}
pub const StateGroup = enum { box_margin, box_padding, box_inset, scroll_margin, scroll_padding, border_radius, border_style, border_color, gap_paint_rule, overflow, grid, grid_tracks, text_decoration, text_emphasis };
fn borderColorScope(name: []const u8) ?Scope {
    if (eq(name, "border-color")) return .whole;
    if (word(name, "border-block-color border-inline-color") != null) return .pair;
    if (word(name, "border-top-color border-right-color border-bottom-color border-left-color border-block-start-color border-block-end-color border-inline-start-color border-inline-end-color") != null) return .one;
    return null;
}

pub fn borderColorShorthand(name: []const u8) bool {
    return switch (borderColorScope(name) orelse return false) {
        .one => false,
        .pair, .whole => true,
    };
}

pub fn isGridTemplateTrack(name: []const u8) bool {
    return word(name, "grid-template-columns grid-template-rows") != null;
}

pub fn stateGroup(name: []const u8) ?StateGroup {
    if (borderColorScope(name) != null) return .border_color;
    if (V.isGapPaintRule(name)) return .gap_paint_rule;
    if (word(name, "text-emphasis text-emphasis-style text-emphasis-color") != null)
        return .text_emphasis;
    if (word(name, "text-decoration text-decoration-line text-decoration-thickness text-decoration-style text-decoration-color") != null)
        return .text_decoration;
    if (radiusProperty(name)) return .border_radius;
    if (word(name, "overflow overflow-x overflow-y overflow-inline overflow-block") != null) return .overflow;
    if (V.gridPlacementName(name)) return .grid;
    if (isGridTemplateTrack(name)) return .grid_tracks;
    if (boxKind(name)) |b| return switch (b.group) {
        .margin => .box_margin,
        .padding => .box_padding,
        .inset => .box_inset,
        .border_style => .border_style,
        .scroll_margin => .scroll_margin,
        .scroll_padding => .scroll_padding,
    };
    return null;
}
pub fn needsContainingInline(name: []const u8) bool {
    const b = boxKind(name) orelse return false;
    return b.group == .margin or b.group == .padding;
}
pub const Inline = struct { property: []const u8, value: []const u8 };

pub fn incomingOverflow(name: []const u8, history: []const Inline) F![]const u8 {
    const horizontal = !eq(name, "overflow-y") and !eq(name, "overflow-block");
    var value: []const u8 = "visible";
    for (history) |d| {
        if (eq(d.property, "overflow")) {
            const parsed = try words(d.value);
            const t = parsed.slice();
            if (t.len > 2) return error.Unsupported;
            value = try overflowToken(t[if (horizontal) t.len - 1 else 0]);
        } else if (horizontal == (eq(d.property, "overflow-y") or eq(d.property, "overflow-block"))) {
            if (word(d.value, "inherit initial unset revert revert-layer") != null) return error.Unsupported;
            value = try overflowToken(d.value);
        }
    }
    return value;
}
fn radiusProperty(name: []const u8) bool {
    return word(name, "border-radius border-top-left-radius border-top-right-radius border-bottom-right-radius border-bottom-left-radius border-start-start-radius border-start-end-radius border-end-start-radius border-end-end-radius border-block-start-radius border-block-end-radius border-inline-start-radius border-inline-end-radius border-top-radius border-right-radius border-bottom-radius border-left-radius") != null;
}

const Entry = struct { prop: []const u8, initial: []const u8, words: []const u8, inherited: bool = false };
const enums = [_]Entry{
    .{ .prop = "image-orientation", .initial = "from-image", .words = "from-image none", .inherited = true },
    .{ .prop = "image-rendering", .initial = "auto", .words = "auto smooth high-quality crisp-edges pixelated -webkit-optimize-contrast", .inherited = true },
    .{ .prop = "clip-rule", .initial = "nonzero", .words = "nonzero evenodd", .inherited = true },
    .{ .prop = "mask-type", .initial = "luminance", .words = "alpha luminance", .inherited = false },
    .{ .prop = "content-visibility", .initial = "visible", .words = "visible auto hidden", .inherited = false },
    .{ .prop = "overlay", .initial = "none", .words = "none auto", .inherited = false },
    .{ .prop = "column-fill", .initial = "balance", .words = "auto balance balance-all", .inherited = false },
    .{ .prop = "column-span", .initial = "none", .words = "none all auto", .inherited = false },
    .{ .prop = "ruby-align", .initial = "space-around", .words = "start center space-between space-around", .inherited = true },
    .{ .prop = "ruby-merge", .initial = "separate", .words = "separate merge auto", .inherited = true },
    .{ .prop = "ruby-overhang", .initial = "auto", .words = "auto spaces none", .inherited = true },
    .{ .prop = "ruby-position", .initial = "over", .words = "over under inter-character", .inherited = true },
    .{ .prop = "font-synthesis-position", .initial = "auto", .words = "auto none", .inherited = true },
    .{ .prop = "font-synthesis-style", .initial = "auto", .words = "auto none oblique-only", .inherited = true },
    .{ .prop = "alignment-baseline", .initial = "baseline", .words = "baseline text-bottom alphabetic ideographic middle central mathematical hanging text-top" },
    .{ .prop = "baseline-source", .initial = "auto", .words = "auto first last" },
    .{ .prop = "dominant-baseline", .initial = "auto", .words = "auto text-bottom alphabetic ideographic middle central mathematical hanging text-top", .inherited = true },
    .{ .prop = "color-interpolation-filters", .initial = "linearrgb", .words = "auto srgb linearrgb", .inherited = true },
    .{ .prop = "block-step-align", .initial = "auto", .words = "auto center start end" },
    .{ .prop = "block-step-insert", .initial = "margin-box", .words = "margin-box padding-box content-box" },
    .{ .prop = "block-step-round", .initial = "up", .words = "up down nearest" },
    .{ .prop = "scroll-initial-target", .initial = "none", .words = "none nearest" },
    .{ .prop = "text-combine-upright", .initial = "none", .words = "none all", .inherited = true },
    .{ .prop = "word-wrap", .initial = "normal", .words = "normal break-word anywhere", .inherited = true },
};
pub const scroll_control_properties = [_][]const u8{
    "scroll-axis-lock", "scroll-marker-group", "scroll-target-group",
};

fn scrollControlInitial(name: []const u8) ?[]const u8 {
    for (scroll_control_properties, 0..) |prop, i|
        if (eq(name, prop)) return if (i == 0) "auto" else "none";
    return null;
}

pub fn descriptor(name: []const u8) ?Descriptor {
    if (scrollControlInitial(name)) |initial| return .{ .initial = initial };
    if (eq(name, "resize")) return .{ .initial = "none" };
    if (isGridTemplateTrack(name)) return .{ .initial = "none" };
    if (borderColorShorthand(name)) return .{ .initial = "currentcolor" };
    if (eq(name, "outline")) return .{ .initial = "0px none currentcolor" };
    if (eq(name, "outline-width")) return .{ .initial = "3px" };
    if (eq(name, "outline-offset")) return .{ .initial = "0px" };
    if (eq(name, "font-variant")) return .{ .initial = "normal", .inherited = true };
    if (eq(name, "content")) return .{ .initial = "normal" };
    if (eq(name, "list-style-image")) return .{ .initial = "none", .inherited = true };
    if (eq(name, "quotes")) return .{ .initial = "auto", .inherited = true };
    if (V.isFilterProperty(name) or eq(name, "background-image")) return .{ .initial = "none" };
    if (eq(name, "dynamic-range-limit")) return .{ .initial = "no-limit", .inherited = true };
    if (word(name, "position-try position-try-fallbacks") != null) return .{ .initial = "none" };
    if (eq(name, "initial-letter")) return .{ .initial = "normal" };
    if (word(name, "grid-auto-columns grid-auto-rows") != null) return .{ .initial = "auto" };
    if (word(name, "transition-timing-function animation-timing-function") != null) return .{ .initial = "ease" };
    if (eq(name, "tab-size")) return .{ .initial = "8", .inherited = true };
    if (eq(name, "flex")) return .{ .initial = "0 1 auto" };
    if (word(name, "max-width max-height max-inline-size max-block-size") != null) return .{ .initial = "none" };
    if (eq(name, "box-shadow")) return .{ .initial = "none" };
    if (eq(name, "text-shadow")) return .{ .initial = "none", .inherited = true };
    if (eq(name, "border-spacing")) return .{ .initial = "0px", .inherited = true };
    if (eq(name, "text-size-adjust")) return .{ .initial = "auto", .inherited = true };
    if (word(name, "text-fit counter-reset counter-set counter-increment") != null) return .{ .initial = "none" };
    if (word(name, "margin-trim view-transition-group") != null) return .{ .initial = "none" };
    if (eq(name, "scroll-marker-group")) return .{ .initial = "none" };
    if (eq(name, "offset-anchor") or eq(name, "offset-rotate")) return .{ .initial = "auto" };
    if (eq(name, "offset-position")) return .{ .initial = "normal" };
    if (eq(name, "offset-distance")) return .{ .initial = "0px" };
    if (word(name, "offset-path clip-path shape-outside") != null) return .{ .initial = "none" };
    if (word(name, "animation-name grid-template-areas text-box-trim white-space-trim") != null) return .{ .initial = "none", .inherited = eq(name, "white-space-trim") };
    if (word(name, "text-box-edge text-box block-step-align frame-sizing") != null)
        return .{ .initial = if (eq(name, "text-box")) "normal" else "auto", .inherited = eq(name, "text-box-edge") };
    if (eq(name, "block-step-round")) return .{ .initial = "up" };
    if (eq(name, "overflow-clip-margin")) return .{ .initial = "0px" };
    if (V.isTransformList(name) or word(name, "rotate scale translate perspective -webkit-perspective") != null) return .{ .initial = "none" };
    if (eq(name, "transform-box")) return .{ .initial = "view-box" };
    if (eq(name, "font-family")) return .{ .initial = "serif", .inherited = true };
    if (word(name, "font-feature-settings font-variation-settings") != null) return .{ .initial = "normal", .inherited = true };
    if (eq(name, "background-origin")) return .{ .initial = "padding-box" };
    if (word(name, "background-clip mask-origin mask-clip") != null) return .{ .initial = "border-box" };
    if (word(name, "background-repeat mask-repeat") != null) return .{ .initial = "repeat" };
    if (word(name, "background-size mask-size") != null) return .{ .initial = "auto" };
    if (word(name, "contain-intrinsic-size contain-intrinsic-width contain-intrinsic-height contain-intrinsic-inline-size contain-intrinsic-block-size") != null) return .{ .initial = "none" };
    if (word(name, "column-fill") != null) return .{ .initial = "balance" };
    if (word(name, "column-span column-wrap") != null) return .{ .initial = "auto" };
    if (word(name, "columns column-width column-height page") != null) return .{ .initial = "auto" };
    if (word(name, "contain") != null) return .{ .initial = "none" };
    if (word(name, "grid-auto-flow") != null) return .{ .initial = "row" };
    if (word(name, "shape-image-threshold") != null) return .{ .initial = "0" };
    if (word(name, "shape-margin") != null) return .{ .initial = "0px" };
    if (boxKind(name)) |b| return .{ .initial = switch (b.group) {
        .inset, .scroll_padding => "auto",
        .border_style => "none",
        else => "0px",
    } };
    if (radiusProperty(name)) return .{ .initial = "0px" };
    for (enums) |p| if (eq(name, p.prop)) return .{ .initial = p.initial, .inherited = p.inherited };
    if (word(name, "overflow overflow-x overflow-y overflow-inline overflow-block") != null) return .{ .initial = "visible" };
    if (V.gridPlacementName(name)) return .{ .initial = "auto" };
    if (word(name, "orphans widows") != null) return .{ .initial = "2", .inherited = true };
    if (eq(name, "reading-order")) return .{ .initial = "0" };
    if (eq(name, "column-count")) return .{ .initial = "auto" };
    if (eq(name, "flex-line-count")) return .{ .initial = "1" };
    if (eq(name, "hyphenate-limit-lines")) return .{ .initial = "no-limit", .inherited = true };
    if (eq(name, "hyphenate-limit-chars")) return .{ .initial = "auto", .inherited = true };
    if (eq(name, "baseline-shift")) return .{ .initial = "0px" };
    if (eq(name, "block-step-size") or eq(name, "block-step")) return .{ .initial = "none" };
    if (eq(name, "word-spacing")) return .{ .initial = "0px", .inherited = true };
    if (eq(name, "letter-spacing")) return .{ .initial = "normal", .inherited = true };
    if (word(name, "zoom aspect-ratio") != null) return .{ .initial = if (eq(name, "zoom")) "1" else "auto" };
    if (eq(name, "text-autospace-size")) return .{ .initial = "0.125", .inherited = true };
    if (eq(name, "border-image-repeat")) return .{ .initial = "stretch" };
    if (eq(name, "border-image-width")) return .{ .initial = "1" };
    if (eq(name, "border-image-outset")) return .{ .initial = "0" };
    if (eq(name, "border-image-slice")) return .{ .initial = "100%" };
    if (eq(name, "font-size-adjust")) return .{ .initial = "none", .inherited = true };
    if (eq(name, "mask-repeat")) return .{ .initial = "repeat" };
    if (eq(name, "mask-mode")) return .{ .initial = "match-source" };
    if (eq(name, "mask-composite")) return .{ .initial = "add" };
    if (eq(name, "word-space-transform")) return .{ .initial = "none", .inherited = true };
    if (eq(name, "text-decoration")) return .{ .initial = "none" };
    if (eq(name, "text-decoration-skip-spaces")) return .{ .initial = "none" };
    if (eq(name, "text-emphasis")) return .{ .initial = "none currentcolor", .inherited = true };
    if (eq(name, "text-emphasis-position")) return .{ .initial = "over", .inherited = true };
    if (eq(name, "text-emphasis-style")) return .{ .initial = "none", .inherited = true };
    if (V.isTransformOrigin(name) or eq(name, "object-position")) return .{ .initial = "50% 50%" };
    if (eq(name, "animation-range-start") or eq(name, "animation-range-end")) return .{ .initial = "normal" };
    if (eq(name, "transition-property")) return .{ .initial = "all" };
    if (eq(name, "will-change")) return .{ .initial = "auto" };
    if (word(name, "view-transition-name view-transition-class") != null) return .{ .initial = "none" };
    if (eq(name, "font-language-override") or eq(name, "font-palette")) return .{ .initial = "normal", .inherited = true };
    if (eq(name, "hyphenate-character")) return .{ .initial = "auto", .inherited = true };
    return null;
}
const Parts = struct {
    parts: [16][]const u8 = undefined,
    count: usize = 0,
    fn slice(self: *const Parts) []const []const u8 {
        return self.parts[0..self.count];
    }
};
fn words(raw: []const u8) F!Parts {
    var tokenizer: Tokens = .{ .raw = raw };
    var out: Parts = .{};
    while (tokenizer.next() catch return error.Unsupported) |part| {
        if (out.count == out.parts.len) return error.Unsupported;
        out.parts[out.count] = part;
        out.count += 1;
    }
    if (out.count == 0) return error.Invalid;
    return out;
}
fn append(out: *S, part: []const u8, sep: []const u8) F!void {
    if (out.len != 0) try out.add(sep);
    try out.add(part);
}
fn numberSerial(n: f64) F!S {
    var out: S = .{};
    try out.num(n);
    return out;
}
fn len(raw: []const u8, c: V.LengthContext, nonnegative: bool, allow_percent: bool, basis: ?f64) F!S {
    const value = try V.resolveLength(raw, c, nonnegative, basis);
    if (!allow_percent and std.mem.indexOfScalar(u8, value.slice(), '%') != null) return error.Invalid;
    return value;
}
fn quad(v: []const S) [4]S {
    return .{ v[0], if (v.len >= 2) v[1] else v[0], if (v.len >= 3) v[2] else v[0], if (v.len >= 4) v[3] else if (v.len >= 2) v[1] else v[0] };
}
fn qlength(q: [4]S) usize {
    if (!eq(q[1].slice(), q[3].slice())) return 4;
    if (!eq(q[0].slice(), q[2].slice())) return 3;
    if (!eq(q[0].slice(), q[1].slice())) return 2;
    return 1;
}
fn quadTo(out: *S, q: [4]S) F!void {
    for (q[0..qlength(q)]) |a| try append(out, a.slice(), " ");
}
fn serializedQuad(q: [4]S) F!S {
    var out: S = .{};
    try quadTo(&out, q);
    return out;
}
fn pair(a: S, b: S) F!S {
    var out = a;
    if (!eq(a.slice(), b.slice())) try append(&out, b.slice(), " ");
    return out;
}
/// Resolve each color component before finding the minimum shorthand.
/// The requested setter writes the exact physical or logical components
/// it later serializes, so no geometric axis substitution is needed.
pub fn borderColorValue(name: []const u8, raw: []const u8, c: V.LengthContext, resolve_current: bool) F!S {
    const scope = borderColorScope(name) orelse return error.Unsupported;
    const pieces = try words(raw);
    const parts = pieces.slice();
    if (parts.len > switch (scope) {
        .one => @as(usize, 1),
        .pair => 2,
        .whole => 4,
    }) return error.Invalid;
    const colors = @import("color_cssom.zig");
    var values: [4]S = undefined;
    for (parts, 0..) |token, i| {
        if (eq(token, "currentcolor")) {
            // Preserve a bare currentcolor through explicit inherit.
            values[i] = try V.one(if (resolve_current) c.current_color orelse return error.Unsupported else "currentcolor");
            continue;
        }
        // Dependency-bearing expressions need a separate symbolic
        // evaluator on the exposed element. Do not freeze them here.
        for (0..token.len) |offset| {
            if (std.ascii.startsWithIgnoreCase(token[offset..], "currentcolor")) return error.Unsupported;
        }
        values[i] = switch (colors.computed(token, .{
            .current = c.current_color,
            .font_px = c.em,
            .scheme = c.filter_color_scheme,
        })) {
            .valid => |value| try V.one(value.slice()),
            .invalid => return error.Invalid,
            .unsupported => return error.Unsupported,
        };
    }
    return switch (scope) {
        .one => values[0],
        .pair => pair(values[0], if (parts.len == 2) values[1] else values[0]),
        .whole => serializedQuad(quad(values[0..parts.len])),
    };
}

fn boxValue(b: Box, raw: []const u8, c: V.LengthContext, basis: ?f64) F!S {
    const parsed = try words(raw);
    const vals = parsed.slice();
    if (vals.len > switch (b.scope) {
        .whole => @as(usize, 4),
        .pair => 2,
        .one => 1,
    }) return error.Invalid;
    var results: [4]S = undefined;
    for (vals, 0..) |token, i| {
        const keywords = switch (b.group) {
            .margin, .inset, .scroll_padding => "auto",
            .border_style => "none hidden dotted dashed solid double groove ridge inset outset",
            else => "",
        };
        if (word(token, keywords)) |w| {
            if (b.group == .margin and basis != null) return error.Unsupported;
            results[i] = try V.one(w);
        } else if (b.group == .border_style) return error.Invalid else {
            const in_flow = b.group == .margin or b.group == .padding;
            const n = try len(token, c, b.group == .padding or b.group == .scroll_padding, b.group != .scroll_margin, if (in_flow) basis else null);
            if (in_flow and basis == null and std.mem.indexOfScalar(u8, n.slice(), '%') != null) return error.Unsupported;
            results[i] = n;
        }
    }
    return switch (b.scope) {
        .one => results[0],
        .pair => pair(results[0], if (vals.len == 2) results[1] else results[0]),
        .whole => serializedQuad(quad(results[0..vals.len])),
    };
}

fn slash(raw: []const u8) F!?usize {
    var depth: usize = 0;
    for (raw, 0..) |c, i| {
        if (c == '(') depth += 1;
        if (c == ')') {
            if (depth == 0) return error.Invalid;
            depth -= 1;
        }
        if (c == '/' and depth == 0) return i;
    }
    if (depth != 0) return error.Invalid;
    return null;
}
fn rays(raw: []const u8, c: V.LengthContext, limit: usize) F![4]S {
    const parsed = try words(raw);
    const t = parsed.slice();
    if (t.len > limit) return error.Invalid;
    var r: [4]S = undefined;
    for (t, 0..) |a, i| r[i] = try len(a, c, true, true, null);
    return quad(r[0..t.len]);
}
fn radius(raw: []const u8, shorthand: bool, c: V.LengthContext) F!S {
    const delim = try slash(raw);
    if (!shorthand) {
        if (delim != null) return error.Invalid;
        const parsed = try words(raw);
        const vals = parsed.slice();
        if (vals.len > 2) return error.Invalid;
        return pair(try len(vals[0], c, true, true, null), try len(vals[vals.len - 1], c, true, true, null));
    }
    const horizontal = try rays(if (delim) |i| raw[0..i] else raw, c, 4);
    if (delim) |i| {
        const vertical = try rays(raw[i + 1 ..], c, 4);
        var out = try serializedQuad(horizontal);
        for (horizontal, vertical) |h, v| if (!eq(h.slice(), v.slice())) {
            try out.add(" / ");
            const suffix = try serializedQuad(vertical);
            try out.add(suffix.slice());
            break;
        };
        return out;
    }
    return serializedQuad(horizontal);
}
fn overflowToken(raw: []const u8) F![]const u8 {
    if (eq(raw, "overlay")) return "auto";
    return word(raw, "visible hidden clip scroll auto") orelse error.Invalid;
}
fn overflowPair(a: []const u8, b: []const u8) [2][]const u8 {
    // A clip axis remains non-scrollable even when its companion scrolls.
    return .{
        if (eq(a, "visible") and !eq(b, "visible") and !eq(b, "clip")) "auto" else a,
        if (eq(b, "visible") and !eq(a, "visible") and !eq(a, "clip")) "auto" else b,
    };
}
pub fn overflowValue(name: []const u8, raw: []const u8, cross: []const u8) F!S {
    const parsed = try words(raw);
    const t = parsed.slice();
    if (eq(name, "overflow")) {
        if (t.len > 2) return error.Invalid;
        const a = try overflowToken(t[0]);
        const b = try overflowToken(t[t.len - 1]);
        const axes = overflowPair(a, b);
        return pair(try V.one(axes[0]), try V.one(axes[1]));
    }
    if (t.len != 1) return error.Invalid;
    const a = try overflowToken(t[0]);
    return V.one(overflowPair(a, cross)[0]);
}

const Span = struct {
    raw: []const u8,
    sep: u8,
    position: usize = 0,
    done: bool = false,
    fn next(it: *Span) F!?[]const u8 {
        if (it.done) return null;
        var depth: u8 = 0;
        var quote: u8 = 0;
        const start = it.position;
        while (it.position < it.raw.len) : (it.position += 1) {
            const ch = it.raw[it.position];
            if (ch == '\\') {
                it.position += 1;
                if (it.position == it.raw.len) return error.Unsupported;
                continue;
            }
            if (quote != 0) {
                if (ch == quote) quote = 0;
                continue;
            }
            if (ch == '"' or ch == '\'') {
                quote = ch;
                continue;
            }
            if (ch == '(') {
                if (depth == 12) return error.Unsupported;
                depth += 1;
                continue;
            }
            if (ch == ')') {
                if (depth == 0) return error.Invalid;
                depth -= 1;
                continue;
            }
            if (depth == 0 and ch == it.sep) {
                defer it.position += 1;
                return trim(it.raw[start..it.position]);
            }
        }
        if (quote != 0 or depth != 0) return error.Invalid;
        it.done = true;
        return trim(it.raw[start..]);
    }
};
fn decimalInteger(raw: []const u8, c: V.LengthContext) F!f64 {
    if (std.mem.indexOfScalar(u8, raw, '(') != null) return @floor(try V.integerMath(raw, c) + 0.5);
    if (raw.len == 0 or std.mem.indexOfAny(u8, raw, ".eE") != null) return error.Invalid;
    const n = number(raw) orelse return error.Unsupported;
    if (@trunc(n) != n) return error.Invalid;
    return n;
}
fn intValue(raw: []const u8, c: V.LengthContext, keyword: []const u8, min: f64) F!S {
    if (word(raw, keyword)) |k| return V.one(k);
    const n = try decimalInteger(raw, c);
    if (n < min and std.mem.indexOfScalar(u8, raw, '(') == null) return error.Invalid;
    return numberSerial(std.math.clamp(n, min, 2147483647));
}
fn identifier(raw: []const u8) bool {
    if (raw.len == 0 or !std.unicode.utf8ValidateSlice(raw)) return false;
    const first = raw[0];
    if (!(std.ascii.isAlphabetic(first) or first == '_' or first == '-' or first >= 128)) return false;
    if (first == '-' and (raw.len < 2 or std.ascii.isDigit(raw[1]))) return false;
    for (raw[1..]) |ch| if (!(std.ascii.isAlphanumeric(ch) or ch == '-' or ch == '_' or ch >= 128)) return false;
    return true;
}
fn plainList(raw: []const u8, lexicon: []const u8, allow_custom: bool, exclusive: []const u8) F!S {
    var spans: Span = .{ .raw = raw, .sep = ',' };
    var n: usize = 0;
    var out: S = .{};
    while (try spans.next()) |part| {
        const key = word(part, lexicon) orelse b: {
            if (!allow_custom or !identifier(part) or word(part, "initial inherit unset revert revert-layer default") != null) return error.Unsupported;
            break :b part;
        };
        if (n == 16) return error.Unsupported;
        if (word(key, exclusive) != null and (n > 0 or !spans.done)) return error.Invalid;
        try append(&out, key, ", ");
        n += 1;
    }
    return out;
}
fn ordered(raw: []const u8, ordered_tokens: []const []const u8, bare: []const u8, limit: usize) F!S {
    if (word(raw, bare)) |w| return V.one(w);
    const parsed = try words(raw);
    const t = parsed.slice();
    if (t.len > limit) return error.Invalid;
    var mask: u16 = 0;
    for (t) |part| {
        for (ordered_tokens, 0..) |tok, i| {
            if (eq(tok, part)) {
                const bit = @as(u16, 1) << @intCast(i);
                if (mask & bit != 0) return error.Invalid;
                mask |= bit;
                break;
            }
        } else return error.Unsupported;
    }
    var out: S = .{};
    for (ordered_tokens, 0..) |tok, i| if (mask & (@as(u16, 1) << @intCast(i)) != 0) try append(&out, tok, " ");
    return out;
}
fn function(raw: []const u8, name: []const u8) ?[]const u8 {
    if (raw.len <= name.len + 2 or raw[name.len] != '(' or raw[raw.len - 1] != ')' or !eq(raw[0..name.len], name)) return null;
    return raw[name.len + 1 .. raw.len - 1];
}
fn ratioNumerator(raw: []const u8, c: V.LengthContext) F!f64 {
    if (function(raw, "sign")) |arg| return V.signedContextFactor(arg, c);
    return V.numeric(raw, c);
}
fn ratio(raw: []const u8, c: V.LengthContext) F!S {
    if (eq(raw, "auto")) return V.one("auto");
    const lead_auto = raw.len >= 5 and eq(raw[0..4], "auto") and std.ascii.isWhitespace(raw[4]);
    const tail_auto = raw.len >= 5 and eq(raw[raw.len - 4 ..], "auto") and std.ascii.isWhitespace(raw[raw.len - 5]);
    if (lead_auto and tail_auto) return error.Invalid;
    const expr = if (lead_auto) trim(raw[5..]) else if (tail_auto) trim(raw[0 .. raw.len - 4]) else raw;
    var list: Span = .{ .raw = expr, .sep = '/' };
    const lhs = (try list.next()) orelse return error.Invalid;
    const rhs = try list.next();
    if ((try list.next()) != null) return error.Invalid;
    const a = try ratioNumerator(lhs, c);
    const b = if (rhs) |r| try ratioNumerator(r, c) else 1;
    if (a < 0 or b < 0) return error.Invalid;
    var out: S = .{};
    if (lead_auto or tail_auto) try out.add("auto ");
    try out.num(a);
    try out.add(" / ");
    try out.num(b);
    return out;
}
fn repeatPair(raw: []const u8, mask: bool) F!S {
    const parsed = try words(raw);
    const t = parsed.slice();
    if (t.len > 2) return error.Invalid;
    if (mask and t.len == 1 and word(t[0], "repeat-x repeat-y") != null) return V.one(word(t[0], "repeat-x repeat-y").?);
    const lexicon = if (mask) "repeat space round no-repeat" else "stretch repeat round space";
    const a = word(t[0], lexicon) orelse return error.Invalid;
    const b = word(t[t.len - 1], lexicon) orelse return error.Invalid;
    if (mask and eq(a, "repeat") and eq(b, "no-repeat")) return V.one("repeat-x");
    if (mask and eq(b, "repeat") and eq(a, "no-repeat")) return V.one("repeat-y");
    return pair(try V.one(a), try V.one(b));
}
fn repeatList(raw: []const u8) F!S {
    var list: Span = .{ .raw = raw, .sep = ',' };
    var out: S = .{};
    while (try list.next()) |p| {
        const r = try repeatPair(p, true);
        try append(&out, r.slice(), ", ");
    }
    return out;
}
fn rangeList(raw: []const u8, c: V.LengthContext, end: bool) F!S {
    var list: Span = .{ .raw = raw, .sep = ',' };
    var out: S = .{};
    while (try list.next()) |part| {
        var entry: S = .{};
        const parsed = try words(part);
        const t = parsed.slice();
        if (t.len > 2) return error.Unsupported;
        if (t.len == 1 and eq(t[0], "normal")) entry = try V.one("normal") else {
            const named = word(t[0], "cover contain entry exit entry-crossing exit-crossing scroll");
            if (named) |nm| {
                entry = try V.one(nm);
                if (t.len == 2) {
                    const d = try len(t[1], c, false, true, null);
                    if (!eq(d.slice(), if (end) "100%" else "0%")) try append(&entry, d.slice(), " ");
                }
            } else {
                if (t.len != 1) return error.Unsupported;
                entry = try len(t[0], c, false, true, null);
            }
        }
        try append(&out, entry.slice(), ", ");
    }
    return out;
}

fn hyphenChars(raw: []const u8, c: V.LengthContext) F!S {
    const parsed = try words(raw);
    const t = parsed.slice();
    if (t.len > 3) return error.Invalid;
    const first = try intValue(t[0], c, "auto", 0);
    if (t.len == 1) return first;
    const second = try intValue(t[1], c, "auto", 0);
    const third = if (t.len == 3) try intValue(t[2], c, "auto", 0) else second;
    var out = first;
    if (eq(first.slice(), "auto") and eq(second.slice(), "auto") and eq(third.slice(), "auto")) return out;
    try append(&out, second.slice(), " ");
    if (!eq(second.slice(), third.slice())) try append(&out, third.slice(), " ");
    return out;
}
fn emphasis(raw: []const u8, position: bool, vertical_writing: bool) F!S {
    if (position) {
        if (eq(raw, "auto")) return V.one("auto");
        const parsed = try words(raw);
        const t = parsed.slice();
        if (t.len > 2) return error.Invalid;
        var vertical: ?[]const u8 = null;
        var horizontal: ?[]const u8 = null;
        for (t) |tok| {
            if (word(tok, "over under")) |w| {
                if (vertical != null) return error.Invalid;
                vertical = w;
            } else if (word(tok, "right left")) |w| {
                if (horizontal != null) return error.Invalid;
                horizontal = w;
            } else return error.Invalid;
        }
        var s = try V.one(vertical orelse return error.Invalid);
        if (horizontal) |h| if (eq(h, "left")) try append(&s, h, " ");
        return s;
    }
    if (eq(raw, "none")) return V.one("none");
    if (raw.len >= 2 and raw[0] == '"' and raw[raw.len - 1] == '"') return stringLiteral(raw);
    const parsed = try words(raw);
    const t = parsed.slice();
    if (t.len > 2) return error.Invalid;
    var fill: ?[]const u8 = null;
    var mark: ?[]const u8 = null;
    for (t) |tok| {
        if (word(tok, "filled open")) |w| {
            if (fill != null) return error.Invalid;
            fill = w;
        } else if (word(tok, "dot circle double-circle triangle sesame")) |w| {
            if (mark != null) return error.Invalid;
            mark = w;
        } else return error.Invalid;
    }
    const shape = mark orelse if (vertical_writing) "sesame" else "circle";
    var s: S = .{};
    if (fill) |f| if (eq(f, "open")) try s.add("open ");
    try s.add(shape);
    return s;
}
/// Native style and color components. Preserve the contextual color token
/// until the queried element so inherited emphasis uses the actual child ink.
pub fn emphasisShorthand(raw: []const u8, c: V.LengthContext, resolve_current: bool) F!S {
    const parsed = try words(raw);
    var style = try V.one("none");
    var color = try V.one("currentcolor");
    var style_raw: S = .{};
    var seen_color = false;
    for (parsed.slice()) |item| {
        if (word(item, "none filled open dot circle double-circle triangle sesame") != null or
            (item.len > 0 and (item[0] == '"' or item[0] == '\'')))
        {
            if (style_raw.len != 0) try style_raw.add(" ");
            try style_raw.add(item);
        } else {
            if (seen_color) return error.Invalid;
            seen_color = true;
            if (!eq(item, "currentcolor")) {
                const colors = @import("color_cssom.zig");
                color = switch (colors.computed(item, .{
                    .current = c.current_color,
                    .font_px = c.em,
                    .scheme = c.filter_color_scheme,
                })) {
                    .valid => |v| try V.one(v.slice()),
                    .invalid => return error.Invalid,
                    .unsupported => return error.Unsupported,
                };
            }
        }
    }
    if (style_raw.len != 0) {
        const t = style_raw.slice();
        // The pinned horizontal shorthand serializes implicit filled as
        // dot, while CSS Text Decoration specifies circle. Don't silently
        // turn that unresolved interoperability boundary into a mark.
        if (!c.vertical_writing and word(t, "filled open") != null) return error.Unsupported;
        style = if (t[0] == '\'' or t[0] == '"') try stringLiteral(t) else try emphasis(t, false, c.vertical_writing);
    }
    if (resolve_current and eq(color.slice(), "currentcolor"))
        color = try V.one(c.current_color orelse "rgb(0, 0, 0)");
    try append(&style, color.slice(), " ");
    return style;
}

fn stringLiteral(raw: []const u8) F!S {
    if (raw.len < 2 or (raw[0] != '"' and raw[0] != '\'') or raw[raw.len - 1] != raw[0]) return error.Unsupported;
    var out = try V.one("\"");
    var i: usize = 1;
    while (i < raw.len - 1) {
        const ch = raw[i];
        i += 1;
        if (ch == 0 or ch == '\r' or ch == '\n' or ch == '\x0c' or ch == raw[0]) return error.Invalid;
        if (ch != '\\') {
            if (ch == '"') try out.add("\\");
            try out.add(&.{ch});
            continue;
        }
        if (i == raw.len - 1) return error.Invalid;
        const start = i;
        while (i < raw.len - 1 and i - start < 6 and std.ascii.isHex(raw[i])) i += 1;
        if (i == start) {
            const escaped = raw[i];
            i += 1;
            if (escaped == '"' or escaped == '\\') try out.add("\\");
            if (escaped == '\r' or escaped == '\n' or escaped == '\x0c') return error.Unsupported;
            try out.add(&.{escaped});
            continue;
        }
        const code = std.fmt.parseInt(u32, raw[start..i], 16) catch return error.Invalid;
        if (i < raw.len - 1 and std.ascii.isWhitespace(raw[i])) {
            if (raw[i] == '\r' and i + 1 < raw.len - 1 and raw[i + 1] == '\n') i += 1;
            i += 1;
        }
        const cp: u21 = if (code == 0 or code > 0x10ffff or (code >= 0xd800 and code <= 0xdfff)) 0xfffd else @intCast(code);
        if (cp < 0x20 or cp == 0x7f) return error.Unsupported;
        if (cp == '"' or cp == '\\') try out.add("\\");
        var utf8: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(cp, &utf8) catch return error.Invalid;
        try out.add(utf8[0..n]);
    }
    try out.add("\"");
    return out;
}
fn language(raw: []const u8) F!S {
    if (eq(raw, "normal")) return V.one("normal");
    const s = try stringLiteral(raw);
    const token = s.slice()[1 .. s.len - 1];
    if (token.len < 1 or token.len > 4) return error.Unsupported;
    for (token) |ch| if (ch < 0x20 or ch > 0x7e or ch == '"' or ch == '\\') return error.Unsupported;
    var out = try V.one("\"");
    try out.add(std.mem.trimEnd(u8, token, " "));
    try out.add("\"");
    return out;
}
fn classNames(raw: []const u8, single: bool) F!S {
    if (eq(raw, "none")) return V.one("none");
    if (single and eq(raw, "match-element")) return V.one("match-element");
    const parsed = try words(raw);
    const t = parsed.slice();
    if (single and t.len != 1) return error.Invalid;
    var out: S = .{};
    for (t) |x| {
        if (!identifier(x) or word(x, "none default initial inherit unset revert revert-layer") != null) return error.Unsupported;
        try append(&out, x, " ");
    }
    return out;
}

pub fn compute(name: []const u8, raw: []const u8, c: V.LengthContext, containing_inline_px: ?f64) F!S {
    if (eq(name, "outline")) return V.computedOutline(raw, c);
    if (eq(name, "outline-width")) return V.computedOutlineLength(raw, c, true);
    if (eq(name, "outline-offset")) return V.computedOutlineLength(raw, c, false);
    if (eq(name, "font-variant")) return switch (V.specified(name, raw)) {
        .valid => |v| v,
        .unsupported => error.Unsupported,
        .invalid => error.Invalid,
    };
    if (eq(name, "content")) return V.cssContentValue(raw, c);
    if (eq(name, "list-style-image")) return V.listMarkerImage(raw, c);
    if (eq(name, "quotes")) return V.quotePairs(raw);
    if (!V.gridPlacementName(name) and std.mem.indexOfScalar(u8, raw, '\\') != null and word(name, "animation-name grid-template-areas hyphenate-character font-language-override text-emphasis-style font-family font-feature-settings font-variation-settings content quotes list-style-image") == null) return error.Unsupported;
    if (eq(name, "animation-iteration-count")) return V.animationIterationCount(raw, c);
    if (eq(name, "scroll-marker-group")) return V.scrollMarkerGroup(raw, true);
    if (scrollControlInitial(name) != null or eq(name, "resize")) return switch (V.specified(name, raw)) {
        .valid => |result| result,
        .invalid => error.Invalid,
        .unsupported => error.Unsupported,
    };
    if (eq(name, "-webkit-line-clamp")) return intValue(raw, c, "none", 1);
    if (isGridTemplateTrack(name) or word(name, "grid-auto-columns grid-auto-rows") != null) return V.gridTrackValue(name, raw, c);
    if (word(name, "box-shadow text-shadow") != null) return V.computedShadows(raw, eq(name, "box-shadow"), c, false);
    if (eq(name, "border-spacing")) return V.computedTableSpacing(raw, c);
    if (eq(name, "text-fit")) return V.computedTextFit(raw, c);
    if (eq(name, "initial-letter")) {
        if (eq(raw, "normal")) return V.one("normal");
        const parsed = try words(raw);
        const t = parsed.slice();
        if (t.len > 2) return error.Invalid;
        const reverse = t.len == 2 and word(t[0], "drop raise") != null;
        const size = t[@intFromBool(reverse)];
        const height = try V.numeric(size, c);
        if (height < 1 and !std.ascii.startsWithIgnoreCase(size, "calc(")) return error.Invalid;
        var out = try numberSerial(@max(height, 1));
        if (t.len == 2) {
            try out.add(" ");
            const position = t[@intFromBool(!reverse)];
            if (word(position, "drop raise")) |w| {
                try out.add(w);
            } else {
                const sink = try intValue(position, c, "", 1);
                try out.add(sink.slice());
            }
        }
        return out;
    }
    if (eq(name, "text-size-adjust")) return V.textSizeAdjust(raw, c);
    if (V.isFilterProperty(name)) return V.filterValue(raw, c);
    if (eq(name, "background-image") or (eq(name, "shape-outside") and V.isColorImage(raw))) return V.computedImage(raw, c);
    if (word(name, "clip-path shape-outside") != null) return V.computedBasicShape(name, raw, c);
    if (word(name, "offset-anchor offset-rotate offset-position offset-distance offset-path") != null) return V.computedMotion(name, raw, c);
    if (word(name, "counter-reset counter-set counter-increment") != null) return V.counterValue(name, raw, c);
    if (word(name, "margin-trim view-transition-group") != null) return switch (V.specified(name, raw)) {
        .valid => |value| value,
        .invalid => error.Invalid,
        .unsupported => error.Unsupported,
    };
    if (eq(name, "overlay")) {
        // These fresh targets are not in the top layer. Even an authored
        // auto declaration has computed value none outside the top layer.
        if (word(raw, "none auto") == null) return error.Invalid;
        return V.one("none");
    }
    if (eq(name, "scroll-marker-group")) {
        const t = try words(raw);
        const list = t.slice();
        if (list.len == 1 and eq(list[0], "none")) return V.one("none");
        if (list.len > 2) return error.Invalid;
        const edge = word(list[0], "before after") orelse return error.Invalid;
        if (list.len == 1) return V.one(edge);
        const mode = word(list[1], "links tabs") orelse return error.Invalid;
        var out = try V.one(edge);
        try append(&out, mode, " ");
        return out;
    }
    if (V.isTransformOrigin(name)) return V.computedOrigin(name, raw, c);
    if (eq(name, "object-position")) return V.computedObjectPosition(raw, c);
    if (eq(name, "overflow-clip-margin")) return V.computedOverflowClipMargin(raw, c);
    if (word(name, "animation-name grid-template-areas text-box-trim text-box-edge text-box white-space-trim block-step-align block-step-round frame-sizing") != null)
        return switch (V.specified(name, raw)) {
            .valid => |value| value,
            .invalid => error.Invalid,
            .unsupported => error.Unsupported,
        };
    if (word(name, "scale rotate translate") != null) return V.computedTransform(name, raw, c);
    if (V.isTransformList(name)) return V.transformList(raw, c, eq(name, "-webkit-transform"));
    if (word(name, "perspective -webkit-perspective") != null) return V.perspectiveValue(raw, c, eq(name, "-webkit-perspective"));
    if (eq(name, "transform-box")) return V.one(word(raw, "fill-box stroke-box view-box border-box content-box") orelse return error.Invalid);
    if (eq(name, "font-family")) return V.fontFamilyValue(raw);
    if (word(name, "font-feature-settings font-variation-settings") != null) return V.fontTags(raw, eq(name, "font-variation-settings"), c);
    if (word(name, "background-origin background-clip background-repeat background-size mask-clip mask-origin mask-size mask-repeat") != null) return V.computedGraphicLayers(name, raw, c);
    if (word(name, "contain-intrinsic-size contain-intrinsic-width contain-intrinsic-height contain-intrinsic-inline-size contain-intrinsic-block-size") != null) return V.intrinsicSize(raw, eq(name, "contain-intrinsic-size"), c);
    if (word(name, "column-fill column-wrap") != null) return switch (V.specified(name, raw)) {
        .valid => |s| s,
        .invalid => error.Invalid,
        .unsupported => error.Unsupported,
    };
    if (eq(name, "column-span")) return intValue(raw, c, "auto none all", 1);
    if (eq(name, "columns")) return V.columnsValue(raw, c);
    if (word(name, "column-width column-height") != null) return if (eq(raw, "auto")) V.one("auto") else len(raw, c, true, false, null);
    if (word(name, "contain grid-auto-flow page") != null) {
        const base = V.specified(name, raw);
        switch (base) {
            .invalid => return error.Invalid,
            .unsupported => return error.Unsupported,
            .valid => |value| {
                if (eq(name, "contain")) {
                    if (eq(value.slice(), "size layout style paint")) return V.one("strict");
                    if (eq(value.slice(), "layout style paint")) return V.one("content");
                }
                return value;
            },
        }
    }
    if (eq(name, "shape-image-threshold")) return numberSerial(std.math.clamp(try V.alphaNumeric(raw, 0), 0, 1));
    if (eq(name, "shape-margin")) return len(raw, c, true, true, null);
    if (boxKind(name)) |b| return boxValue(b, raw, c, containing_inline_px);
    if (radiusProperty(name)) return radius(raw, eq(name, "border-radius"), c);
    if (eq(name, "ruby-overhang") and eq(raw, "none")) return V.one("spaces");
    for (enums) |p| if (eq(name, p.prop)) return V.one(word(raw, p.words) orelse return error.Unsupported);
    if (word(name, "overflow overflow-x overflow-y overflow-inline overflow-block") != null) return overflowValue(name, raw, "visible");
    if (V.gridPlacementName(name)) return V.gridPlacement(name, raw, c);
    if (word(name, "orphans widows column-count") != null) return intValue(raw, c, if (eq(name, "column-count")) "auto" else "", 1);
    if (eq(name, "reading-order")) return intValue(raw, c, "", -2147483648);
    if (eq(name, "flex-line-count")) return if (eq(raw, "auto")) error.Invalid else intValue(raw, c, "", 1);
    if (eq(name, "hyphenate-limit-lines")) return intValue(raw, c, "no-limit", 0);
    if (eq(name, "hyphenate-limit-chars")) return hyphenChars(raw, c);
    if (eq(name, "baseline-shift")) {
        if (word(raw, "sub super bottom center top")) |w| return V.one(w);
        return len(raw, c, false, true, null);
    }
    if (eq(name, "block-step-size")) {
        if (eq(raw, "none")) return V.one("none");
        return len(raw, c, true, false, null);
    }
    if (eq(name, "border-image-repeat")) return repeatPair(raw, false);
    if (word(name, "border-image-width border-image-outset border-image-slice font-size-adjust") != null)
        return V.computedBorderImageOrFontAdjust(name, raw, c);
    if (eq(name, "mask-repeat")) return repeatList(raw);
    if (eq(name, "mask-mode")) return plainList(raw, "alpha luminance match-source", false, "");
    if (eq(name, "mask-composite")) return plainList(raw, "add subtract intersect exclude", false, "");
    if (eq(name, "transition-property")) return plainList(raw, "all none", true, "none");
    if (eq(name, "will-change")) return plainList(raw, "auto scroll-position contents", true, "auto");
    if (eq(name, "view-transition-name") or eq(name, "view-transition-class")) return classNames(raw, eq(name, "view-transition-name"));
    if (eq(name, "animation-range-start") or eq(name, "animation-range-end")) return rangeList(raw, c, eq(name, "animation-range-end"));
    if (word(name, "word-spacing letter-spacing") != null) return V.computedSpacing(raw, c, eq(name, "letter-spacing"));
    if (word(name, "position-try position-try-fallbacks") != null) return V.positionTryValue(name, raw);
    if (eq(name, "dynamic-range-limit")) return V.dynamicRangeLimit(raw, c);
    if (eq(name, "aspect-ratio")) return ratio(raw, c);
    if (word(name, "transition-timing-function animation-timing-function") != null) return V.easingList(raw, c);
    if (eq(name, "tab-size")) return V.computedTabSize(raw, c);
    if (eq(name, "flex")) return V.computedFlex(raw, c);
    if (word(name, "max-width max-height max-inline-size max-block-size") != null) return V.computedMaxSize(name, raw, c);
    if (eq(name, "zoom")) {
        if (eq(raw, "normal")) return V.one("1");
        const n = try V.computedZoomFactor(raw, c);
        if (n < 0) return error.Invalid;
        return numberSerial(if (n == 0) 1 else n);
    }
    if (eq(name, "text-autospace-size")) return numberSerial(try V.numeric(raw, c));
    if (eq(name, "text-decoration")) return V.computedTextDecoration(raw, c);
    if (eq(name, "text-decoration-skip-spaces")) return ordered(raw, &.{ "start", "end" }, "none all", 2);
    if (eq(name, "word-space-transform")) {
        if (eq(raw, "none")) return V.one("none");
        const t = try words(raw);
        const tok = t.slice();
        if (tok.len > 2) return error.Invalid;
        const first = word(tok[0], "space ideographic-space") orelse return error.Invalid;
        if (tok.len == 2 and !eq(tok[1], "auto-phrase")) return error.Invalid;
        return if (tok.len == 1) V.one(first) else pair(try V.one(first), try V.one("auto-phrase"));
    }
    if (eq(name, "text-emphasis")) return emphasisShorthand(raw, c, false);
    if (eq(name, "text-emphasis-position") or eq(name, "text-emphasis-style")) return emphasis(raw, eq(name, "text-emphasis-position"), c.vertical_writing);
    if (eq(name, "font-language-override")) return language(raw);
    if (eq(name, "font-palette")) {
        if (word(raw, "normal light dark")) |w| return V.one(w);
        if (!std.mem.startsWith(u8, raw, "--") or !identifier(raw)) return error.Unsupported;
        return V.one(raw);
    }
    if (eq(name, "hyphenate-character")) {
        if (eq(raw, "auto")) return V.one("auto");
        return stringLiteral(raw);
    }
    return error.Unsupported;
}

fn expect(name: []const u8, raw: []const u8, wanted: []const u8) !void {
    const got = try compute(name, raw, .{ .em = 40 }, null);
    try std.testing.expectEqualStrings(wanted, got.slice());
    const again = try compute(name, got.slice(), .{ .em = 40 }, null);
    try std.testing.expectEqualStrings(wanted, again.slice());
}
test "shorthands reduce by value after independent typed component computation" {
    try expect("border-radius", "1em 40px / 10px 10px 20px 10px", "40px / 10px 10px 20px");
    try expect("border-radius", "1px 1px 2% 2%", "1px 1px 2% 2%");
    try expect("border-inline-style", "solid solid", "solid");
    try expect("border-style", "solid dotted solid dotted", "solid dotted");
    try expect("scroll-margin", "calc(10px - 0.5em) -10px", "-10px");
    try expect("scroll-padding", "calc(50% + 60px) 10px", "calc(50% + 60px) 10px");
    try expect("inset-inline", "calc(10px - 0.5em) -20%", "-10px -20%");
    try std.testing.expectError(error.Unsupported, compute("padding", "10%", .{}, null));
}
test "grid implicit side inheritance and overflow coupling" {
    try expect("grid-area", "foo / auto / foo / auto", "foo / auto");
    try expect("grid-row", "span test 1 / auto", "span test");
    try expect("overflow", "visible scroll", "auto scroll");
    try expect("overflow", "clip hidden", "clip hidden");
    try expect("overflow", "hidden clip", "hidden clip");
    const x = try overflowValue("overflow-x", "clip", "auto");
    try std.testing.expectEqualStrings("clip", x.slice());
}
test "image/counter/timing independent property semantics" {
    try expect("mask-repeat", "repeat no-repeat, round round", "repeat-x, round");
    try expect("hyphenate-character", "\"\\1400\"", "\"᐀\"");
    try expect("view-transition-name", "maTch-element", "match-element");
    try expect("zoom", "calc(100% - 50%)", "0.5");
    try expect("animation-range-end", "EXIT calc(41% + 1%), cover 100%", "exit 42%, cover");
}
