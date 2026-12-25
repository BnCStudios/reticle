//! `display: grid`: places the items, sizes the tracks and lays out each item in its area.

const std = @import("std");
const box = @import("box.zig");
const content_width = @import("content_width.zig");
const edges = @import("edges.zig");
const flow = @import("flow.zig");
const grid_placement = @import("grid_placement.zig");
const grid_template = @import("grid_template.zig");
const grid_tracks = @import("grid_tracks.zig");
const scroll_extents = @import("scroll_extents.zig");
const sizing = @import("sizing.zig");
const style = @import("style.zig");
const text_measure = @import("text_measure.zig");
const tree_mod = @import("tree.zig");

const Contribution = grid_tracks.Contribution;
const LayoutError = box.LayoutError;
const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const Spread = @import("alignment.zig").Spread;
const TextMeasurer = text_measure.TextMeasurer;
const Track = grid_tracks.Track;
const TrackSize = style.TrackSize;
const snap = style.snap;

const Item = struct {
    id: NodeId,
    cell: grid_placement.Cell,
    /// How the item lies in its area.
    justify: style.AlignItems,
    alignment: style.AlignItems,
    safe_justify: bool,
    safe_align: bool,
    auto_margins: [4]bool,
    /// From the top margin edge to the baseline.
    ascent: f32 = 0,
    scroll_x: f32,
    scroll_y: f32,
};

