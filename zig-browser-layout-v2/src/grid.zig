const std = @import("std");
const box = @import("box.zig");
const flow = @import("flow.zig");
const table = @import("table.zig");

const NodeId = box.NodeId;
const LayoutTree = box.LayoutTree;
const LayoutError = box.LayoutError;
const TextMeasurer = box.TextMeasurer;
const TrackSize = box.TrackSize;
const TrackBreadth = box.TrackBreadth;

pub const ExpandedTrackList = struct {
    tracks: []TrackSize,
    auto_fit_start: usize = 0,
    auto_fit_end: usize = 0,

    pub fn deinit(self: *ExpandedTrackList, allocator: std.mem.Allocator) void {
        if (self.tracks.len > 0) allocator.free(self.tracks);
        self.* = .{ .tracks = &.{} };
    }
};

/// Parses a CSS grid track template string such as:
/// - `"100px 1fr 2fr auto"`
/// - `"repeat(3, 1fr)"`
/// - `"repeat(2, minmax(80px, 1fr))"`
/// - `"min-content max-content fit-content(120px)"`
/// For `repeat(auto-fill|auto-fit, ...)`, use `expandTrackTemplate` which resolves
/// the repeat count against the container's available size.
pub fn parseTrackList(allocator: std.mem.Allocator, spec: []const u8) LayoutError![]TrackSize {
    const expanded = try expandTrackTemplate(allocator, spec, 0, 0);
    return expanded.tracks;
}

/// Parses and expands a CSS grid track template string including `repeat(auto-fill|auto-fit, ...)`,
/// `repeat(N, ...)`, `minmax(min, max)`, `min-content`, `max-content`, and `fit-content(len)`.
pub fn expandTrackTemplate(
    allocator: std.mem.Allocator,
    spec: []const u8,
    available_size: f32,
    gap: f32,
) LayoutError!ExpandedTrackList {
    var prefix: std.ArrayList(TrackSize) = .empty;
    defer prefix.deinit(allocator);
    var auto_pattern: std.ArrayList(TrackSize) = .empty;
    defer auto_pattern.deinit(allocator);
    var suffix: std.ArrayList(TrackSize) = .empty;
    defer suffix.deinit(allocator);

    var auto_mode: box.GridAutoRepeatMode = .none;

    var i: usize = 0;
    while (i < spec.len) {
        while (i < spec.len and isSpace(spec[i])) : (i += 1) {}
        if (i >= spec.len) break;

        if (startsWithIgnoreCase(spec[i..], "repeat(")) {
            const open_paren = i + "repeat".len;
            const close_paren = findMatchingParen(spec, open_paren) orelse return error.InvalidTrackSpec;
            const inner = spec[open_paren + 1 .. close_paren];
            const comma = findTopLevelComma(inner) orelse return error.InvalidTrackSpec;
            const count_str = std.mem.trim(u8, inner[0..comma], " \t\r\n");
            const body_str = std.mem.trim(u8, inner[comma + 1 ..], " \t\r\n");
            if (body_str.len == 0) return error.InvalidTrackSpec;

            var body_tracks: std.ArrayList(TrackSize) = .empty;
            defer body_tracks.deinit(allocator);
            try parseFlatTrackSequence(allocator, body_str, &body_tracks);
            if (body_tracks.items.len == 0) return error.InvalidTrackSpec;

            if (std.ascii.eqlIgnoreCase(count_str, "auto-fill") or std.ascii.eqlIgnoreCase(count_str, "auto-fit")) {
                if (auto_mode != .none) return error.InvalidTrackSpec;
                auto_mode = if (std.ascii.eqlIgnoreCase(count_str, "auto-fit")) .auto_fit else .auto_fill;
                for (body_tracks.items) |tr| {
                    try auto_pattern.append(allocator, tr);
                }
            } else {
                const count = std.fmt.parseInt(usize, count_str, 10) catch return error.InvalidTrackSpec;
                if (count == 0) return error.InvalidTrackSpec;
                if (count > box.max_grid_tracks) return error.TooManyTracks;
                const dest = if (auto_mode == .none) &prefix else &suffix;
                for (0..count) |_| {
                    for (body_tracks.items) |tr| {
                        if (dest.items.len >= box.max_grid_tracks) return error.TooManyTracks;
                        try dest.append(allocator, tr);
                    }
                }
            }
            i = close_paren + 1;
            continue;
        }

        const tok = nextTopLevelToken(spec, &i) orelse return error.InvalidTrackSpec;
        const tr = parseSingleTrack(tok) orelse return error.InvalidTrackSpec;
        const dest = if (auto_mode == .none) &prefix else &suffix;
        if (dest.items.len >= box.max_grid_tracks) return error.TooManyTracks;
        try dest.append(allocator, tr);
    }

    var result: std.ArrayList(TrackSize) = .empty;
    errdefer result.deinit(allocator);

    for (prefix.items) |tr| {
        if (result.items.len >= box.max_grid_tracks) return error.TooManyTracks;
        try result.append(allocator, tr);
    }

    var auto_fit_start: usize = 0;
    var auto_fit_end: usize = 0;

    if (auto_mode != .none and auto_pattern.items.len > 0) {
        const avail = box.sanitizeNonNeg(available_size);
        const eff_gap = box.sanitizeNonNeg(gap);

        var fixed_outer: f32 = 0;
        for (prefix.items) |tr| fixed_outer += trackMinContribution(tr, avail);
        for (suffix.items) |tr| fixed_outer += trackMinContribution(tr, avail);
        const outer_count = prefix.items.len + suffix.items.len;

        var pattern_min: f32 = 0;
        for (auto_pattern.items) |tr| pattern_min += trackMinContribution(tr, avail);
        if (auto_pattern.items.len > 1) {
            pattern_min += eff_gap * @as(f32, @floatFromInt(auto_pattern.items.len - 1));
        }

        var repeats: usize = 1;
        if (avail > 0 and pattern_min > 0) {
            const outer_gaps = if (outer_count > 0) eff_gap * @as(f32, @floatFromInt(outer_count)) else 0.0;
            const rem = @max(0.0, avail - fixed_outer - outer_gaps);
            const denom = pattern_min + eff_gap;
            if (denom > 0) {
                const raw = @floor((rem + eff_gap) / denom);
                if (raw >= 1.0) {
                    const max_slots = (box.max_grid_tracks -| (prefix.items.len + suffix.items.len)) / auto_pattern.items.len;
                    const clamped: usize = @intFromFloat(@min(raw, @as(f32, @floatFromInt(@max(1, max_slots)))));
                    repeats = @max(1, clamped);
                }
            }
        }

        const start_idx = result.items.len;
        for (0..repeats) |_| {
            for (auto_pattern.items) |tr| {
                if (result.items.len + suffix.items.len >= box.max_grid_tracks) break;
                try result.append(allocator, tr);
            }
        }
        if (auto_mode == .auto_fit) {
            auto_fit_start = start_idx;
            auto_fit_end = result.items.len;
        }
    }

    for (suffix.items) |tr| {
        if (result.items.len >= box.max_grid_tracks) return error.TooManyTracks;
        try result.append(allocator, tr);
    }

    return .{
        .tracks = try result.toOwnedSlice(allocator),
        .auto_fit_start = auto_fit_start,
        .auto_fit_end = auto_fit_end,
    };
}

