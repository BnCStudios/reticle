const std = @import("std");
const media_query = @import("media_query.zig");
const source_text = @import("source_text.zig");
const tokenizer = @import("tokenizer.zig");

const MediaRangeOp = media_query.MediaRangeOp;
const Orientation = media_query.Orientation;
const MediaTri = media_query.MediaTri;
const stripCommentsInline = source_text.stripCommentsInline;
const trimCss = source_text.trimCss;
const isWhitespace = tokenizer.isWhitespace;
const max_media_cond_depth = media_query.max_media_cond_depth;
const startsWithWordIgnoreCase = source_text.startsWithWordIgnoreCase;
const skipWsAndComments = source_text.skipWsAndComments;
const findBalancedParen = source_text.findBalancedParen;
const parseMediaPx = media_query.parseMediaPx;
const parseMediaRatio = media_query.parseMediaRatio;
const findNextRangeOp = media_query.findNextRangeOp;

pub const ContainerContext = struct {
    name: ?[]const u8 = null,
    container_type: ContainerType = .normal,
    inline_size: f32 = 0.0,
    block_size: f32 = 0.0,

    pub fn width(self: ContainerContext) f32 {
        return self.inline_size;
    }

    pub fn height(self: ContainerContext) f32 {
        return self.block_size;
    }
};

pub const ContainerAxis = enum {
    width,
    height,
    inline_size,
    block_size,
    aspect_ratio,
};

pub const ContainerRange = struct {
    axis: ContainerAxis,
    op: MediaRangeOp,
    value: f32,
};

