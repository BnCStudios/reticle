const std = @import("std");
const source_text = @import("source_text.zig");
const tokenizer = @import("tokenizer.zig");

const trimCss = source_text.trimCss;
const stripCommentsInline = source_text.stripCommentsInline;
const startsWithWordIgnoreCase = source_text.startsWithWordIgnoreCase;
const isWhitespace = tokenizer.isWhitespace;
const skipWsAndComments = source_text.skipWsAndComments;
const findBalancedParen = source_text.findBalancedParen;

pub const ColorScheme = enum {
    light,
    dark,
};

/// What the page is shown on.
pub const Medium = enum { screen, print };

pub const ReducedMotion = enum {
    no_preference,
    reduce,
};

pub const Orientation = enum {
    portrait,
    landscape,
};

pub const MediaAxis = enum {
    width,
    height,
    aspect_ratio,
};

pub const MediaTri = enum {
    t,
    f,
    u,

    pub fn invert(self: MediaTri) MediaTri {
        return switch (self) {
            .t => .f,
            .f => .t,
            .u => .u,
        };
    }

    pub fn andOp(a: MediaTri, b: MediaTri) MediaTri {
        if (a == .f or b == .f) return .f;
        if (a == .u or b == .u) return .u;
        return .t;
    }

    pub fn orOp(a: MediaTri, b: MediaTri) MediaTri {
        if (a == .t or b == .t) return .t;
        if (a == .u or b == .u) return .u;
        return .f;
    }
};

pub const MediaRangeOp = enum {
    lt,
    lte,
    eq,
    gte,
    gt,

    pub fn eval(self: MediaRangeOp, lhs: f32, rhs: f32) bool {
        return switch (self) {
            .lt => lhs < rhs,
            .lte => lhs <= rhs,
            .eq => lhs == rhs,
            .gte => lhs >= rhs,
            .gt => lhs > rhs,
        };
    }

    pub fn flip(self: MediaRangeOp) MediaRangeOp {
        return switch (self) {
            .lt => .gt,
            .lte => .gte,
            .eq => .eq,
            .gte => .lte,
            .gt => .lt,
        };
    }
};

pub const MediaRange = struct {
    axis: MediaAxis,
    op: MediaRangeOp,
    value: f32,
};

pub const MediaContext = struct {
    viewport_width: f32 = 1280.0,
    viewport_height: f32 = 720.0,
    color_scheme: ColorScheme = .light,
    reduced_motion: ReducedMotion = .no_preference,
    medium: Medium = .screen,
    /// The fonts of the page, for units that depend on them.
    fonts: ?@import("length_value.zig").FontUnits = null,
};

