const std = @import("std");
const box = @import("box.zig");
const style_mod = @import("style.zig");
const tree_mod = @import("tree.zig");
const sizing = @import("sizing.zig");
const text_measure = @import("text_measure.zig");
const positioning = @import("positioning.zig");

const NodeId = box.NodeId;
const ContainerType = style_mod.ContainerType;
const LayoutTree = tree_mod.LayoutTree;
const TextMeasurer = text_measure.TextMeasurer;
const LayoutError = box.LayoutError;

pub const max_container_query_len: usize = 512;
pub const max_query_nesting_depth: usize = 16;
pub const max_container_passes: usize = 4;
pub const max_container_rules: usize = 256;

pub const ContainerError = error{
    InvalidContainerQuery,
    QueryTooLong,
    MaxDepthExceeded,
    TooManyRules,
};

pub const ContainerInfo = struct {
    node_id: NodeId,
    container_type: ContainerType,
    name: []const u8,
    width: f32,
    height: f32,
};

pub const StylePatch = struct {
    display: ?style_mod.Display = null,
    width: ?style_mod.Length = null,
    height: ?style_mod.Length = null,
    flex_direction: ?style_mod.FlexDirection = null,
    justify_content: ?style_mod.JustifyContent = null,
    align_items: ?style_mod.AlignItems = null,
    justify_items: ?style_mod.AlignItems = null,
    row_gap: ?f32 = null,
    column_gap: ?f32 = null,
    padding: ?box.Edges = null,
    margin: ?box.Edges = null,
    grid_template_columns: ?[]const style_mod.TrackSize = null,
    grid_template_columns_spec: ?[]const u8 = null,

    pub fn applyTo(self: StylePatch, style: *style_mod.LayoutStyle) void {
        if (self.display) |v| style.display = v;
        if (self.width) |v| style.width = v;
        if (self.height) |v| style.height = v;
        if (self.flex_direction) |v| style.flex_direction = v;
        if (self.justify_content) |v| style.justify_content = v;
        if (self.align_items) |v| style.align_items = v;
        if (self.justify_items) |v| style.justify_items = v;
        if (self.row_gap) |v| style.row_gap = v;
        if (self.column_gap) |v| style.column_gap = v;
        if (self.padding) |v| style.padding = v;
        if (self.margin) |v| style.margin = v;
        if (self.grid_template_columns) |v| style.grid_template_columns = v;
        if (self.grid_template_columns_spec) |v| style.grid_template_columns_spec = v;
    }
};

pub const ContainerRule = struct {
    target_node: NodeId,
    query: []const u8,
    when_matched: StylePatch,
};

pub const ContainerLayoutReport = struct {
    passes: usize = 0,
    matched_rules: usize = 0,
    converged: bool = true,
    cycle_prevented: bool = false,
};

/// Finds the nearest strict ancestor of `node_id` that is a query container matching
/// `target_name` (empty matches any query container) and supporting the requested axes.
/// Never returns `node_id` itself (CSS Containment Level 3 forbids self-querying) and
/// guards against parent-pointer cycles with a strict depth bound.
pub fn findQueryContainer(
    tree: *const LayoutTree,
    node_id: NodeId,
    target_name: []const u8,
    needs_block_size: bool,
) ?ContainerInfo {
    if (node_id >= tree.nodes.items.len) return null;

    var cur = tree.nodes.items[node_id].parent;
    var visited: [box.max_depth]NodeId = undefined;
    var steps: usize = 0;

    while (cur != box.invalid_node and cur < tree.nodes.items.len and steps < box.max_depth) : (steps += 1) {
        if (cur == node_id) return null;
        for (visited[0..steps]) |v| {
            if (v == cur) return null;
        }
        visited[steps] = cur;

        const n = tree.nodes.items[cur];
        if (n.style.container_type != .normal) {
            const name_ok = target_name.len == 0 or matchesContainerName(n.style.container_name, target_name);
            if (name_ok) {
                if (needs_block_size and n.style.container_type != .size) {
                    // Per CSS Containment Level 3, the nearest named/typed container is selected
                    // first; if it lacks block-size containment, the block query evaluates to unknown/false.
                    return null;
                }
                return .{
                    .node_id = cur,
                    .container_type = n.style.container_type,
                    .name = n.style.container_name,
                    .width = sizing.sanitizeNonNeg(n.geom.content.w),
                    .height = sizing.sanitizeNonNeg(n.geom.content.h),
                };
            }
        }
        cur = n.parent;
    }
    return null;
}