pub const ContainerFeature = union(enum) {
    min_width: f32,
    max_width: f32,
    min_height: f32,
    max_height: f32,
    min_inline_size: f32,
    max_inline_size: f32,
    min_block_size: f32,
    max_block_size: f32,
    range: ContainerRange,
    orientation: Orientation,
    group_or: []const ContainerCondition,
    group_and: []const ContainerFeature,
    negated_cond: *const ContainerCondition,
    always_false,
    always_true,
    unknown,

    pub fn matches(self: ContainerFeature, ctx: ContainerContext) bool {
        return self.evalTriDepth(ctx, 0) == .t;
    }

    pub fn evalTriDepth(self: ContainerFeature, ctx: ContainerContext, depth: u8) MediaTri {
        if (depth >= 16) return .u;
        if (ctx.container_type == .normal) return .u;
        const has_block = (ctx.container_type == .size);
        return switch (self) {
            .min_width, .min_inline_size => |w| blk: {
                if (!std.math.isFinite(ctx.inline_size) or !std.math.isFinite(w)) break :blk .u;
                break :blk if (ctx.inline_size >= w) .t else .f;
            },
            .max_width, .max_inline_size => |w| blk: {
                if (!std.math.isFinite(ctx.inline_size) or !std.math.isFinite(w)) break :blk .u;
                break :blk if (ctx.inline_size <= w) .t else .f;
            },
            .min_height, .min_block_size => |h| blk: {
                if (!has_block or !std.math.isFinite(ctx.block_size) or !std.math.isFinite(h)) break :blk .u;
                break :blk if (ctx.block_size >= h) .t else .f;
            },
            .max_height, .max_block_size => |h| blk: {
                if (!has_block or !std.math.isFinite(ctx.block_size) or !std.math.isFinite(h)) break :blk .u;
                break :blk if (ctx.block_size <= h) .t else .f;
            },
            .range => |r| blk: {
                if (!std.math.isFinite(r.value)) break :blk .u;
                const actual: f32 = switch (r.axis) {
                    .width, .inline_size => ctx.inline_size,
                    .height, .block_size => height_blk: {
                        if (!has_block) break :blk .u;
                        break :height_blk ctx.block_size;
                    },
                    .aspect_ratio => ratio_blk: {
                        if (!has_block or !std.math.isFinite(ctx.inline_size) or !std.math.isFinite(ctx.block_size) or ctx.block_size <= 0.0) {
                            break :blk .u;
                        }
                        break :ratio_blk ctx.inline_size / ctx.block_size;
                    },
                };
                if (!std.math.isFinite(actual)) break :blk .u;
                break :blk if (r.op.eval(actual, r.value)) .t else .f;
            },
            .orientation => |ori| blk: {
                if (!has_block or !std.math.isFinite(ctx.inline_size) or !std.math.isFinite(ctx.block_size)) break :blk .u;
                break :blk switch (ori) {
                    .portrait => if (ctx.block_size >= ctx.inline_size) .t else .f,
                    .landscape => if (ctx.inline_size > ctx.block_size) .t else .f,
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

pub const ContainerCondition = struct {
    negated: bool = false,
    features: []const ContainerFeature = &.{},

    pub fn matches(self: ContainerCondition, ctx: ContainerContext) bool {
        return self.evalTriDepth(ctx, 0) == .t;
    }

    pub fn evalTriDepth(self: ContainerCondition, ctx: ContainerContext, depth: u8) MediaTri {
        if (depth >= 16) return .u;
        var result: MediaTri = .t;
        for (self.features) |feat| {
            result = result.andOp(feat.evalTriDepth(ctx, depth + 1));
            if (result == .f) break;
        }
        return if (self.negated) result.invert() else result;
    }
};

pub const ContainerQuery = struct {
    name: ?[]const u8 = null,
    condition: ContainerCondition = .{},
    raw_condition: []const u8 = "",

    pub fn matches(self: ContainerQuery, ctx: ContainerContext) bool {
        if (ctx.container_type == .normal) return false;
        if (self.name) |want| {
            if (!containerNameMatches(ctx.name, want)) return false;
        }
        return self.condition.matches(ctx);
    }

    /// Evaluates against an ancestor container stack ordered nearest-first (index 0 = nearest ancestor).
    pub fn matchesNearest(self: ContainerQuery, containers: []const ContainerContext) bool {
        for (containers) |ctx| {
            if (ctx.container_type == .normal) continue;
            if (self.name) |want| {
                if (!containerNameMatches(ctx.name, want)) continue;
            }
            return self.condition.matches(ctx);
        }
        return false;
    }
};

pub fn containerNameMatches(container_names: ?[]const u8, want: []const u8) bool {
    const names = container_names orelse return false;
    var it = std.mem.tokenizeAny(u8, names, " \t\n\r\x0c");
    while (it.next()) |tok| {
        if (std.mem.eql(u8, tok, want)) return true;
    }
    return false;
}

pub fn parseContainerQuery(allocator: std.mem.Allocator, raw: []const u8) std.mem.Allocator.Error!ContainerQuery {
    const cleaned = stripCommentsInline(trimCss(raw));
    if (cleaned.len == 0) {
        const f = try allocator.alloc(ContainerFeature, 1);
        f[0] = .always_false;
        return .{ .name = null, .condition = .{ .negated = false, .features = f }, .raw_condition = "" };
    }

    var name: ?[]const u8 = null;
    var cond_raw = cleaned;

    if (cleaned[0] != '(') {
        var i: usize = 0;
        while (i < cleaned.len and !isWhitespace(cleaned[i]) and cleaned[i] != '(') : (i += 1) {}
        const first = cleaned[0..i];
        if (!std.ascii.eqlIgnoreCase(first, "not") and isValidContainerIdent(first)) {
            name = first;
            cond_raw = stripCommentsInline(trimCss(cleaned[i..]));
        }
    }

    if (cond_raw.len == 0) {
        const f = try allocator.alloc(ContainerFeature, 1);
        f[0] = .always_false;
        return .{ .name = name, .condition = .{ .negated = false, .features = f }, .raw_condition = "" };
    }

    const cond = try parseContainerConditionDepth(allocator, cond_raw, 0);
    return .{
        .name = name,
        .condition = cond,
        .raw_condition = cond_raw,
    };
}

fn parseContainerConditionDepth(allocator: std.mem.Allocator, raw: []const u8, depth: u8) std.mem.Allocator.Error!ContainerCondition {
    if (depth >= max_media_cond_depth) {
        const f = try allocator.alloc(ContainerFeature, 1);
        f[0] = .always_false;
        return .{ .negated = false, .features = f };
    }

    var rest = stripCommentsInline(trimCss(raw));
    if (rest.len == 0) {
        const f = try allocator.alloc(ContainerFeature, 1);
        f[0] = .always_false;
        return .{ .negated = false, .features = f };
    }

    var negated = false;
    if (startsWithWordIgnoreCase(rest, "not")) {
        negated = true;
        rest = stripCommentsInline(trimCss(rest[3..]));
    }
    if (rest.len == 0) {
        const f = try allocator.alloc(ContainerFeature, 1);
        f[0] = .always_false;
        return .{ .negated = false, .features = f };
    }

    var or_branches: std.ArrayList(ContainerCondition) = .empty;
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
                try or_branches.append(allocator, try parseContainerAndChain(allocator, seg, depth + 1));
                seg_start = scan + 2;
                scan += 1;
            }
        }
        if (saw_or) {
            const tail = trimCss(rest[seg_start..]);
            try or_branches.append(allocator, try parseContainerAndChain(allocator, tail, depth + 1));
            const feat = try allocator.alloc(ContainerFeature, 1);
            feat[0] = .{ .group_or = try or_branches.toOwnedSlice(allocator) };
            return .{ .negated = negated, .features = feat };
        }
    }

    var cond = try parseContainerAndChain(allocator, rest, depth);
    cond.negated = negated;
    return cond;
}

fn parseContainerAndChain(allocator: std.mem.Allocator, rest: []const u8, depth: u8) std.mem.Allocator.Error!ContainerCondition {
    if (depth >= max_media_cond_depth or rest.len == 0) {
        const f = try allocator.alloc(ContainerFeature, 1);
        f[0] = .always_false;
        return .{ .negated = false, .features = f };
    }

    var features: std.ArrayList(ContainerFeature) = .empty;
    errdefer features.deinit(allocator);

    var i: usize = 0;
    var expect_operand = true;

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
            try features.append(allocator, try parseContainerParen(allocator, inner, depth + 1));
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
                const sub_ptr = try allocator.create(ContainerCondition);
                sub_ptr.* = try parseContainerConditionDepth(allocator, inner, depth + 1);
                try features.append(allocator, .{ .negated_cond = sub_ptr });
                expect_operand = false;
                continue;
            }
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

fn parseContainerParen(allocator: std.mem.Allocator, inner: []const u8, depth: u8) std.mem.Allocator.Error!ContainerFeature {
    if (depth >= max_media_cond_depth or inner.len == 0) return .always_false;

    if (inner[0] == '(' or startsWithWordIgnoreCase(inner, "not")) {
        const sub = try parseContainerConditionDepth(allocator, inner, depth + 1);
        if (sub.negated) {
            const sub_ptr = try allocator.create(ContainerCondition);
            sub_ptr.* = .{ .negated = false, .features = sub.features };
            return .{ .negated_cond = sub_ptr };
        }
        return .{ .group_and = sub.features };
    }

    if (std.mem.indexOfScalar(u8, inner, ':') == null) {
        return try parseContainerRangeFeature(allocator, inner);
    }

    return parseContainerColonFeature(inner);
}

fn parseContainerColonFeature(inner: []const u8) ContainerFeature {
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
    if (std.ascii.eqlIgnoreCase(name, "min-inline-size")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .min_inline_size = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "max-inline-size")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .max_inline_size = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "inline-size")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .range = .{ .axis = .inline_size, .op = .eq, .value = px } };
    }
    if (std.ascii.eqlIgnoreCase(name, "min-block-size")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .min_block_size = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "max-block-size")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .max_block_size = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "block-size")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .range = .{ .axis = .block_size, .op = .eq, .value = px } };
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