pub const MediaFeature = union(enum) {
    min_width: f32,
    max_width: f32,
    min_height: f32,
    max_height: f32,
    range: MediaRange,
    prefers_color_scheme: ColorScheme,
    prefers_reduced_motion: ReducedMotion,
    medium: Medium,
    orientation: Orientation,
    group_or: []const MediaCondition,
    group_and: []const MediaFeature,
    negated_cond: *const MediaCondition,
    always_false,
    always_true,
    unknown,

    pub fn matches(self: MediaFeature, ctx: MediaContext) bool {
        return self.evalTriDepth(ctx, 0) == .t;
    }

    pub fn evalTriDepth(self: MediaFeature, ctx: MediaContext, depth: u8) MediaTri {
        if (depth >= 16) return .u;
        return switch (self) {
            .min_width => |w| blk: {
                if (!std.math.isFinite(ctx.viewport_width) or !std.math.isFinite(w)) break :blk .u;
                break :blk if (ctx.viewport_width >= w) .t else .f;
            },
            .max_width => |w| blk: {
                if (!std.math.isFinite(ctx.viewport_width) or !std.math.isFinite(w)) break :blk .u;
                break :blk if (ctx.viewport_width <= w) .t else .f;
            },
            .min_height => |h| blk: {
                if (!std.math.isFinite(ctx.viewport_height) or !std.math.isFinite(h)) break :blk .u;
                break :blk if (ctx.viewport_height >= h) .t else .f;
            },
            .max_height => |h| blk: {
                if (!std.math.isFinite(ctx.viewport_height) or !std.math.isFinite(h)) break :blk .u;
                break :blk if (ctx.viewport_height <= h) .t else .f;
            },
            .range => |r| blk: {
                if (!std.math.isFinite(r.value)) break :blk .u;
                const actual: f32 = switch (r.axis) {
                    .width => ctx.viewport_width,
                    .height => ctx.viewport_height,
                    .aspect_ratio => ratio_blk: {
                        if (!std.math.isFinite(ctx.viewport_width) or !std.math.isFinite(ctx.viewport_height) or ctx.viewport_height <= 0.0) {
                            break :blk .u;
                        }
                        break :ratio_blk ctx.viewport_width / ctx.viewport_height;
                    },
                };
                if (!std.math.isFinite(actual)) break :blk .u;
                break :blk if (r.op.eval(actual, r.value)) .t else .f;
            },
            .prefers_color_scheme => |cs| if (ctx.color_scheme == cs) .t else .f,
            .prefers_reduced_motion => |rm| if (ctx.reduced_motion == rm) .t else .f,
            .medium => |medium| if (ctx.medium == medium) .t else .f,
            .orientation => |ori| blk: {
                if (!std.math.isFinite(ctx.viewport_width) or !std.math.isFinite(ctx.viewport_height)) break :blk .u;
                break :blk switch (ori) {
                    .portrait => if (ctx.viewport_height >= ctx.viewport_width) .t else .f,
                    .landscape => if (ctx.viewport_width > ctx.viewport_height) .t else .f,
                };
            },
            .group_or => |conds| blk: {
                var acc: MediaTri = .f;
                for (conds) |c| {
                    acc = acc.orOp(c.evalTriDepth(ctx, depth + 1));
                    if (acc == .t) break;
                }
                break :blk acc;
            },
            .group_and => |feats| blk: {
                var acc: MediaTri = .t;
                for (feats) |f| {
                    acc = acc.andOp(f.evalTriDepth(ctx, depth + 1));
                    if (acc == .f) break;
                }
                break :blk acc;
            },
            .negated_cond => |cond| cond.evalTriDepth(ctx, depth + 1).invert(),
            .always_false => .f,
            .always_true => .t,
            .unknown => .u,
        };
    }
};

pub const MediaCondition = struct {
    negated: bool = false,
    features: []const MediaFeature = &.{},

    pub fn matches(self: MediaCondition, ctx: MediaContext) bool {
        return self.evalTriDepth(ctx, 0) == .t;
    }

    pub fn evalTriDepth(self: MediaCondition, ctx: MediaContext, depth: u8) MediaTri {
        if (depth >= 16) return .u;
        var result: MediaTri = .t;
        for (self.features) |feat| {
            result = result.andOp(feat.evalTriDepth(ctx, depth + 1));
            if (result == .f) break;
        }
        return if (self.negated) result.invert() else result;
    }
};

pub const MediaQuery = struct {
    conditions: []const MediaCondition = &.{},

    pub fn matches(self: MediaQuery, ctx: MediaContext) bool {
        if (self.conditions.len == 0) return true;
        for (self.conditions) |cond| {
            if (cond.matches(ctx)) return true;
        }
        return false;
    }
};

pub const max_media_cond_depth: u8 = 16;

pub fn parseMediaQuery(allocator: std.mem.Allocator, raw: []const u8) !MediaQuery {
    const trimmed = trimCss(raw);
    if (trimmed.len == 0) return .{ .conditions = &.{} };

    var conds: std.ArrayList(MediaCondition) = .empty;
    errdefer conds.deinit(allocator);

    var pos: usize = 0;
    var seg_start: usize = 0;
    var pdepth: usize = 0;
    var quote: u8 = 0;
    while (pos <= trimmed.len) : (pos += 1) {
        const at_end = (pos == trimmed.len);
        if (!at_end) {
            const c = trimmed[pos];
            if (quote != 0) {
                if (c == '\\' and pos + 1 < trimmed.len) {
                    pos += 1;
                } else if (c == quote) {
                    quote = 0;
                }
                continue;
            }
            if (c == '"' or c == '\'') {
                quote = c;
                continue;
            }
            if (c == '(') {
                pdepth += 1;
                continue;
            }
            if (c == ')' and pdepth > 0) {
                pdepth -= 1;
                continue;
            }
            if (c != ',' or pdepth > 0) continue;
        }
        const part = trimCss(trimmed[seg_start..pos]);
        seg_start = pos + 1;
        if (part.len == 0) continue;
        try conds.append(allocator, try parseMediaConditionDepth(allocator, part, 0));
    }

    return .{ .conditions = try conds.toOwnedSlice(allocator) };
}