fn matchesContainerName(container_names: []const u8, target: []const u8) bool {
    var it = std.mem.tokenizeAny(u8, container_names, " \t\r\n");
    while (it.next()) |tok| {
        if (std.mem.eql(u8, tok, target)) return true;
    }
    return false;
}

/// Evaluates a CSS `@container` query string for `node_id` against its nearest matching
/// ancestor container box. Supports optional container name, `and`/`or`/`not`,
/// `min-*`/`max-*` prefixes, range syntax (`<`, `<=`, `>`, `>=`, `=`, chained ranges),
/// `width`, `height`, `inline-size`, `block-size`, `aspect-ratio`, and `orientation`.
pub fn evaluateContainerQuery(
    tree: *const LayoutTree,
    node_id: NodeId,
    raw_query: []const u8,
) ContainerError!bool {
    if (raw_query.len > max_container_query_len) return error.QueryTooLong;
    const trimmed = std.mem.trim(u8, raw_query, " \t\r\n");
    if (trimmed.len == 0) return error.InvalidContainerQuery;

    var pos: usize = 0;
    var target_name: []const u8 = "";

    // Optional leading container name before `(` or `not`
    if (trimmed[0] != '(') {
        const first_word = peekWord(trimmed, 0);
        if (first_word.len == 0) return error.InvalidContainerQuery;
        if (!std.ascii.eqlIgnoreCase(first_word, "not")) {
            target_name = first_word;
            pos = first_word.len;
            skipWs(trimmed, &pos);
            if (pos >= trimmed.len) return error.InvalidContainerQuery;
        }
    }

    var parser: QueryParser = .{
        .tree = tree,
        .node_id = node_id,
        .target_name = target_name,
        .src = trimmed,
        .pos = pos,
    };

    const result = try parser.parseCondition(0);
    skipWs(parser.src, &parser.pos);
    if (parser.pos != parser.src.len) return error.InvalidContainerQuery;
    return result;
}

/// Runs layout with `@container` rules evaluated against ancestor container boxes.
/// Enforces strict cycle prevention: restores base styles each pass, caps iterations
/// at `max_container_passes`, and detects ancestor container size mutation or rule
/// oscillation so layout always terminates deterministically.
pub fn layoutTreeWithContainerQueries(
    tree: *LayoutTree,
    rules: []const ContainerRule,
    measurer: TextMeasurer,
) (LayoutError || ContainerError)!ContainerLayoutReport {
    if (rules.len > max_container_rules) return error.TooManyRules;

    // Initial baseline layout pass.
    try positioning.layoutTree(tree, measurer);
    if (rules.len == 0) {
        return .{ .passes = 1, .matched_rules = 0, .converged = true, .cycle_prevented = false };
    }

    // Snapshot original styles for targeted nodes so rule transitions never accumulate stale patches.
    const base_styles = try tree.allocator.alloc(style_mod.LayoutStyle, rules.len);
    defer tree.allocator.free(base_styles);
    for (rules, 0..) |r, idx| {
        if (r.target_node >= tree.nodes.items.len) return error.InvalidNode;
        base_styles[idx] = tree.nodes.items[r.target_node].style;
    }

    const prev_matched = try tree.allocator.alloc(bool, rules.len);
    defer tree.allocator.free(prev_matched);
    @memset(prev_matched, false);

    const cur_matched = try tree.allocator.alloc(bool, rules.len);
    defer tree.allocator.free(cur_matched);
    @memset(cur_matched, false);

    // Snapshot container sizes from pass 0 to detect any illegal container-size oscillation.
    const prev_sizes = try tree.allocator.alloc(box.Size, tree.nodes.items.len);
    defer tree.allocator.free(prev_sizes);
    for (tree.nodes.items, 0..) |n, idx| {
        prev_sizes[idx] = .{ .w = n.geom.content.w, .h = n.geom.content.h };
    }

    var report: ContainerLayoutReport = .{ .passes = 1 };

    var pass: usize = 0;
    while (pass < max_container_passes) : (pass += 1) {
        var any_changed = false;
        var matched_count: usize = 0;

        for (rules, 0..) |r, idx| {
            const m = try evaluateContainerQuery(tree, r.target_node, r.query);
            cur_matched[idx] = m;
            if (m) matched_count += 1;
            if (m != prev_matched[idx]) any_changed = true;
        }

        report.matched_rules = matched_count;
        if (!any_changed) {
            report.converged = true;
            return report;
        }

        // Restore base styles for all targeted nodes, then apply currently matching patches in order.
        for (rules, 0..) |r, idx| {
            tree.nodes.items[r.target_node].style = base_styles[idx];
        }
        for (rules, 0..) |r, idx| {
            if (cur_matched[idx]) {
                r.when_matched.applyTo(&tree.nodes.items[r.target_node].style);
            }
        }

        try positioning.layoutTree(tree, measurer);
        report.passes += 1;

        // Cycle check: if any query container changed size after a descendant rule flipped,
        // stop immediately to prevent infinite container-query feedback loops.
        var container_mutated = false;
        for (tree.nodes.items, 0..) |n, idx| {
            if (n.style.container_type != .normal) {
                const dw = @abs(n.geom.content.w - prev_sizes[idx].w);
                const dh = @abs(n.geom.content.h - prev_sizes[idx].h);
                const block_matters = n.style.container_type == .size;
                if (dw > 0.01 or (block_matters and dh > 0.01)) {
                    container_mutated = true;
                }
                prev_sizes[idx] = .{ .w = n.geom.content.w, .h = n.geom.content.h };
            }
        }

        @memcpy(prev_matched, cur_matched);

        if (container_mutated) {
            report.converged = false;
            report.cycle_prevented = true;
            return report;
        }
    }

    report.converged = false;
    report.cycle_prevented = true;
    return report;
}