fn trackMinContribution(tr: TrackSize, avail: f32) f32 {
    return switch (tr) {
        .px => |v| box.sanitizeNonNeg(v),
        .pct => |p| box.sanitizeNonNeg(avail * p * 0.01),
        .fit_content => |v| box.sanitizeNonNeg(v),
        .minmax => |mm| switch (mm.min) {
            .px => |v| box.sanitizeNonNeg(v),
            .pct => |p| box.sanitizeNonNeg(avail * p * 0.01),
            else => switch (mm.max) {
                .px => |v| box.sanitizeNonNeg(v),
                .pct => |p| box.sanitizeNonNeg(avail * p * 0.01),
                else => 0,
            },
        },
        else => 0,
    };
}

fn parseFlatTrackSequence(allocator: std.mem.Allocator, spec: []const u8, out: *std.ArrayList(TrackSize)) LayoutError!void {
    var i: usize = 0;
    while (i < spec.len) {
        while (i < spec.len and isSpace(spec[i])) : (i += 1) {}
        if (i >= spec.len) break;
        const tok = nextTopLevelToken(spec, &i) orelse return error.InvalidTrackSpec;
        const tr = parseSingleTrack(tok) orelse return error.InvalidTrackSpec;
        if (out.items.len >= box.max_grid_tracks) return error.TooManyTracks;
        try out.append(allocator, tr);
    }
}

fn nextTopLevelToken(spec: []const u8, pos: *usize) ?[]const u8 {
    const start = pos.*;
    var depth: usize = 0;
    var i = start;
    while (i < spec.len) : (i += 1) {
        const c = spec[i];
        if (c == '(') {
            depth += 1;
        } else if (c == ')') {
            if (depth == 0) return null;
            depth -= 1;
        } else if (depth == 0 and isSpace(c)) {
            break;
        }
    }
    if (depth != 0) return null;
    pos.* = i;
    return spec[start..i];
}

fn findMatchingParen(s: []const u8, open_idx: usize) ?usize {
    if (open_idx >= s.len or s[open_idx] != '(') return null;
    var depth: usize = 0;
    var i = open_idx;
    while (i < s.len) : (i += 1) {
        if (s[i] == '(') {
            depth += 1;
        } else if (s[i] == ')') {
            depth -= 1;
            if (depth == 0) return i;
        }
    }
    return null;
}

fn findTopLevelComma(s: []const u8) ?usize {
    var depth: usize = 0;
    for (s, 0..) |c, idx| {
        if (c == '(') {
            depth += 1;
        } else if (c == ')') {
            if (depth > 0) depth -= 1;
        } else if (c == ',' and depth == 0) {
            return idx;
        }
    }
    return null;
}

fn parseTrackBreadth(raw: []const u8) ?TrackBreadth {
    const t = std.mem.trim(u8, raw, " \t\r\n");
    if (t.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(t, "auto")) return .auto;
    if (std.ascii.eqlIgnoreCase(t, "min-content")) return .min_content;
    if (std.ascii.eqlIgnoreCase(t, "max-content")) return .max_content;
    if (endsWithIgnoreCase(t, "fr")) {
        const v = std.fmt.parseFloat(f32, t[0 .. t.len - 2]) catch return null;
        if (!std.math.isFinite(v) or v < 0) return null;
        return .{ .fr = v };
    }
    if (endsWithIgnoreCase(t, "px")) {
        const v = std.fmt.parseFloat(f32, t[0 .. t.len - 2]) catch return null;
        if (!std.math.isFinite(v) or v < 0) return null;
        return .{ .px = v };
    }
    if (std.mem.endsWith(u8, t, "%")) {
        const v = std.fmt.parseFloat(f32, t[0 .. t.len - 1]) catch return null;
        if (!std.math.isFinite(v) or v < 0) return null;
        return .{ .pct = v };
    }
    const v = std.fmt.parseFloat(f32, t) catch return null;
    if (!std.math.isFinite(v) or v < 0) return null;
    return .{ .px = v };
}