fn parseMediaConditionDepth(allocator: std.mem.Allocator, raw: []const u8, depth: u8) std.mem.Allocator.Error!MediaCondition {
    if (depth >= max_media_cond_depth) {
        const f = try allocator.alloc(MediaFeature, 1);
        f[0] = .always_false;
        return .{ .negated = false, .features = f };
    }

    var rest = stripCommentsInline(trimCss(raw));
    if (rest.len == 0) {
        const f = try allocator.alloc(MediaFeature, 1);
        f[0] = .always_false;
        return .{ .negated = false, .features = f };
    }

    var negated = false;
    if (startsWithWordIgnoreCase(rest, "not")) {
        negated = true;
        rest = stripCommentsInline(trimCss(rest[3..]));
    } else if (startsWithWordIgnoreCase(rest, "only")) {
        rest = stripCommentsInline(trimCss(rest[4..]));
    }
    if (rest.len == 0) {
        const f = try allocator.alloc(MediaFeature, 1);
        f[0] = .always_false;
        return .{ .negated = false, .features = f };
    }

    // Split top-level `or` branches when present.
    var or_branches: std.ArrayList(MediaCondition) = .empty;
    errdefer or_branches.deinit(allocator);
    var saw_or = false;
    {
        var scan: usize = 0;
        var seg_start: usize = 0;
        var pdepth: usize = 0;
        while (scan < rest.len) : (scan += 1) {
            const c = rest[scan];
            if (c == '(') {
                pdepth += 1;
            } else if (c == ')' and pdepth > 0) {
                pdepth -= 1;
            } else if (pdepth == 0 and scan > 0 and (isWhitespace(rest[scan - 1]) or rest[scan - 1] == ')') and
                scan + 2 < rest.len and
                (rest[scan] == 'o' or rest[scan] == 'O') and
                (rest[scan + 1] == 'r' or rest[scan + 1] == 'R') and
                (isWhitespace(rest[scan + 2]) or rest[scan + 2] == '('))
            {
                saw_or = true;
                const seg = trimCss(rest[seg_start..scan]);
                try or_branches.append(allocator, try parseMediaAndChain(allocator, seg, depth + 1));
                seg_start = scan + 2;
                scan += 1;
            }
        }
        if (saw_or) {
            const tail = trimCss(rest[seg_start..]);
            try or_branches.append(allocator, try parseMediaAndChain(allocator, tail, depth + 1));
            const feat = try allocator.alloc(MediaFeature, 1);
            feat[0] = .{ .group_or = try or_branches.toOwnedSlice(allocator) };
            return .{ .negated = negated, .features = feat };
        }
    }

    var cond = try parseMediaAndChain(allocator, rest, depth);
    cond.negated = negated;
    return cond;
}