fn parseContainerAxis(name: []const u8) ?ContainerAxis {
    if (std.ascii.eqlIgnoreCase(name, "width")) return .width;
    if (std.ascii.eqlIgnoreCase(name, "height")) return .height;
    if (std.ascii.eqlIgnoreCase(name, "inline-size")) return .inline_size;
    if (std.ascii.eqlIgnoreCase(name, "block-size")) return .block_size;
    if (std.ascii.eqlIgnoreCase(name, "aspect-ratio")) return .aspect_ratio;
    return null;
}

fn parseContainerAxisValue(axis: ContainerAxis, raw: []const u8) ?f32 {
    return switch (axis) {
        .width, .height, .inline_size, .block_size => parseMediaPx(raw),
        .aspect_ratio => parseMediaRatio(raw),
    };
}

fn parseContainerRangeFeature(allocator: std.mem.Allocator, inner: []const u8) std.mem.Allocator.Error!ContainerFeature {
    const first_op = findNextRangeOp(inner, 0) orelse {
        if (std.ascii.eqlIgnoreCase(inner, "width")) return .{ .range = .{ .axis = .width, .op = .gt, .value = 0.0 } };
        if (std.ascii.eqlIgnoreCase(inner, "height")) return .{ .range = .{ .axis = .height, .op = .gt, .value = 0.0 } };
        if (std.ascii.eqlIgnoreCase(inner, "inline-size")) return .{ .range = .{ .axis = .inline_size, .op = .gt, .value = 0.0 } };
        if (std.ascii.eqlIgnoreCase(inner, "block-size")) return .{ .range = .{ .axis = .block_size, .op = .gt, .value = 0.0 } };
        if (std.ascii.eqlIgnoreCase(inner, "aspect-ratio")) return .{ .range = .{ .axis = .aspect_ratio, .op = .gt, .value = 0.0 } };
        return .unknown;
    };
    const lhs = trimCss(inner[0..first_op.start]);
    const after_first = inner[first_op.end..];

    if (findNextRangeOp(after_first, 0)) |second_op_rel| {
        if (findNextRangeOp(after_first, second_op_rel.end) != null) return .unknown;
        const mid = trimCss(after_first[0..second_op_rel.start]);
        const rhs = trimCss(after_first[second_op_rel.end..]);

        const both_lt = (first_op.op == .lt or first_op.op == .lte) and
            (second_op_rel.op == .lt or second_op_rel.op == .lte);
        const both_gt = (first_op.op == .gt or first_op.op == .gte) and
            (second_op_rel.op == .gt or second_op_rel.op == .gte);
        if (!both_lt and !both_gt) return .unknown;

        const axis = parseContainerAxis(mid) orelse return .unknown;
        const v1 = parseContainerAxisValue(axis, lhs) orelse return .unknown;
        const v2 = parseContainerAxisValue(axis, rhs) orelse return .unknown;

        const pair = try allocator.alloc(ContainerFeature, 2);
        pair[0] = .{ .range = .{ .axis = axis, .op = first_op.op.flip(), .value = v1 } };
        pair[1] = .{ .range = .{ .axis = axis, .op = second_op_rel.op, .value = v2 } };
        return .{ .group_and = pair };
    }

    const rhs = trimCss(after_first);
    if (parseContainerAxis(lhs)) |axis| {
        const val = parseContainerAxisValue(axis, rhs) orelse return .unknown;
        return .{ .range = .{ .axis = axis, .op = first_op.op, .value = val } };
    }
    if (parseContainerAxis(rhs)) |axis| {
        const val = parseContainerAxisValue(axis, lhs) orelse return .unknown;
        return .{ .range = .{ .axis = axis, .op = first_op.op.flip(), .value = val } };
    }
    return .unknown;
}