const CompareOp = enum {
    eq,
    lt,
    le,
    gt,
    ge,
};

const FeatureKind = enum {
    width,
    height,
    aspect_ratio,
    orientation,

    fn needsBlockSize(self: FeatureKind) bool {
        return switch (self) {
            .width => false,
            .height, .aspect_ratio, .orientation => true,
        };
    }
};

const QueryParser = struct {
    tree: *const LayoutTree,
    node_id: NodeId,
    target_name: []const u8,
    src: []const u8,
    pos: usize,

    fn parseCondition(self: *QueryParser, depth: usize) ContainerError!bool {
        if (depth > max_query_nesting_depth) return error.MaxDepthExceeded;
        skipWs(self.src, &self.pos);
        if (self.pos >= self.src.len) return error.InvalidContainerQuery;

        var acc = try self.parseNotOrTerm(depth);
        var mode: enum { none, and_op, or_op } = .none;

        while (true) {
            skipWs(self.src, &self.pos);
            if (self.pos >= self.src.len or self.src[self.pos] == ')') break;

            const kw = peekWord(self.src, self.pos);
            if (std.ascii.eqlIgnoreCase(kw, "and")) {
                if (mode == .or_op) return error.InvalidContainerQuery;
                mode = .and_op;
                self.pos += kw.len;
                const rhs = try self.parseNotOrTerm(depth);
                acc = acc and rhs;
            } else if (std.ascii.eqlIgnoreCase(kw, "or")) {
                if (mode == .and_op) return error.InvalidContainerQuery;
                mode = .or_op;
                self.pos += kw.len;
                const rhs = try self.parseNotOrTerm(depth);
                acc = acc or rhs;
            } else {
                break;
            }
        }

        return acc;
    }

    fn parseNotOrTerm(self: *QueryParser, depth: usize) ContainerError!bool {
        if (depth > max_query_nesting_depth) return error.MaxDepthExceeded;
        skipWs(self.src, &self.pos);
        const kw = peekWord(self.src, self.pos);
        if (std.ascii.eqlIgnoreCase(kw, "not")) {
            self.pos += kw.len;
            const inner = try self.parseParenGroup(depth + 1);
            return !inner;
        }
        return self.parseParenGroup(depth + 1);
    }

    fn parseParenGroup(self: *QueryParser, depth: usize) ContainerError!bool {
        if (depth > max_query_nesting_depth) return error.MaxDepthExceeded;
        skipWs(self.src, &self.pos);
        if (self.pos >= self.src.len or self.src[self.pos] != '(') return error.InvalidContainerQuery;
        self.pos += 1;
        skipWs(self.src, &self.pos);
        if (self.pos >= self.src.len) return error.InvalidContainerQuery;

        // Nested boolean expression `((width >= 300px) and ...)` or `(not (...))`
        if (self.src[self.pos] == '(' or std.ascii.eqlIgnoreCase(peekWord(self.src, self.pos), "not")) {
            const val = try self.parseCondition(depth + 1);
            skipWs(self.src, &self.pos);
            if (self.pos >= self.src.len or self.src[self.pos] != ')') return error.InvalidContainerQuery;
            self.pos += 1;
            return val;
        }

        // Leaf feature expression up to matching `)`
        const start = self.pos;
        while (self.pos < self.src.len and self.src[self.pos] != ')') : (self.pos += 1) {
            if (self.src[self.pos] == '(') return error.InvalidContainerQuery;
        }
        if (self.pos >= self.src.len or self.src[self.pos] != ')') return error.InvalidContainerQuery;
        const expr = std.mem.trim(u8, self.src[start..self.pos], " \t\r\n");
        self.pos += 1;
        if (expr.len == 0) return error.InvalidContainerQuery;

        return self.evalFeatureExpr(expr);
    }

    fn evalFeatureExpr(self: *const QueryParser, expr: []const u8) ContainerError!bool {
        // 1. Colon form: `min-width: 400px`, `orientation: landscape`, `aspect-ratio: 16/9`
        if (std.mem.indexOfScalar(u8, expr, ':')) |colon| {
            const name = std.mem.trim(u8, expr[0..colon], " \t\r\n");
            const val_str = std.mem.trim(u8, expr[colon + 1 ..], " \t\r\n");
            if (name.len == 0 or val_str.len == 0) return error.InvalidContainerQuery;

            if (std.ascii.eqlIgnoreCase(name, "orientation")) {
                const info = findQueryContainer(self.tree, self.node_id, self.target_name, true) orelse return false;
                if (std.ascii.eqlIgnoreCase(val_str, "landscape")) return info.width > info.height;
                if (std.ascii.eqlIgnoreCase(val_str, "portrait")) return info.height >= info.width;
                return error.InvalidContainerQuery;
            }

            var op: CompareOp = .eq;
            var feat_name = name;
            if (startsWithIgnoreCase(name, "min-")) {
                op = .ge;
                feat_name = name[4..];
            } else if (startsWithIgnoreCase(name, "max-")) {
                op = .le;
                feat_name = name[4..];
            }

            const feat = parseFeatureName(feat_name) orelse return error.InvalidContainerQuery;
            const rhs = parseFeatureValue(feat, val_str) orelse return error.InvalidContainerQuery;
            const info = findQueryContainer(self.tree, self.node_id, self.target_name, feat.needsBlockSize()) orelse return false;
            const actual = featureActualValue(feat, info) orelse return false;
            return compareValue(actual, op, rhs);
        }

        // 2. Range syntax: `width >= 400px`, `400px <= width`, `300px <= width <= 800px`
        var ops: [2]CompareOp = undefined;
        var parts: [3][]const u8 = undefined;
        var op_count: usize = 0;

        var seg_start: usize = 0;
        var i: usize = 0;
        while (i < expr.len) {
            if (matchCompareOp(expr, i)) |m| {
                if (op_count >= 2) return error.InvalidContainerQuery;
                parts[op_count] = std.mem.trim(u8, expr[seg_start..i], " \t\r\n");
                ops[op_count] = m.op;
                op_count += 1;
                i += m.len;
                seg_start = i;
            } else {
                i += 1;
            }
        }
        parts[op_count] = std.mem.trim(u8, expr[seg_start..], " \t\r\n");

        if (op_count == 0) {
            // Bare boolean feature context, e.g. `(width)` -> true if > 0
            const feat = parseFeatureName(parts[0]) orelse return error.InvalidContainerQuery;
            const info = findQueryContainer(self.tree, self.node_id, self.target_name, feat.needsBlockSize()) orelse return false;
            const actual = featureActualValue(feat, info) orelse return false;
            return actual > 0.0;
        }

        if (op_count == 1) {
            if (parts[0].len == 0 or parts[1].len == 0) return error.InvalidContainerQuery;
            if (parseFeatureName(parts[0])) |feat| {
                const rhs = parseFeatureValue(feat, parts[1]) orelse return error.InvalidContainerQuery;
                const info = findQueryContainer(self.tree, self.node_id, self.target_name, feat.needsBlockSize()) orelse return false;
                const actual = featureActualValue(feat, info) orelse return false;
                return compareValue(actual, ops[0], rhs);
            } else if (parseFeatureName(parts[1])) |feat| {
                const lhs = parseFeatureValue(feat, parts[0]) orelse return error.InvalidContainerQuery;
                const info = findQueryContainer(self.tree, self.node_id, self.target_name, feat.needsBlockSize()) orelse return false;
                const actual = featureActualValue(feat, info) orelse return false;
                return compareValue(lhs, ops[0], actual);
            } else {
                return error.InvalidContainerQuery;
            }
        }

        // Chained range: `val1 <op1> feature <op2> val2`
        if (parts[0].len == 0 or parts[1].len == 0 or parts[2].len == 0) return error.InvalidContainerQuery;
        const feat = parseFeatureName(parts[1]) orelse return error.InvalidContainerQuery;
        const lhs = parseFeatureValue(feat, parts[0]) orelse return error.InvalidContainerQuery;
        const rhs = parseFeatureValue(feat, parts[2]) orelse return error.InvalidContainerQuery;
        const info = findQueryContainer(self.tree, self.node_id, self.target_name, feat.needsBlockSize()) orelse return false;
        const actual = featureActualValue(feat, info) orelse return false;
        return compareValue(lhs, ops[0], actual) and compareValue(actual, ops[1], rhs);
    }
};