/// Lays out the items and returns the height of the content. `definite_h` is the height of the
/// content box if it does not depend on the items.
pub fn layoutGrid(
    tree: *LayoutTree,
    container_id: NodeId,
    content_x: f32,
    content_y: f32,
    content_w: f32,
    definite_h: ?f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
) LayoutError!f32 {
    if (depth > box.max_depth) return error.MaxDepthExceeded;
    var arena_state: std.heap.ArenaAllocator = .init(tree.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const gs = tree.nodes.items[container_id].style;
    const own_v = gs.padding.vert() + gs.border.vert();
    const col_gap = gs.usedColumnGap(content_w);
    const row_gap = gs.usedRowGap(definite_h orelse style.indefinite);

    var items: std.ArrayList(Item) = .empty;
    for (tree.nodes.items[container_id].children.items) |cid| {
        const n = &tree.nodes.items[cid];
        const s = &n.style;
        if (s.position == .absolute or s.position == .fixed) {
            edges.resolveEdges(tree, cid, content_w);
            tree.setStaticPosition(cid, content_x, content_y);
        } else if (s.display == .none) {
            tree.syncBoxes(cid, .{ .x = content_x, .y = content_y });
        } else {
            s.flow_root = true;
            // Boxes with a ratio of their own keep it unless told otherwise.
            const keeps_ratio = n.kind == .image or s.effectiveAspectRatio() != null;
            const justify = s.effectiveJustify(gs.justify_items);
            const alignment = s.effectiveAlign(gs.align_items);
            try items.append(a, .{
                .id = cid,
                .cell = .{},
                .justify = if (keeps_ratio and justify == .stretch and s.justify_self != .stretch) .flex_start else justify,
                .alignment = if (keeps_ratio and alignment == .stretch and s.align_self != .stretch) .flex_start else alignment,
                .safe_justify = s.hasSafeJustify(&gs),
                .safe_align = s.hasSafeAlign(&gs),
                .auto_margins = edges.autoMargins(s.*),
                .scroll_x = n.scroll_x,
                .scroll_y = n.scroll_y,
            });
        }
    }

    // Line names and implicit tracks.
    const grid: grid_template.Grid = if (gs.grid) |g| g.* else .{
        .columns = try templateOf(a, gs.grid_template_columns, gs.grid_template_columns_spec),
        .rows = try templateOf(a, gs.grid_template_rows, gs.grid_template_rows_spec),
    };
    const rows_basis = definite_h orelse style.indefinite;
    const col_repeats = grid.columns.repeats(content_w, col_gap);
    const row_repeats = grid.rows.repeats(rows_basis, row_gap);
    const col_sizes = try repeated(a, &grid.columns, col_repeats);
    const row_sizes = try repeated(a, &grid.rows, row_repeats);
    const col_axis: grid_placement.Axis = .{
        .count = @max(col_sizes.len, grid.area_columns),
        .template = &grid.columns,
        .repeats = col_repeats,
        .areas = grid.areas,
        .of_rows = false,
    };
    const row_axis: grid_placement.Axis = .{
        .count = @max(row_sizes.len, grid.area_rows),
        .template = &grid.rows,
        .repeats = row_repeats,
        .areas = grid.areas,
        .of_rows = true,
    };

    const requests = try a.alloc(grid_placement.Request, items.items.len);
    for (requests, items.items) |*request, it| {
        const s = &tree.nodes.items[it.id].style;
        const names: grid_placement.LineNames = if (s.grid_line_names) |names| names.* else .{};
        request.* = .{
            .col = grid_placement.resolveLines(s.grid_column_start, s.grid_column_end, s.grid_column_span, names.column_start, names.column_end, &col_axis),
            .row = grid_placement.resolveLines(s.grid_row_start, s.grid_row_end, s.grid_row_span, names.row_start, names.row_end, &row_axis),
        };
    }
    if (items.items.len == 0 and col_axis.count == 0 and row_axis.count == 0) return 0;
    const cells = try a.alloc(grid_placement.Cell, items.items.len);
    const extent = try grid_placement.place(a, col_axis.count, row_axis.count, gs.grid_flow, requests, cells);
    for (items.items, cells) |*it, cell| it.cell = cell;

    // The columns, from what the items ask for.
    const cols = try tracksOf(a, extent.cols, extent.cols_before, col_sizes, grid.auto_columns, content_w);
    const rows = try tracksOf(a, extent.rows, extent.rows_before, row_sizes, grid.auto_rows, rows_basis);
    if (grid.columns.collapses) collapseEmpty(cols, extent.cols_before + grid.columns.repeat_at, col_repeats * grid.columns.repeat_len, items.items, false);
    if (grid.rows.collapses) collapseEmpty(rows, extent.rows_before + grid.rows.repeat_at, row_repeats * grid.rows.repeat_len, items.items, true);

    const wants = try a.alloc(Contribution, items.items.len);
    for (wants, items.items) |*want, it| {
        const covered = cols[it.cell.col..][0..it.cell.col_span];
        want.* = .{ .start = it.cell.col, .span = it.cell.col_span, .automatic = 0, .min = 0, .max = 0 };
        for (covered) |*t| {
            if (!t.dependsOnItems()) continue;
            // Percentages of a column count as zero while its size is unknown.
            edges.resolveEdges(tree, it.id, 0);
            const widths = content_width.outerWidths(tree, it.id, measurer, depth);
            want.automatic = widths.automatic;
            want.min = widths.min_w;
            want.max = widths.max_w;
            break;
        }
    }
    const col_spread = gs.justify_content;
    grid_tracks.sizeTracks(cols, wants, .{ .available = content_w, .gap = col_gap, .stretches = col_spread == .normal });
    const col_free = content_w - grid_tracks.extent(cols, col_gap);
    const col_offsets: Spread = if (gs.safe.justify_content and col_free < 0) .{} else .of(col_spread, col_free, countUsed(cols));
    moveTracks(cols, col_offsets);

    // The rows, from the heights that the items have in these columns.
    var self: Grid = .{
        .tree = tree,
        .x = content_x,
        .y = content_y,
        .cols = cols,
        .rows = rows,
        .measurer = measurer,
        .depth = depth,
    };
    grid_tracks.sizeTracks(rows, &.{}, .{ .available = definite_h, .gap = row_gap, .stretches = false });
    for (wants, items.items) |*want, *it| {
        const height = try self.measure(it, row_gap);
        const s = &tree.nodes.items[it.id].style;
        const edge = s.border.vert() + s.padding.vert();
        const gives_up = (s.overflow_y.isScrollContainer() or s.min_height != .auto) and s.height.resolve(style.indefinite) == null;
        const least = s.margin.vert() + edge + sizing.clampAxis(0, s.min_height, s.max_height, style.indefinite, s.box_sizing, edge);
        want.* = .{ .start = it.cell.row, .span = it.cell.row_span, .automatic = if (gives_up) @min(least, height) else height, .min = height, .max = height };
    }
    const row_ascents = try self.shareBaselines(a, items.items, wants);

    const stretches = gs.align_content == .stretch;
    grid_tracks.sizeTracks(rows, wants, .{ .available = definite_h, .gap = row_gap, .stretches = stretches });
    var height = grid_tracks.extent(rows, row_gap);
    const box_h = definite_h orelse sizing.clampAxis(height, gs.min_height, gs.max_height, containing_h, gs.box_sizing, own_v);
    if (definite_h == null and box_h > height) {
        // The minimum height of the grid leaves space for flexible and `auto` tracks.
        grid_tracks.sizeTracks(rows, wants, .{ .available = box_h, .gap = row_gap, .stretches = stretches });
        height = grid_tracks.extent(rows, row_gap);
    }
    // Now that the height is known, percentages of it are too. They do not change it any more.
    const used_gap = gs.usedRowGap(box_h);
    if (definite_h == null and (used_gap != row_gap or hasRelativeTrack(row_sizes) or hasRelativeTrack(grid.auto_rows))) {
        const relative = try tracksOf(a, extent.rows, extent.rows_before, row_sizes, grid.auto_rows, box_h);
        for (rows, relative) |*track, *new| {
            new.collapsed = track.collapsed;
            track.* = new.*;
        }
        grid_tracks.sizeTracks(rows, wants, .{ .available = box_h, .gap = used_gap, .stretches = stretches });
    }
    const row_free = box_h - grid_tracks.extent(rows, used_gap);
    const spread: Spread = if (gs.safe.align_content and row_free < 0) .{} else .of(gs.align_content.spread(), row_free, countUsed(rows));
    moveTracks(rows, spread);

    for (items.items) |*it| try self.placeItem(it, row_ascents);

    const col_widths = try a.alloc(f32, cols.len);
    for (col_widths, cols) |*w, t| w.* = t.size;
    const row_heights = try a.alloc(f32, rows.len);
    for (row_heights, rows) |*h, t| h.* = t.size;
    try tree.setUsedTracks(container_id, col_widths, row_heights);
    return height;
}

fn templateOf(a: std.mem.Allocator, tracks: []const TrackSize, spec: []const u8) LayoutError!grid_template.Template {
    return if (tracks.len > 0 or spec.len == 0) .{ .tracks = tracks } else grid_template.parseTemplate(a, spec, .{});
}

fn repeated(a: std.mem.Allocator, template: *const grid_template.Template, count: usize) LayoutError![]const TrackSize {
    if (template.repeat_len == 0 or count == 1) return template.tracks;
    var out: std.ArrayList(TrackSize) = .empty;
    const end = template.repeat_at + template.repeat_len;
    try out.appendSlice(a, template.tracks[0..template.repeat_at]);
    for (0..count) |_| try out.appendSlice(a, template.tracks[template.repeat_at..end]);
    try out.appendSlice(a, template.tracks[end..]);
    return out.items;
}

fn tracksOf(a: std.mem.Allocator, count: usize, before: usize, explicit: []const TrackSize, auto: []const TrackSize, basis: f32) LayoutError![]Track {
    const tracks = try a.alloc(Track, count);
    for (tracks, 0..) |*track, i| {
        const size: TrackSize = if (i >= before and i - before < explicit.len)
            explicit[i - before]
        else if (auto.len == 0)
            .auto
        else if (i < before)
            // Counted back from the explicit tracks.
            auto[auto.len - 1 - (before - 1 - i) % auto.len]
        else
            auto[(i - before - explicit.len) % auto.len];
        track.* = .init(size, basis);
    }
    return tracks;
}

fn hasRelativeTrack(sizes: []const TrackSize) bool {
    for (sizes) |size| switch (size) {
        .pct, .calc => return true,
        .fit_content => |limit| if (limit != .px) return true,
        .minmax => |mm| if (mm.min == .pct or mm.min == .calc or mm.max == .pct or mm.max == .calc) return true,
        else => {},
    };
    return false;
}

fn collapseEmpty(tracks: []Track, start: usize, count: usize, items: []const Item, of_rows: bool) void {
    for (tracks[start..][0..count]) |*t| t.collapsed = true;
    for (items) |it| {
        const first = if (of_rows) it.cell.row else it.cell.col;
        const span = if (of_rows) it.cell.row_span else it.cell.col_span;
        for (tracks[first..][0..span]) |*t| t.collapsed = false;
    }
}

fn countUsed(tracks: []const Track) usize {
    var count: usize = 0;
    for (tracks) |*t| count += @intFromBool(!t.collapsed);
    return count;
}

fn moveTracks(tracks: []Track, spread: Spread) void {
    var before = spread.before;
    for (tracks) |*t| {
        t.start += before;
        if (!t.collapsed) before += snap(spread.gap);
    }
}

const Grid = struct {
    tree: *LayoutTree,
    x: f32,
    y: f32,
    cols: []const Track,
    rows: []const Track,
    measurer: TextMeasurer,
    depth: usize,

    /// The size of the area of some tracks, with the gaps in it.
    fn areaOf(tracks: []const Track) f32 {
        const last = &tracks[tracks.len - 1];
        return last.start + last.size - tracks[0].start;
    }

    fn colsOf(self: *const Grid, it: *const Item) []const Track {
        return self.cols[it.cell.col..][0..it.cell.col_span];
    }

    fn rowsOf(self: *const Grid, it: *const Item) []const Track {
        return self.rows[it.cell.row..][0..it.cell.row_span];
    }

    /// The width of the content box in an area, if the item's own style does not say it.
    fn widthIn(self: *const Grid, it: *const Item, area_w: f32) ?f32 {
        const n = &self.tree.nodes.items[it.id];
        const s = &n.style;
        if (s.width != .auto) return null;
        const extra = s.padding.horiz() + s.border.horiz();
        if (it.justify == .stretch and !it.auto_margins[1] and !it.auto_margins[3]) {
            return sizing.clampAxis(area_w - s.margin.horiz() - extra, s.min_width, s.max_width, area_w, s.box_sizing, extra);
        }
        if (n.kind == .image) return null;
        return content_width.resolveShrinkToFitWidth(self.tree, it.id, area_w, style.indefinite, self.measurer, self.depth);
    }

    fn heightIn(self: *const Grid, it: *const Item, area_h: f32) f32 {
        const s = &self.tree.nodes.items[it.id].style;
        const extra = s.padding.vert() + s.border.vert();
        return sizing.clampAxis(area_h - s.margin.vert() - extra, s.min_height, s.max_height, area_h, s.box_sizing, extra);
    }

    fn fillsHeight(self: *const Grid, it: *const Item) bool {
        const s = &self.tree.nodes.items[it.id].style;
        return it.alignment == .stretch and s.height == .auto and !it.auto_margins[0] and !it.auto_margins[2];
    }

    /// Lays out an item in its columns and returns the height that it takes with its margins.
    fn measure(self: *const Grid, it: *Item, row_gap: f32) LayoutError!f32 {
        const area_w = areaOf(self.colsOf(it));
        edges.resolveEdges(self.tree, it.id, area_w);
        // A height that does not depend on the items is known already.
        const known = for (self.rowsOf(it)) |*t| {
            if (t.dependsOnItems()) break false;
        } else true;
        const area_h = if (known) grid_tracks.extent(self.rowsOf(it), row_gap) else style.indefinite;
        const n = &self.tree.nodes.items[it.id];
        n.definite_width = self.widthIn(it, area_w);
        if (known and self.fillsHeight(it)) n.definite_height = self.heightIn(it, area_h);
        try flow.layoutNode(self.tree, it.id, self.x, self.y, area_w, area_h, self.measurer, self.depth);
        const g = &n.geom;
        it.ascent = @min(g.margin.h, g.content.y - g.margin.y + if (g.baseline > 0) g.baseline else g.content.h);
        return g.margin.h;
    }

    /// Items that share a baseline want as much height as they need below it and the longest of
    /// them above it. Returns that distance for each row.
    fn shareBaselines(self: *const Grid, a: std.mem.Allocator, items: []const Item, wants: []Contribution) LayoutError![]const f32 {
        const ascents = try a.alloc(f32, self.rows.len);
        @memset(ascents, 0);
        for (items) |*it| {
            if (it.alignment == .baseline) ascents[it.cell.row] = @max(ascents[it.cell.row], it.ascent);
        }
        for (items, wants) |*it, *want| {
            if (it.alignment != .baseline) continue;
            const shift = ascents[it.cell.row] - it.ascent;
            want.automatic += shift;
            want.min += shift;
            want.max += shift;
        }
        return ascents;
    }

    fn placeItem(self: *const Grid, it: *const Item, row_ascents: []const f32) LayoutError!void {
        const tree = self.tree;
        const n = &tree.nodes.items[it.id];
        const s = &n.style;
        const area_w = areaOf(self.colsOf(it));
        const area_h = areaOf(self.rowsOf(it));

        const fills = self.fillsHeight(it);
        const relative = s.height.isRelative() or s.min_height.isRelative() or s.max_height.isRelative();
        const height = if (fills) self.heightIn(it, area_h) else n.geom.content.h;
        if ((relative or fills and tree.dependsOnHeight(it.id, height, true)) and tree.relayouts_left > 0) {
            tree.relayouts_left -= 1;
            n.definite_width = self.widthIn(it, area_w);
            if (fills) n.definite_height = height;
            try flow.layoutNode(tree, it.id, self.x, self.y, area_w, area_h, self.measurer, self.depth);
        }

        const content: box.Rect = .{ .x = n.geom.content.x, .y = n.geom.content.y, .w = n.geom.content.w, .h = if (fills) height else n.geom.content.h };
        const free_w = area_w - (content.w + s.padding.horiz() + s.border.horiz() + s.margin.horiz());
        const free_h = area_h - (content.h + s.padding.vert() + s.border.vert() + s.margin.vert());
        // `auto` margins take the free space, although scripts read them as zero.
        const dx = if (it.auto_margins[1] or it.auto_margins[3])
            autoMargin(free_w, it.auto_margins[3], it.auto_margins[1])
        else if (it.safe_justify and free_w < 0) 0 else switch (it.justify) {
            .stretch, .flex_start, .baseline => 0,
            .center => snap(free_w / 2),
            .flex_end => free_w,
        };
        const dy = if (it.auto_margins[0] or it.auto_margins[2])
            autoMargin(free_h, it.auto_margins[0], it.auto_margins[2])
        else if (it.safe_align and free_h < 0) 0 else switch (it.alignment) {
            .stretch, .flex_start => 0,
            .center => snap(free_h / 2),
            .flex_end => free_h,
            .baseline => row_ascents[it.cell.row] - it.ascent,
        };

        const x = self.x + self.cols[it.cell.col].start + s.margin.left + dx;
        const y = self.y + self.rows[it.cell.row].start + s.margin.top + dy;
        tree.shiftSubtree(it.id, x - n.geom.border.x, y - n.geom.border.y, self.depth);
        tree.syncBoxes(it.id, .{ .x = n.geom.content.x, .y = n.geom.content.y, .w = content.w, .h = content.h });
        if (s.overflow_x.clips() or s.overflow_y.clips()) {
            n.scroll_x = it.scroll_x;
            n.scroll_y = it.scroll_y;
            scroll_extents.finalizeScrollBounds(tree, it.id, self.depth);
        }
    }
};

/// What the first of two margins gets of the free space, of which `auto` ones take all.
fn autoMargin(free: f32, first: bool, second: bool) f32 {
    if (!first or free <= 0) return 0;
    return if (second) snap(free / 2) else free;
}