pub const ContainerType = enum {
    normal,
    size,
    inline_size,
};

pub fn parseContainerType(raw: []const u8) ?ContainerType {
    const s = source_text.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "normal")) return .normal;
    if (std.ascii.eqlIgnoreCase(s, "size")) return .size;
    if (std.ascii.eqlIgnoreCase(s, "inline-size")) return .inline_size;
    return null;
}

pub fn isValidContainerName(raw: []const u8) bool {
    const s = source_text.trimCss(raw);
    if (s.len == 0) return false;
    if (std.ascii.eqlIgnoreCase(s, "none")) return true;
    var it = std.mem.tokenizeAny(u8, s, " \t\n\r\x0c");
    var count: usize = 0;
    while (it.next()) |tok| {
        if (!isValidContainerIdent(tok)) return false;
        count += 1;
        if (count > 16) return false;
    }
    return count > 0;
}

pub fn isValidContainerIdent(ident: []const u8) bool {
    if (ident.len == 0) return false;
    if (std.ascii.eqlIgnoreCase(ident, "none") or
        std.ascii.eqlIgnoreCase(ident, "and") or
        std.ascii.eqlIgnoreCase(ident, "not") or
        std.ascii.eqlIgnoreCase(ident, "or") or
        std.ascii.eqlIgnoreCase(ident, "inherit") or
        std.ascii.eqlIgnoreCase(ident, "initial") or
        std.ascii.eqlIgnoreCase(ident, "unset") or
        std.ascii.eqlIgnoreCase(ident, "revert"))
    {
        return false;
    }
    const c0 = ident[0];
    if (!(std.ascii.isAlphabetic(c0) or c0 == '_' or c0 == '-' or c0 >= 0x80)) return false;
    if (c0 == '-' and ident.len == 1) return false;
    if (c0 == '-' and std.ascii.isDigit(ident[1])) return false;
    for (ident) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c >= 0x80)) return false;
    }
    return true;
}