fn parseFeatureName(raw: []const u8) ?FeatureKind {
    if (std.ascii.eqlIgnoreCase(raw, "width") or std.ascii.eqlIgnoreCase(raw, "inline-size")) return .width;
    if (std.ascii.eqlIgnoreCase(raw, "height") or std.ascii.eqlIgnoreCase(raw, "block-size")) return .height;
    if (std.ascii.eqlIgnoreCase(raw, "aspect-ratio")) return .aspect_ratio;
    return null;
}

fn featureActualValue(feat: FeatureKind, info: ContainerInfo) ?f32 {
    return switch (feat) {
        .width => info.width,
        .height => info.height,
        .aspect_ratio => if (info.height > 0.0) info.width / info.height else null,
        .orientation => null,
    };
}

fn parseFeatureValue(feat: FeatureKind, raw: []const u8) ?f32 {
    const t = std.mem.trim(u8, raw, " \t\r\n");
    if (t.len == 0) return null;
    if (feat == .aspect_ratio) {
        if (std.mem.indexOfScalar(u8, t, '/')) |slash| {
            const num_s = std.mem.trim(u8, t[0..slash], " \t\r\n");
            const den_s = std.mem.trim(u8, t[slash + 1 ..], " \t\r\n");
            const num = std.fmt.parseFloat(f32, num_s) catch return null;
            const den = std.fmt.parseFloat(f32, den_s) catch return null;
            if (!std.math.isFinite(num) or !std.math.isFinite(den) or num < 0 or den <= 0) return null;
            return num / den;
        }
        const v = std.fmt.parseFloat(f32, t) catch return null;
        if (!std.math.isFinite(v) or v < 0) return null;
        return v;
    }

    // Length value (px, rem, em, or unitless 0)
    if (endsWithIgnoreCase(t, "px")) {
        const v = std.fmt.parseFloat(f32, t[0 .. t.len - 2]) catch return null;
        return if (std.math.isFinite(v)) v else null;
    }
    if (endsWithIgnoreCase(t, "rem") or endsWithIgnoreCase(t, "em")) {
        const suffix_len: usize = if (endsWithIgnoreCase(t, "rem")) 3 else 2;
        const v = std.fmt.parseFloat(f32, t[0 .. t.len - suffix_len]) catch return null;
        return if (std.math.isFinite(v)) v * 16.0 else null;
    }
    const v = std.fmt.parseFloat(f32, t) catch return null;
    return if (std.math.isFinite(v)) v else null;
}