fn parseMediaAndChain(allocator: std.mem.Allocator, rest: []const u8, depth: u8) std.mem.Allocator.Error!MediaCondition {
    if (depth >= max_media_cond_depth or rest.len == 0) {
        const f = try allocator.alloc(MediaFeature, 1);
        f[0] = .always_false;
        return .{ .negated = false, .features = f };
    }

    var features: std.ArrayList(MediaFeature) = .empty;
    errdefer features.deinit(allocator);

    var i: usize = 0;
    var expect_operand = true;
    var saw_media_type = false;

    while (i < rest.len) {
        i = skipWsAndComments(rest, i);
        if (i >= rest.len) break;

        if (rest[i] == '(') {
            const close = findBalancedParen(rest, i) orelse {
                try features.append(allocator, .always_false);
                break;
            };
            const inner = stripCommentsInline(trimCss(rest[i + 1 .. close]));
            i = close + 1;
            try features.append(allocator, try parseMediaParen(allocator, inner, depth + 1));
            expect_operand = false;
        } else {
            const wstart = i;
            while (i < rest.len and !isWhitespace(rest[i]) and rest[i] != '(' and rest[i] != ')') : (i += 1) {}
            const word = rest[wstart..i];
            if (std.ascii.eqlIgnoreCase(word, "and")) {
                if (expect_operand) {
                    try features.append(allocator, .always_false);
                    break;
                }
                expect_operand = true;
                continue;
            }
            if (std.ascii.eqlIgnoreCase(word, "not")) {
                i = skipWsAndComments(rest, i);
                if (i >= rest.len or rest[i] != '(') {
                    try features.append(allocator, .always_false);
                    break;
                }
                const close = findBalancedParen(rest, i) orelse {
                    try features.append(allocator, .always_false);
                    break;
                };
                const inner = stripCommentsInline(trimCss(rest[i + 1 .. close]));
                i = close + 1;
                const sub_ptr = try allocator.create(MediaCondition);
                sub_ptr.* = try parseMediaConditionDepth(allocator, inner, depth + 1);
                try features.append(allocator, .{ .negated_cond = sub_ptr });
                expect_operand = false;
                continue;
            }
            if (!saw_media_type and features.items.len == 0) {
                saw_media_type = true;
                expect_operand = false;
                if (std.ascii.eqlIgnoreCase(word, "all")) continue;
                const is_screen = std.ascii.eqlIgnoreCase(word, "screen");
                const is_known = is_screen or std.ascii.eqlIgnoreCase(word, "print");
                try features.append(allocator, if (is_known) .{ .medium = if (is_screen) .screen else .print } else .always_false);
                continue;
            }
            // Unknown trailing token fails closed.
            try features.append(allocator, .always_false);
            break;
        }
    }

    if (expect_operand) {
        try features.append(allocator, .always_false);
    }

    return .{
        .negated = false,
        .features = try features.toOwnedSlice(allocator),
    };
}

fn parseMediaParen(allocator: std.mem.Allocator, inner: []const u8, depth: u8) std.mem.Allocator.Error!MediaFeature {
    if (depth >= max_media_cond_depth or inner.len == 0) return .always_false;

    // Nested parenthesized condition: `((width >= 500px) or (prefers-color-scheme: dark))` or `(not (...))`
    if (inner[0] == '(' or startsWithWordIgnoreCase(inner, "not")) {
        const sub = try parseMediaConditionDepth(allocator, inner, depth + 1);
        if (sub.negated) {
            const sub_ptr = try allocator.create(MediaCondition);
            sub_ptr.* = .{ .negated = false, .features = sub.features };
            return .{ .negated_cond = sub_ptr };
        }
        return .{ .group_and = sub.features };
    }

    // Check for Media Queries Level 4 range syntax (`<`, `<=`, `=`, `>=`, `>`) when no top-level colon.
    if (std.mem.indexOfScalar(u8, inner, ':') == null) {
        return try parseMediaRangeFeature(allocator, inner);
    }

    return parseMediaColonFeature(inner);
}