fn parseSingleTrack(raw: []const u8) ?TrackSize {
    const t = std.mem.trim(u8, raw, " \t\r\n");
    if (t.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(t, "auto")) return .auto;
    if (std.ascii.eqlIgnoreCase(t, "min-content")) return .min_content;
    if (std.ascii.eqlIgnoreCase(t, "max-content")) return .max_content;

    if (startsWithIgnoreCase(t, "fit-content(") and t[t.len - 1] == ')') {
        const inner = std.mem.trim(u8, t["fit-content(".len .. t.len - 1], " \t\r\n");
        const num_str = if (endsWithIgnoreCase(inner, "px")) inner[0 .. inner.len - 2] else inner;
        const v = std.fmt.parseFloat(f32, num_str) catch return null;
        if (!std.math.isFinite(v) or v < 0) return null;
        return .{ .fit_content = v };
    }

    if (startsWithIgnoreCase(t, "minmax(") and t[t.len - 1] == ')') {
        const inner = t["minmax(".len .. t.len - 1];
        const comma = findTopLevelComma(inner) orelse return null;
        const min_b = parseTrackBreadth(inner[0..comma]) orelse return null;
        const max_b = parseTrackBreadth(inner[comma + 1 ..]) orelse return null;
        // Per CSS Grid Level 1, `<flex>` is invalid as the minimum of `minmax()`.
        if (min_b == .fr) return null;
        return .{ .minmax = .{ .min = min_b, .max = max_b } };
    }

    if (endsWithIgnoreCase(t, "fr")) {
        const v = std.fmt.parseFloat(f32, t[0 .. t.len - 2]) catch return null;
        if (!std.math.isFinite(v) or v < 0) return null;
        return .{ .fr = v };
    }
    if (endsWithIgnoreCase(t, "px")) {
        const v = std.fmt.parseFloat(f32, t[0 .. t.len - 2]) catch return null;
        if (!std.math.isFinite(v) or v < 0) return null;
        return .{ .px = v };
    }
    if (std.mem.endsWith(u8, t, "%")) {
        const v = std.fmt.parseFloat(f32, t[0 .. t.len - 1]) catch return null;
        if (!std.math.isFinite(v) or v < 0) return null;
        return .{ .pct = v };
    }
    const v = std.fmt.parseFloat(f32, t) catch return null;
    if (!std.math.isFinite(v) or v < 0) return null;
    return .{ .px = v };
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

const PlacedItem = struct {
    id: NodeId,
    col: usize,
    col_span: usize,
    row: usize,
    row_span: usize,
    ascent: f32 = 0,
    descent: f32 = 0,
    saved_scroll_x: f32 = 0,
    saved_scroll_y: f32 = 0,
};

/// Lays out a CSS Grid container's in-flow children. Returns the container's content height.
pub fn layoutGrid(
    tree: *LayoutTree,
    container_id: NodeId,
    content_x: f32,
    content_y: f32,
    content_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
) LayoutError!f32 {
    if (depth > box.max_depth) return error.MaxDepthExceeded;
    const gs = tree.nodes.items[container_id].style;
    const col_gap = box.sanitizeNonNeg(gs.column_gap);
    const row_gap = box.sanitizeNonNeg(gs.row_gap);

    var expanded_cols: ExpandedTrackList = .{ .tracks = &.{} };
    defer expanded_cols.deinit(tree.allocator);
    if (gs.grid_template_columns.len == 0 and gs.grid_template_columns_spec.len > 0) {
        expanded_cols = try expandTrackTemplate(tree.allocator, gs.grid_template_columns_spec, content_w, col_gap);
    }
    const col_defs: []const TrackSize = if (gs.grid_template_columns.len > 0)
        gs.grid_template_columns
    else
        expanded_cols.tracks;

    const spec_h = box.contentSizeFromSpecified(gs, null, gs.height.resolve(containing_h)).h;
    var expanded_rows: ExpandedTrackList = .{ .tracks = &.{} };
    defer expanded_rows.deinit(tree.allocator);
    if (gs.grid_template_rows.len == 0 and gs.grid_template_rows_spec.len > 0) {
        expanded_rows = try expandTrackTemplate(tree.allocator, gs.grid_template_rows_spec, spec_h orelse 0, row_gap);
    }
    const row_defs: []const TrackSize = if (gs.grid_template_rows.len > 0)
        gs.grid_template_rows
    else
        expanded_rows.tracks;

    var col_count: usize = if (col_defs.len > 0) col_defs.len else 1;
    if (col_count > box.max_grid_tracks) return error.TooManyTracks;

    const child_count = tree.nodes.items[container_id].children.items.len;
    if (child_count == 0) return 0;

    // Collect in-flow items and compute required column count from explicit placements.
    var active: std.ArrayList(NodeId) = .empty;
    defer active.deinit(tree.allocator);
    for (0..child_count) |ci| {
        const cid = tree.nodes.items[container_id].children.items[ci];
        const s = tree.nodes.items[cid].style;
        if (s.display == .none) {
            tree.syncBoxes(cid, .{ .x = content_x, .y = content_y, .w = 0, .h = 0 });
            continue;
        }
        if (s.position == .absolute or s.position == .fixed) continue;
        try active.append(tree.allocator, cid);
        const c_span: usize = @max(1, s.grid_column_span);
        if (s.grid_column_start > 0) {
            const c_end = @as(usize, s.grid_column_start - 1) + c_span;
            if (c_end > col_count) col_count = c_end;
        } else if (c_span > col_count) {
            col_count = c_span;
        }
    }

    if (col_count > box.max_grid_tracks) return error.TooManyTracks;
    if (active.items.len == 0) return 0;

    // Track occupancy grid (row-major).
    var row_count: usize = @max(1, row_defs.len);
    var occupied: std.ArrayList(bool) = .empty;
    defer occupied.deinit(tree.allocator);
    try ensureGridRows(tree.allocator, &occupied, col_count, row_count);

    var placed: std.ArrayList(PlacedItem) = .empty;
    defer placed.deinit(tree.allocator);

    // 1. Place explicitly positioned items first.
    for (active.items) |cid| {
        const s = tree.nodes.items[cid].style;
        if (s.grid_column_start == 0 and s.grid_row_start == 0) continue;

        const c_span: usize = @max(1, s.grid_column_span);
        const r_span: usize = @max(1, s.grid_row_span);
        var col: usize = if (s.grid_column_start > 0) s.grid_column_start - 1 else 0;
        var row: usize = if (s.grid_row_start > 0) s.grid_row_start - 1 else 0;

        if (s.grid_row_start == 0) {
            const clamped_c_span = @min(c_span, col_count);
            while (true) {
                const need_rows = row + r_span;
                if (need_rows > row_count) {
                    if (need_rows * col_count > box.max_grid_cells) return error.TooManyCells;
                    row_count = need_rows;
                    try ensureGridRows(tree.allocator, &occupied, col_count, row_count);
                }
                if (isFree(occupied.items, col_count, row, col, r_span, clamped_c_span)) break;
                row += 1;
            }
            markOccupied(occupied.items, col_count, row, col, r_span, clamped_c_span);
            try placed.append(tree.allocator, .{
                .id = cid,
                .col = col,
                .col_span = clamped_c_span,
                .row = row,
                .row_span = r_span,
            });
        } else if (s.grid_column_start == 0) {
            const need_rows = row + r_span;
            if (need_rows > row_count) {
                if (need_rows * col_count > box.max_grid_cells) return error.TooManyCells;
                row_count = need_rows;
                try ensureGridRows(tree.allocator, &occupied, col_count, row_count);
            }
            while (true) {
                if (col + c_span > col_count) {
                    const new_cols = col + c_span;
                    if (new_cols > box.max_grid_tracks) return error.TooManyTracks;
                    if (row_count * new_cols > box.max_grid_cells) return error.TooManyCells;
                    try expandGridCols(tree.allocator, &occupied, col_count, new_cols, row_count);
                    col_count = new_cols;
                }
                if (isFree(occupied.items, col_count, row, col, r_span, c_span)) break;
                col += 1;
            }
            markOccupied(occupied.items, col_count, row, col, r_span, c_span);
            try placed.append(tree.allocator, .{
                .id = cid,
                .col = col,
                .col_span = c_span,
                .row = row,
                .row_span = r_span,
            });
        } else {
            const clamped_c_span = @min(c_span, col_count);
            const need_rows = row + r_span;
            if (need_rows > row_count) {
                if (need_rows * col_count > box.max_grid_cells) return error.TooManyCells;
                row_count = need_rows;
                try ensureGridRows(tree.allocator, &occupied, col_count, row_count);
            }
            markOccupied(occupied.items, col_count, row, col, r_span, clamped_c_span);
            try placed.append(tree.allocator, .{
                .id = cid,
                .col = col,
                .col_span = clamped_c_span,
                .row = row,
                .row_span = r_span,
            });
        }
    }

    // 2. Auto-place remaining items in row-major order.
    var cursor_row: usize = 0;
    var cursor_col: usize = 0;
    for (active.items) |cid| {
        const s = tree.nodes.items[cid].style;
        if (s.grid_column_start != 0 or s.grid_row_start != 0) continue;

        const c_span: usize = @min(@max(1, s.grid_column_span), col_count);
        const r_span: usize = @max(1, s.grid_row_span);

        var placed_ok = false;
        while (!placed_ok) {
            if (cursor_col + c_span > col_count) {
                cursor_col = 0;
                cursor_row += 1;
            }
            const need_rows = cursor_row + r_span;
            if (need_rows > row_count) {
                if (need_rows * col_count > box.max_grid_cells) return error.TooManyCells;
                row_count = need_rows;
                try ensureGridRows(tree.allocator, &occupied, col_count, row_count);
            }
            if (isFree(occupied.items, col_count, cursor_row, cursor_col, r_span, c_span)) {
                markOccupied(occupied.items, col_count, cursor_row, cursor_col, r_span, c_span);
                try placed.append(tree.allocator, .{
                    .id = cid,
                    .col = cursor_col,
                    .col_span = c_span,
                    .row = cursor_row,
                    .row_span = r_span,
                });
                cursor_col += c_span;
                placed_ok = true;
            } else {
                cursor_col += 1;
            }
        }
    }

    // Compute per-column intrinsic contributions and track occupancy (for `auto-fit` collapse).
    var col_min_c: [box.max_grid_tracks]f32 = @splat(0);
    var col_max_c: [box.max_grid_tracks]f32 = @splat(0);
    var col_occupied: [box.max_grid_tracks]bool = @splat(false);

    for (placed.items) |it| {
        for (it.col..it.col + it.col_span) |c| {
            col_occupied[c] = true;
        }
        if (it.col_span == 1) {
            const s = tree.nodes.items[it.id].style;
            const extra_h = s.margin.horiz() + s.border.horiz() + s.padding.horiz();
            const iw = table.measureNodeIntrinsicWidths(tree, it.id, measurer, depth);
            const item_min = if (s.width.resolve(content_w)) |sw|
                (if (s.box_sizing == .border_box) sw + s.margin.horiz() else sw + extra_h)
            else
                iw.min_w + extra_h;
            const item_max = if (s.width.resolve(content_w)) |sw|
                (if (s.box_sizing == .border_box) sw + s.margin.horiz() else sw + extra_h)
            else
                iw.max_w + extra_h;
            col_min_c[it.col] = @max(col_min_c[it.col], item_min);
            col_max_c[it.col] = @max(col_max_c[it.col], item_max);
        }
    }

    // Resolve column widths (supporting minmax, min-content, max-content, fit-content, auto-fit collapse).
    var col_widths: [box.max_grid_tracks]f32 = @splat(0);
    var col_collapsed: [box.max_grid_tracks]bool = @splat(false);
    resolveColumnTracks(
        col_defs,
        col_count,
        content_w,
        col_gap,
        col_min_c[0..col_count],
        col_max_c[0..col_count],
        col_occupied[0..col_count],
        expanded_cols.auto_fit_start,
        expanded_cols.auto_fit_end,
        col_widths[0..col_count],
        col_collapsed[0..col_count],
    );

    // Precompute column X offsets (skipping gaps after collapsed auto-fit tracks).
    var col_x: [box.max_grid_tracks]f32 = @splat(0);
    var x_acc: f32 = 0;
    var seen_active_col = false;
    for (0..col_count) |c| {
        if (!col_collapsed[c]) {
            if (seen_active_col) x_acc += col_gap;
            col_x[c] = x_acc;
            x_acc += col_widths[c];
            seen_active_col = true;
        } else {
            col_x[c] = x_acc;
        }
    }

    // Resolve row heights: first initialize definite rows, then measure items, then resolve intrinsic/fr rows.
    const row_heights = try tree.allocator.alloc(f32, row_count);
    defer tree.allocator.free(row_heights);
    @memset(row_heights, 0);

    for (0..row_count) |r| {
        const tr: TrackSize = rowTrackDef(row_defs, r);
        row_heights[r] = switch (tr) {
            .px => |v| box.sanitizeNonNeg(v),
            .pct => |p| if (spec_h) |sh| box.sanitizeNonNeg(sh * p * 0.01) else 0,
            .minmax => |mm| switch (mm.min) {
                .px => |v| box.sanitizeNonNeg(v),
                .pct => |p| if (spec_h) |sh| box.sanitizeNonNeg(sh * p * 0.01) else 0,
                else => 0,
            },
            .fr, .auto, .min_content, .max_content, .fit_content => 0,
        };
    }

    const total_row_gaps: f32 = if (row_count > 1) row_gap * @as(f32, @floatFromInt(row_count - 1)) else 0;
    const avail_row_h: ?f32 = if (spec_h) |sh| @max(0.0, sh - total_row_gaps) else null;

    // Measure each item at its cell width (or shrink-to-fit width when non-stretch justify).
    for (placed.items) |*it| {
        const s = tree.nodes.items[it.id].style;
        const cell_w = spanExtent(col_widths[0..col_count], col_collapsed[0..col_count], it.col, it.col_span, col_gap);
        const cell_avail_h = spanHeight(row_heights, it.row, it.row_span, row_gap);

        const j_mode = s.effectiveJustify(gs.justify_items);
        const layout_w: f32 = if (j_mode != .stretch and s.width == .auto) blk: {
            const iw = table.measureNodeIntrinsicWidths(tree, it.id, measurer, depth);
            const extra_h = s.margin.horiz() + s.border.horiz() + s.padding.horiz();
            const avail_inner = @max(0.0, cell_w - extra_h);
            const stf = @min(@max(iw.min_w, avail_inner), iw.max_w);
            break :blk @min(cell_w, stf + extra_h);
        } else cell_w;

        it.saved_scroll_x = tree.nodes.items[it.id].scroll_x;
        it.saved_scroll_y = tree.nodes.items[it.id].scroll_y;
        const measure_h: f32 = if (s.height == .pct) 0.0 else cell_avail_h;
        try flow.layoutNode(tree, it.id, content_x, content_y, layout_w, measure_h, measurer, depth);

        const cg = tree.nodes.items[it.id].geom;
        const item_h = cg.margin.h;
        const raw_base = if (cg.baseline > 0) cg.baseline else cg.content.h;
        it.ascent = @min(cg.border.h, s.border.top + s.padding.top + raw_base);
        it.descent = @max(0.0, cg.border.h - it.ascent);

        if (it.row_span == 1) {
            const tr = rowTrackDef(row_defs, it.row);
            if (rowTrackAcceptsContent(tr, avail_row_h)) {
                row_heights[it.row] = @max(row_heights[it.row], clampRowTrackHeight(tr, item_h, spec_h));
            }
        }
    }

    // Account for baseline-aligned items in each row so row height accommodates max_ascent + max_descent.
    const row_max_ascent = try tree.allocator.alloc(f32, row_count);
    defer tree.allocator.free(row_max_ascent);
    @memset(row_max_ascent, 0);

    const row_max_descent = try tree.allocator.alloc(f32, row_count);
    defer tree.allocator.free(row_max_descent);
    @memset(row_max_descent, 0);

    const row_has_baseline = try tree.allocator.alloc(bool, row_count);
    defer tree.allocator.free(row_has_baseline);
    @memset(row_has_baseline, false);

    for (placed.items) |it| {
        if (it.row_span != 1) continue;
        const s = tree.nodes.items[it.id].style;
        if (s.effectiveAlign(gs.align_items) == .baseline) {
            row_has_baseline[it.row] = true;
            row_max_ascent[it.row] = @max(row_max_ascent[it.row], it.ascent + s.margin.top);
            row_max_descent[it.row] = @max(row_max_descent[it.row], it.descent + s.margin.bottom);
        }
    }
    for (0..row_count) |r| {
        if (row_has_baseline[r]) {
            const tr = rowTrackDef(row_defs, r);
            if (rowTrackAcceptsContent(tr, avail_row_h)) {
                row_heights[r] = @max(row_heights[r], clampRowTrackHeight(tr, row_max_ascent[r] + row_max_descent[r], spec_h));
            }
        }
    }

    // Multi-row spanning items distribute any deficit across their spanned intrinsic/auto/fr tracks.
    for (placed.items) |it| {
        if (it.row_span <= 1) continue;
        const item_h = tree.nodes.items[it.id].geom.margin.h;
        const cur_h = spanHeight(row_heights, it.row, it.row_span, row_gap);
        if (item_h <= cur_h) continue;

        var growable: usize = 0;
        for (it.row..it.row + it.row_span) |r| {
            if (rowTrackAcceptsContent(rowTrackDef(row_defs, r), avail_row_h)) {
                growable += 1;
            }
        }
        if (growable > 0) {
            const add = (item_h - cur_h) / @as(f32, @floatFromInt(growable));
            for (it.row..it.row + it.row_span) |r| {
                const tr = rowTrackDef(row_defs, r);
                if (rowTrackAcceptsContent(tr, avail_row_h)) {
                    row_heights[r] = clampRowTrackHeight(tr, row_heights[r] + add, spec_h);
                }
            }
        }
    }

    // Distribute remaining space to `fr` and `minmax(..., Xfr)` row tracks.
    var total_fr: f32 = 0;
    for (0..row_count) |r| {
        total_fr += rowTrackFlexFactor(rowTrackDef(row_defs, r));
    }
    if (total_fr > 0) {
        if (avail_row_h) |ah| {
            const frozen_fr = try tree.allocator.alloc(bool, row_count);
            defer tree.allocator.free(frozen_fr);
            @memset(frozen_fr, false);

            var fixed_sum: f32 = 0;
            for (0..row_count) |r| {
                if (rowTrackFlexFactor(rowTrackDef(row_defs, r)) == 0) fixed_sum += row_heights[r];
            }

            var iter: usize = 0;
            while (iter < row_count) : (iter += 1) {
                var active_fr: f32 = 0;
                var frozen_sum: f32 = 0;
                for (0..row_count) |r| {
                    const f = rowTrackFlexFactor(rowTrackDef(row_defs, r));
                    if (f > 0) {
                        if (frozen_fr[r]) {
                            frozen_sum += row_heights[r];
                        } else {
                            active_fr += f;
                        }
                    }
                }
                if (active_fr <= 0) break;
                const rem = @max(0.0, ah - fixed_sum - frozen_sum);
                const fr_unit = rem / active_fr;

                var froze_any = false;
                for (0..row_count) |r| {
                    const f = rowTrackFlexFactor(rowTrackDef(row_defs, r));
                    if (f > 0 and !frozen_fr[r]) {
                        const share = f * fr_unit;
                        if (share < row_heights[r]) {
                            frozen_fr[r] = true;
                            froze_any = true;
                        }
                    }
                }
                if (!froze_any) {
                    for (0..row_count) |r| {
                        const f = rowTrackFlexFactor(rowTrackDef(row_defs, r));
                        if (f > 0 and !frozen_fr[r]) {
                            row_heights[r] = f * fr_unit;
                        }
                    }
                    break;
                }
            }
        } else {
            var fr_unit: f32 = 0;
            for (0..row_count) |r| {
                const f = rowTrackFlexFactor(rowTrackDef(row_defs, r));
                if (f > 0) fr_unit = @max(fr_unit, row_heights[r] / f);
            }
            for (0..row_count) |r| {
                const f = rowTrackFlexFactor(rowTrackDef(row_defs, r));
                if (f > 0) row_heights[r] = @max(row_heights[r], f * fr_unit);
            }
        }
    }

    // Precompute row Y offsets.
    const row_y = try tree.allocator.alloc(f32, row_count);
    defer tree.allocator.free(row_y);
    var y_acc: f32 = 0;
    for (0..row_count) |r| {
        row_y[r] = y_acc;
        y_acc += row_heights[r] + row_gap;
    }

    // Final placement of each item inside its cell with `justify-self`, `align-self`, and `baseline`.
    for (placed.items) |it| {
        const s = tree.nodes.items[it.id].style;
        const cell_x = content_x + col_x[it.col];
        const cell_y = content_y + row_y[it.row];
        const cell_w = spanExtent(col_widths[0..col_count], col_collapsed[0..col_count], it.col, it.col_span, col_gap);
        const cell_h = spanHeight(row_heights, it.row, it.row_span, row_gap);

        const j_mode = s.effectiveJustify(gs.justify_items);
        const a_mode = s.effectiveAlign(gs.align_items);

        const needs_pct_relayout = (s.height == .pct) or (s.min_height == .pct) or (s.max_height == .pct);
        if (needs_pct_relayout) {
            const layout_w: f32 = if (j_mode != .stretch and s.width == .auto) blk: {
                const iw = table.measureNodeIntrinsicWidths(tree, it.id, measurer, depth);
                const extra_h = s.margin.horiz() + s.border.horiz() + s.padding.horiz();
                const avail_inner = @max(0.0, cell_w - extra_h);
                const stf = @min(@max(iw.min_w, avail_inner), iw.max_w);
                break :blk @min(cell_w, stf + extra_h);
            } else cell_w;
            try flow.layoutNode(tree, it.id, cell_x, cell_y, layout_w, cell_h, measurer, depth);
        }

        const cg = tree.nodes.items[it.id].geom;

        // Horizontal alignment (`justify-self` / `justify-items`).
        const avail_w = @max(0.0, cell_w - s.margin.horiz());
        var final_border_w = cg.border.w;
        var target_border_x = cell_x + s.margin.left;

        switch (j_mode) {
            .stretch => {
                if (s.width == .auto and s.effectiveAspectRatio() == null and tree.nodes.items[it.id].kind != .image) {
                    const pad_border_h = s.padding.horiz() + s.border.horiz();
                    const desired_cw = box.clampAxis(
                        @max(0.0, avail_w - pad_border_h),
                        s.min_width,
                        s.max_width,
                        cell_w,
                        s.box_sizing,
                        pad_border_h,
                    );
                    final_border_w = desired_cw + pad_border_h;
                }
            },
            .flex_start, .baseline => {},
            .center => target_border_x = cell_x + s.margin.left + (avail_w - final_border_w) * 0.5,
            .flex_end => target_border_x = cell_x + cell_w - s.margin.right - final_border_w,
        }

        // Vertical alignment (`align-self` / `align-items`).
        const avail_h = @max(0.0, cell_h - s.margin.vert());
        var final_border_h = cg.border.h;
        var target_border_y = cell_y + s.margin.top;

        switch (a_mode) {
            .stretch => {
                if (s.height == .auto and s.effectiveAspectRatio() == null and tree.nodes.items[it.id].kind != .image) {
                    const pad_border_v = s.padding.vert() + s.border.vert();
                    const desired_ch = box.clampAxis(
                        @max(0.0, avail_h - pad_border_v),
                        s.min_height,
                        s.max_height,
                        cell_h,
                        s.box_sizing,
                        pad_border_v,
                    );
                    final_border_h = desired_ch + pad_border_v;
                }
            },
            .flex_start => {},
            .center => target_border_y = cell_y + s.margin.top + (avail_h - final_border_h) * 0.5,
            .flex_end => target_border_y = cell_y + cell_h - s.margin.bottom - final_border_h,
            .baseline => {
                if (it.row_span == 1) {
                    const shift = @max(0.0, row_max_ascent[it.row] - (it.ascent + s.margin.top));
                    target_border_y = cell_y + s.margin.top + shift;
                }
            },
        }

        const dx = target_border_x - cg.border.x;
        const dy = target_border_y - cg.border.y;
        if (dx != 0 or dy != 0) {
            tree.shiftSubtree(it.id, dx, dy, depth);
        }

        if (final_border_w != cg.border.w or final_border_h != cg.border.h) {
            const shifted = tree.nodes.items[it.id].geom.content;
            tree.syncBoxes(it.id, .{
                .x = shifted.x,
                .y = shifted.y,
                .w = @max(0.0, final_border_w - s.padding.horiz() - s.border.horiz()),
                .h = @max(0.0, final_border_h - s.padding.vert() - s.border.vert()),
            });
        }
        if (s.overflow_x.clips() or s.overflow_y.clips()) {
            tree.nodes.items[it.id].scroll_x = it.saved_scroll_x;
            tree.nodes.items[it.id].scroll_y = it.saved_scroll_y;
            flow.finalizeScrollBounds(tree, it.id, depth);
        }
    }

    var total_h: f32 = 0;
    for (row_heights, 0..) |rh, r| {
        if (r > 0) total_h += row_gap;
        total_h += rh;
    }
    return total_h;
}

fn rowTrackDef(defs: []const TrackSize, row: usize) TrackSize {
    return if (row < defs.len) defs[row] else .auto;
}

fn rowTrackAcceptsContent(tr: TrackSize, avail_row_h: ?f32) bool {
    return switch (tr) {
        .auto, .fr, .min_content, .max_content, .fit_content => true,
        .pct => avail_row_h == null,
        .px => false,
        .minmax => |mm| switch (mm.max) {
            .px => false,
            .pct => avail_row_h == null,
            else => true,
        },
    };
}

fn clampRowTrackHeight(tr: TrackSize, val: f32, spec_h: ?f32) f32 {
    return switch (tr) {
        .fit_content => |limit| @min(val, box.sanitizeNonNeg(limit)),
        .minmax => |mm| blk: {
            var res = val;
            switch (mm.min) {
                .px => |v| res = @max(res, box.sanitizeNonNeg(v)),
                .pct => |p| if (spec_h) |sh| {
                    res = @max(res, box.sanitizeNonNeg(sh * p * 0.01));
                },
                else => {},
            }
            switch (mm.max) {
                .px => |v| res = @min(res, box.sanitizeNonNeg(v)),
                .pct => |p| if (spec_h) |sh| {
                    res = @min(res, box.sanitizeNonNeg(sh * p * 0.01));
                },
                else => {},
            }
            break :blk res;
        },
        else => val,
    };
}

fn rowTrackFlexFactor(tr: TrackSize) f32 {
    return switch (tr) {
        .fr => |f| box.sanitizeNonNeg(f),
        .minmax => |mm| switch (mm.max) {
            .fr => |f| box.sanitizeNonNeg(f),
            else => 0,
        },
        else => 0,
    };
}

fn resolveBreadth(b: TrackBreadth, available: f32, min_c: f32, max_c: f32, is_max: bool) f32 {
    return switch (b) {
        .px => |v| box.sanitizeNonNeg(v),
        .pct => |p| box.sanitizeNonNeg(available * p * 0.01),
        .min_content => box.sanitizeNonNeg(min_c),
        .max_content => box.sanitizeNonNeg(max_c),
        .auto => if (is_max) box.sanitizeNonNeg(max_c) else box.sanitizeNonNeg(min_c),
        .fr => if (is_max) std.math.inf(f32) else 0,
    };
}

fn resolveColumnTracks(
    defs: []const TrackSize,
    count: usize,
    available: f32,
    gap: f32,
    min_c: []const f32,
    max_c: []const f32,
    occupied: []const bool,
    auto_fit_start: usize,
    auto_fit_end: usize,
    out: []f32,
    collapsed: []bool,
) void {
    // 1. Mark empty `auto-fit` tracks as collapsed.
    var active_count: usize = 0;
    for (0..count) |i| {
        const in_auto_fit = (auto_fit_end > auto_fit_start and i >= auto_fit_start and i < auto_fit_end);
        collapsed[i] = in_auto_fit and !occupied[i];
        if (!collapsed[i]) active_count += 1;
    }

    const total_gap = if (active_count > 1) gap * @as(f32, @floatFromInt(active_count - 1)) else 0;
    const avail = @max(0.0, available - total_gap);

    var base: [box.max_grid_tracks]f32 = @splat(0);
    var limit: [box.max_grid_tracks]f32 = @splat(0);
    var flex_factor: [box.max_grid_tracks]f32 = @splat(0);
    var is_auto_stretch: [box.max_grid_tracks]bool = @splat(false);

    // 2. Initialize base size & growth limit per CSS Grid track sizing.
    for (0..count) |i| {
        if (collapsed[i]) {
            out[i] = 0;
            continue;
        }
        const tr: TrackSize = if (i < defs.len) defs[i] else .auto;
        switch (tr) {
            .px => |v| {
                const s = box.sanitizeNonNeg(v);
                base[i] = s;
                limit[i] = s;
            },
            .pct => |p| {
                const s = box.sanitizeNonNeg(avail * p * 0.01);
                base[i] = s;
                limit[i] = s;
            },
            .min_content => {
                const s = box.sanitizeNonNeg(min_c[i]);
                base[i] = s;
                limit[i] = s;
            },
            .max_content => {
                const s = box.sanitizeNonNeg(max_c[i]);
                base[i] = s;
                limit[i] = s;
            },
            .fit_content => |cap| {
                const lo = box.sanitizeNonNeg(min_c[i]);
                const hi = @max(lo, box.sanitizeNonNeg(max_c[i]));
                const s = @min(hi, @max(lo, box.sanitizeNonNeg(cap)));
                base[i] = s;
                limit[i] = s;
            },
            .fr => |f| {
                base[i] = 0;
                limit[i] = std.math.inf(f32);
                flex_factor[i] = box.sanitizeNonNeg(f);
            },
            .auto => {
                const lo = box.sanitizeNonNeg(min_c[i]);
                const hi = @max(lo, box.sanitizeNonNeg(max_c[i]));
                base[i] = lo;
                limit[i] = hi;
                is_auto_stretch[i] = true;
            },
            .minmax => |mm| {
                const lo = resolveBreadth(mm.min, avail, min_c[i], max_c[i], false);
                const hi = resolveBreadth(mm.max, avail, min_c[i], max_c[i], true);
                base[i] = lo;
                limit[i] = @max(lo, hi);
                if (mm.max == .fr) {
                    flex_factor[i] = box.sanitizeNonNeg(mm.max.fr);
                } else if (mm.max == .auto) {
                    is_auto_stretch[i] = true;
                }
            },
        }
    }

    // 3. Maximize non-flex tracks up to their growth limit.
    var used: f32 = 0;
    for (0..count) |i| {
        if (!collapsed[i]) used += base[i];
    }

    var rem = @max(0.0, avail - used);
    if (rem > 0) {
        var grow_count: usize = 0;
        for (0..count) |i| {
            if (!collapsed[i] and flex_factor[i] == 0 and std.math.isFinite(limit[i]) and limit[i] > base[i]) {
                grow_count += 1;
            }
        }
        if (grow_count > 0) {
            // Iteratively distribute free space up to each track's growth limit.
            var iter: usize = 0;
            while (iter < count and rem > 0.0001) : (iter += 1) {
                var active_grow: usize = 0;
                for (0..count) |i| {
                    if (!collapsed[i] and flex_factor[i] == 0 and std.math.isFinite(limit[i]) and limit[i] > base[i] + 0.0001) {
                        active_grow += 1;
                    }
                }
                if (active_grow == 0) break;
                const share = rem / @as(f32, @floatFromInt(active_grow));
                var spent: f32 = 0;
                for (0..count) |i| {
                    if (!collapsed[i] and flex_factor[i] == 0 and std.math.isFinite(limit[i]) and limit[i] > base[i] + 0.0001) {
                        const room = limit[i] - base[i];
                        const add = @min(share, room);
                        base[i] += add;
                        spent += add;
                    }
                }
                if (spent <= 0.0001) break;
                rem = @max(0.0, rem - spent);
            }
        }
    }

    // 4. Expand flexible (`fr` and `minmax(min, Xfr)`) tracks with minimum freezing.
    var total_fr: f32 = 0;
    for (0..count) |i| {
        if (!collapsed[i]) total_fr += flex_factor[i];
    }

    if (total_fr > 0) {
        var frozen: [box.max_grid_tracks]bool = @splat(false);
        var non_flex_sum: f32 = 0;
        for (0..count) |i| {
            if (!collapsed[i] and flex_factor[i] == 0) non_flex_sum += base[i];
        }

        var iter: usize = 0;
        while (iter < count) : (iter += 1) {
            var active_fr: f32 = 0;
            var frozen_sum: f32 = 0;
            for (0..count) |i| {
                if (collapsed[i] or flex_factor[i] == 0) continue;
                if (frozen[i]) {
                    frozen_sum += base[i];
                } else {
                    active_fr += flex_factor[i];
                }
            }
            if (active_fr <= 0) break;
            const flex_rem = @max(0.0, avail - non_flex_sum - frozen_sum);
            const fr_unit = flex_rem / active_fr;

            var froze_any = false;
            for (0..count) |i| {
                if (collapsed[i] or flex_factor[i] == 0 or frozen[i]) continue;
                const share = flex_factor[i] * fr_unit;
                if (share < base[i]) {
                    frozen[i] = true;
                    froze_any = true;
                }
            }
            if (!froze_any) {
                for (0..count) |i| {
                    if (collapsed[i] or flex_factor[i] == 0 or frozen[i]) continue;
                    base[i] = flex_factor[i] * fr_unit;
                }
                break;
            }
        }
    } else {
        // 5. No flex tracks: distribute any remaining free space equally across `auto` tracks.
        used = 0;
        var auto_count: usize = 0;
        for (0..count) |i| {
            if (collapsed[i]) continue;
            used += base[i];
            if (is_auto_stretch[i]) auto_count += 1;
        }
        const auto_rem = @max(0.0, avail - used);
        if (auto_count > 0 and auto_rem > 0) {
            const add = auto_rem / @as(f32, @floatFromInt(auto_count));
            for (0..count) |i| {
                if (!collapsed[i] and is_auto_stretch[i]) {
                    base[i] += add;
                }
            }
        }
    }

    for (0..count) |i| {
        out[i] = if (collapsed[i]) 0 else base[i];
    }
}

fn spanExtent(sizes: []const f32, collapsed: []const bool, start: usize, span: usize, gap: f32) f32 {
    var total: f32 = 0;
    var active: usize = 0;
    const end = @min(sizes.len, start + span);
    for (start..end) |i| {
        if (!collapsed[i]) {
            if (active > 0) total += gap;
            total += sizes[i];
            active += 1;
        }
    }
    return total;
}

fn spanHeight(sizes: []const f32, start: usize, span: usize, gap: f32) f32 {
    var total: f32 = 0;
    const end = @min(sizes.len, start + span);
    for (start..end) |i| {
        if (i > start) total += gap;
        total += sizes[i];
    }
    return total;
}

fn ensureGridRows(allocator: std.mem.Allocator, occupied: *std.ArrayList(bool), cols: usize, rows: usize) LayoutError!void {
    const needed = cols * rows;
    if (needed > box.max_grid_cells) return error.TooManyCells;
    if (occupied.items.len < needed) {
        const old = occupied.items.len;
        try occupied.resize(allocator, needed);
        @memset(occupied.items[old..needed], false);
    }
}

fn isFree(occupied: []const bool, cols: usize, row: usize, col: usize, r_span: usize, c_span: usize) bool {
    for (row..row + r_span) |r| {
        for (col..col + c_span) |c| {
            if (occupied[r * cols + c]) return false;
        }
    }
    return true;
}

fn markOccupied(occupied: []bool, cols: usize, row: usize, col: usize, r_span: usize, c_span: usize) void {
    for (row..row + r_span) |r| {
        for (col..col + c_span) |c| {
            occupied[r * cols + c] = true;
        }
    }
}

fn expandGridCols(
    allocator: std.mem.Allocator,
    occupied: *std.ArrayList(bool),
    old_cols: usize,
    new_cols: usize,
    rows: usize,
) LayoutError!void {
    if (new_cols <= old_cols) return;
    if (rows * new_cols > box.max_grid_cells) return error.TooManyCells;
    var next: std.ArrayList(bool) = .empty;
    errdefer next.deinit(allocator);
    try next.resize(allocator, rows * new_cols);
    @memset(next.items, false);
    for (0..rows) |r| {
        for (0..old_cols) |c| {
            next.items[r * new_cols + c] = occupied.items[r * old_cols + c];
        }
    }
    occupied.deinit(allocator);
    occupied.* = next;
}