fn compareValue(lhs: f32, op: CompareOp, rhs: f32) bool {
    const eps: f32 = 1.0e-4;
    return switch (op) {
        .eq => @abs(lhs - rhs) <= eps,
        .lt => lhs < rhs - eps,
        .le => lhs <= rhs + eps,
        .gt => lhs > rhs + eps,
        .ge => lhs >= rhs - eps,
    };
}

fn matchCompareOp(s: []const u8, i: usize) ?struct { op: CompareOp, len: usize } {
    if (i + 1 < s.len) {
        if (s[i] == '<' and s[i + 1] == '=') return .{ .op = .le, .len = 2 };
        if (s[i] == '>' and s[i + 1] == '=') return .{ .op = .ge, .len = 2 };
    }
    return switch (s[i]) {
        '<' => .{ .op = .lt, .len = 1 },
        '>' => .{ .op = .gt, .len = 1 },
        '=' => .{ .op = .eq, .len = 1 },
        else => null,
    };
}

fn skipWs(s: []const u8, pos: *usize) void {
    while (pos.* < s.len and isSpace(s[pos.*])) : (pos.* += 1) {}
}

fn peekWord(s: []const u8, start: usize) []const u8 {
    var i = start;
    while (i < s.len and !isSpace(s[i]) and s[i] != '(' and s[i] != ')') : (i += 1) {}
    return s[start..i];
}

fn isSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\r' or c == '\n';
}

fn startsWithIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (haystack.len < needle.len) return false;
    return std.ascii.eqlIgnoreCase(haystack[0..needle.len], needle);
}

fn endsWithIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (haystack.len < needle.len) return false;
    return std.ascii.eqlIgnoreCase(haystack[haystack.len - needle.len ..], needle);
}