fn parseMediaColonFeature(inner: []const u8) MediaFeature {
    const colon = std.mem.indexOfScalar(u8, inner, ':') orelse return .unknown;
    const name = trimCss(inner[0..colon]);
    const val = trimCss(inner[colon + 1 ..]);
    if (name.len == 0 or val.len == 0) return .unknown;

    if (std.ascii.eqlIgnoreCase(name, "min-width")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .min_width = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "max-width")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .max_width = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "width")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .range = .{ .axis = .width, .op = .eq, .value = px } };
    }
    if (std.ascii.eqlIgnoreCase(name, "min-height")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .min_height = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "max-height")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .max_height = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "height")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .range = .{ .axis = .height, .op = .eq, .value = px } };
    }
    if (std.ascii.eqlIgnoreCase(name, "prefers-color-scheme")) {
        if (std.ascii.eqlIgnoreCase(val, "dark")) return .{ .prefers_color_scheme = .dark };
        if (std.ascii.eqlIgnoreCase(val, "light")) return .{ .prefers_color_scheme = .light };
        return .unknown;
    }
    if (std.ascii.eqlIgnoreCase(name, "prefers-reduced-motion")) {
        if (std.ascii.eqlIgnoreCase(val, "reduce")) return .{ .prefers_reduced_motion = .reduce };
        if (std.ascii.eqlIgnoreCase(val, "no-preference")) return .{ .prefers_reduced_motion = .no_preference };
        return .unknown;
    }
    if (std.ascii.eqlIgnoreCase(name, "orientation")) {
        if (std.ascii.eqlIgnoreCase(val, "portrait")) return .{ .orientation = .portrait };
        if (std.ascii.eqlIgnoreCase(val, "landscape")) return .{ .orientation = .landscape };
        return .unknown;
    }
    if (std.ascii.eqlIgnoreCase(name, "aspect-ratio")) {
        const ratio = parseMediaRatio(val) orelse return .unknown;
        return .{ .range = .{ .axis = .aspect_ratio, .op = .eq, .value = ratio } };
    }
    if (std.ascii.eqlIgnoreCase(name, "min-aspect-ratio")) {
        const ratio = parseMediaRatio(val) orelse return .unknown;
        return .{ .range = .{ .axis = .aspect_ratio, .op = .gte, .value = ratio } };
    }
    if (std.ascii.eqlIgnoreCase(name, "max-aspect-ratio")) {
        const ratio = parseMediaRatio(val) orelse return .unknown;
        return .{ .range = .{ .axis = .aspect_ratio, .op = .lte, .value = ratio } };
    }
    return .unknown;
}

const RangeOpSpan = struct {
    start: usize,
    end: usize,
    op: MediaRangeOp,
};

pub fn findNextRangeOp(s: []const u8, from: usize) ?RangeOpSpan {
    var i = from;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '<') {
            if (i + 1 < s.len and s[i + 1] == '=') {
                return .{ .start = i, .end = i + 2, .op = .lte };
            }
            return .{ .start = i, .end = i + 1, .op = .lt };
        }
        if (c == '>') {
            if (i + 1 < s.len and s[i + 1] == '=') {
                return .{ .start = i, .end = i + 2, .op = .gte };
            }
            return .{ .start = i, .end = i + 1, .op = .gt };
        }
        if (c == '=') {
            return .{ .start = i, .end = i + 1, .op = .eq };
        }
    }
    return null;
}

fn parseMediaAxis(name: []const u8) ?MediaAxis {
    if (std.ascii.eqlIgnoreCase(name, "width")) return .width;
    if (std.ascii.eqlIgnoreCase(name, "height")) return .height;
    if (std.ascii.eqlIgnoreCase(name, "aspect-ratio")) return .aspect_ratio;
    return null;
}

fn parseMediaAxisValue(axis: MediaAxis, raw: []const u8) ?f32 {
    return switch (axis) {
        .width, .height => parseMediaPx(raw),
        .aspect_ratio => parseMediaRatio(raw),
    };
}

pub fn parseMediaRatio(raw: []const u8) ?f32 {
    const s = trimCss(raw);
    if (s.len == 0) return null;
    if (std.mem.indexOfScalar(u8, s, '/')) |slash| {
        const num = std.fmt.parseFloat(f32, trimCss(s[0..slash])) catch return null;
        const den = std.fmt.parseFloat(f32, trimCss(s[slash + 1 ..])) catch return null;
        if (!std.math.isFinite(num) or !std.math.isFinite(den) or num < 0.0 or den <= 0.0) return null;
        const r = num / den;
        return if (std.math.isFinite(r)) r else null;
    }
    const v = std.fmt.parseFloat(f32, s) catch return null;
    if (!std.math.isFinite(v) or v < 0.0) return null;
    return v;
}

fn parseMediaRangeFeature(allocator: std.mem.Allocator, inner: []const u8) !MediaFeature {
    const first_op = findNextRangeOp(inner, 0) orelse {
        // Boolean context media features per Media Queries Level 4.
        if (std.ascii.eqlIgnoreCase(inner, "width")) {
            return .{ .range = .{ .axis = .width, .op = .gt, .value = 0.0 } };
        }
        if (std.ascii.eqlIgnoreCase(inner, "height")) {
            return .{ .range = .{ .axis = .height, .op = .gt, .value = 0.0 } };
        }
        if (std.ascii.eqlIgnoreCase(inner, "prefers-color-scheme")) {
            return .always_true;
        }
        if (std.ascii.eqlIgnoreCase(inner, "prefers-reduced-motion")) {
            return .{ .prefers_reduced_motion = .reduce };
        }
        return .unknown;
    };
    const lhs = trimCss(inner[0..first_op.start]);
    const after_first = inner[first_op.end..];

    if (findNextRangeOp(after_first, 0)) |second_op_rel| {
        // Double-bounded range: e.g. `400px <= width <= 1024px` or `1024px >= width >= 400px`.
        if (findNextRangeOp(after_first, second_op_rel.end) != null) return .unknown;
        const mid = trimCss(after_first[0..second_op_rel.start]);
        const rhs = trimCss(after_first[second_op_rel.end..]);

        // Both operators must point in the same direction (both < / <=, or both > / >=).
        const both_lt = (first_op.op == .lt or first_op.op == .lte) and
            (second_op_rel.op == .lt or second_op_rel.op == .lte);
        const both_gt = (first_op.op == .gt or first_op.op == .gte) and
            (second_op_rel.op == .gt or second_op_rel.op == .gte);
        if (!both_lt and !both_gt) return .unknown;

        const axis = parseMediaAxis(mid) orelse return .unknown;
        const v1 = parseMediaAxisValue(axis, lhs) orelse return .unknown;
        const v2 = parseMediaAxisValue(axis, rhs) orelse return .unknown;

        const pair = try allocator.alloc(MediaFeature, 2);
        pair[0] = .{ .range = .{ .axis = axis, .op = first_op.op.flip(), .value = v1 } };
        pair[1] = .{ .range = .{ .axis = axis, .op = second_op_rel.op, .value = v2 } };
        return .{ .group_and = pair };
    }

    const rhs = trimCss(after_first);
    if (parseMediaAxis(lhs)) |axis| {
        const val = parseMediaAxisValue(axis, rhs) orelse return .unknown;
        return .{ .range = .{ .axis = axis, .op = first_op.op, .value = val } };
    }
    if (parseMediaAxis(rhs)) |axis| {
        const val = parseMediaAxisValue(axis, lhs) orelse return .unknown;
        return .{ .range = .{ .axis = axis, .op = first_op.op.flip(), .value = val } };
    }
    return .unknown;
}

pub fn parseMediaPx(raw: []const u8) ?f32 {
    const s = trimCss(raw);
    if (s.len == 0) return null;
    if (std.ascii.endsWithIgnoreCase(s, "px")) {
        const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 2])) catch return null;
        return if (std.math.isFinite(v)) v else null;
    }
    if (std.ascii.endsWithIgnoreCase(s, "rem")) {
        const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 3])) catch return null;
        const px = v * 16.0;
        return if (std.math.isFinite(px)) px else null;
    }
    if (std.ascii.endsWithIgnoreCase(s, "em")) {
        const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 2])) catch return null;
        const px = v * 16.0;
        return if (std.math.isFinite(px)) px else null;
    }
    if (std.ascii.endsWithIgnoreCase(s, "pt")) {
        const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 2])) catch return null;
        const px = v * (96.0 / 72.0);
        return if (std.math.isFinite(px)) px else null;
    }
    if (std.ascii.endsWithIgnoreCase(s, "pc")) {
        const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 2])) catch return null;
        const px = v * 16.0;
        return if (std.math.isFinite(px)) px else null;
    }
    if (std.ascii.endsWithIgnoreCase(s, "in")) {
        const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 2])) catch return null;
        const px = v * 96.0;
        return if (std.math.isFinite(px)) px else null;
    }
    if (std.ascii.endsWithIgnoreCase(s, "cm")) {
        const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 2])) catch return null;
        const px = v * (96.0 / 2.54);
        return if (std.math.isFinite(px)) px else null;
    }
    if (std.ascii.endsWithIgnoreCase(s, "mm")) {
        const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 2])) catch return null;
        const px = v * (96.0 / 25.4);
        return if (std.math.isFinite(px)) px else null;
    }
    const v = std.fmt.parseFloat(f32, s) catch return null;
    if (v == 0.0) return 0.0;
    return null;
}
