//! `display: grid`: places the items, sizes the tracks and lays out each item in its area.

const std = @import("std");
const baseline = @import("baseline.zig");
const box = @import("box.zig");
const content_width = @import("content_width.zig");
const edges = @import("edges.zig");
const flow = @import("flow.zig");
const frames = @import("frames.zig");
const grid_columns = @import("grid_columns.zig");
const grid_items = @import("grid_items.zig");
const grid_placement = @import("grid_placement.zig");
const grid_tracks = @import("grid_tracks.zig");
const scroll_extents = @import("scroll_extents.zig");
const sizing = @import("sizing.zig");
const style = @import("style.zig");
const text_measure = @import("text_measure.zig");
const tree_mod = @import("tree.zig");

const Axis = @import("writing_mode.zig").Axis;
const Arrangement = grid_columns.Arrangement;
const Contribution = grid_tracks.Contribution;
const Item = grid_items.Item;
const LayoutError = box.LayoutError;
const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const TextMeasurer = text_measure.TextMeasurer;
const Track = grid_tracks.Track;
const TrackSize = style.TrackSize;
const areaOf = grid_tracks.areaOf;
const snap = style.snap;

/// Lays out the items and returns the height of the content. `definite_h` is the height of the
/// content box if it does not depend on the items. If the box `grows`, it is at least as high as they are.
pub fn layoutGrid(
    tree: *LayoutTree,
    container_id: NodeId,
    content_x: f32,
    content_y: f32,
    content_w: f32,
    definite_h: ?f32,
    grows: bool,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
) LayoutError!f32 {
    var arena_state: std.heap.ArenaAllocator = .init(tree.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const gs = &tree.nodes.items[container_id].style;
    const own_v = gs.padding.vert() + gs.border.vert();
    const rows_basis = definite_h orelse style.indefinite;
    const col_gap = gs.usedColumnGap(content_w);
    const row_gap = gs.usedRowGap(rows_basis);

    for (tree.nodes.items[container_id].children.items) |cid| {
        const s = &tree.nodes.items[cid].style;
        if (s.position == .absolute or s.position == .fixed) {
            edges.resolveEdges(tree, cid, content_w);
        } else if (s.display == .none) {
            tree.syncBoxes(cid, .{ .x = content_x, .y = content_y });
        } else {
            s.flow_root = true;
            // Percentages of a column count as zero while its size is unknown.
            edges.resolveEdges(tree, cid, 0);
        }
    }

    const ids = try grid_items.inOrder(a, tree, container_id);
    const arrangement: Arrangement = try .init(a, tree, container_id, ids, content_w, rows_basis, .{ content_w, containing_h });
    const extent = arrangement.extent;
    const items = try a.alloc(Item, ids.len);
    for (items, ids, arrangement.cells) |*it, id, cell| it.* = .init(tree, id, cell, gs);

    // The columns, from what the items ask for.
    const cols = try arrangement.columnTracks(a, content_w);
    const rows = try arrangement.rowTracks(a, rows_basis);
    grid_columns.expectRows(gs, rows, definite_h, row_gap);
    var wants = try Arrangement.columnWants(a, tree, items, cols, rows, row_gap, definite_h, measurer, depth);
    var self: Grid = .{
        .tree = tree,
        .x = content_x,
        .y = content_y,
        .cols = cols,
        .rows = rows,
        .measurer = measurer,
        .depth = depth,
    };
    self.sizeColumns(gs, wants, content_w, col_gap);

    // The rows, from the heights that the items have in these columns.
    const stretches = gs.align_content == .stretch;
    const row_space: grid_tracks.Space = .{ .available = definite_h, .gap = row_gap, .stretches = stretches };
    const known_rows = try a.alloc(bool, items.len);
    for (known_rows, items) |*known, *it| known.* = grid_columns.knownExtent(self.rowsOf(it), row_gap) != style.indefinite;
    try self.measureRows(a, items, wants, row_gap);
    grid_tracks.sizeTracks(rows, wants, row_space);
    // Those heights can mean other widths for items with a ratio, but only once (CSS Grid 12.1).
    if (tree.relayouts_left > 0) if (try self.columnWantsInRows(a, items, known_rows, row_gap)) |others| {
        tree.relayouts_left -= 1;
        wants = others;
        self.sizeColumns(gs, wants, content_w, col_gap);
        grid_tracks.sizeTracks(rows, &.{}, .{ .available = definite_h, .gap = row_gap, .stretches = false });
        try self.measureRows(a, items, wants, row_gap);
        grid_tracks.sizeTracks(rows, wants, row_space);
    };
    const height = grid_tracks.extent(rows, row_gap);
    const box_h = if (definite_h) |h| (if (grows) @max(h, height) else h) else sizing.clampAxis(height, gs.min_height, gs.max_height, containing_h, gs.box_sizing, own_v);
    if (definite_h == null and (box_h > height or grid_tracks.anyFlexible(rows))) {
        // The minimum height of the grid leaves space for flexible and `auto` tracks, and those that
        // add up to less than `1fr` take their share of what they made.
        grid_tracks.sizeTracks(rows, wants, .{ .available = box_h, .gap = row_gap, .stretches = stretches });
    }
    // Now that the height is known, percentages of it are too. They do not change it any more.
    const used_gap = gs.usedRowGap(box_h);
    if (definite_h == null and (used_gap != row_gap or hasRelativeTrack(arrangement.rows.sizes) or hasRelativeTrack(arrangement.rows.auto))) {
        @memcpy(rows, try arrangement.rowTracks(a, box_h));
        grid_tracks.sizeTracks(rows, wants, .{ .available = box_h, .gap = used_gap, .stretches = stretches });
    }
    grid_tracks.spreadTracks(rows, gs.align_content.spread(), box_h - grid_tracks.extent(rows, used_gap), gs.safe.align_content);

    for (items) |*it| {
        try self.fitItem(it);
        const outer = tree.nodes.items[it.id].geom.border;
        it.noteLine(tree, .x, outer.w);
        it.noteLine(tree, .y, outer.h);
    }
    const col_baselines = try grid_items.sharedLines(a, tree, items, .x, cols.len);
    const row_baselines = try grid_items.sharedLines(a, tree, items, .y, rows.len);
    for (items) |*it| self.placeItem(it, col_baselines, row_baselines);
    if (items.len > 0) {
        const own = &tree.nodes.items[container_id].geom;
        own.baseline = baseline.throughItem(tree, itemAt(items, false).?.id, gs, false) - content_y;
        own.last_baseline = baseline.throughItem(tree, itemAt(items, true).?.id, gs, true) - content_y;
        own.has_baseline = true;
    }
    if (tree.has_outer_areas) try self.noteAreas(container_id, &arrangement, .{
        .absolute = gs.establishesAbsoluteContainingBlock(tree.root == container_id),
        .fixed = gs.establishesFixedContainingBlock(),
    }, depth + 1);

    if (items.len == 0 and extent.cols == 0 and extent.rows == 0) return 0;
    const col_widths = try a.alloc(f32, cols.len);
    for (col_widths, cols) |*w, t| w.* = t.size;
    const row_heights = try a.alloc(f32, rows.len);
    for (row_heights, rows) |*h, t| h.* = t.size;
    try tree.setUsedTracks(container_id, .{
        .columns = col_widths,
        .rows = row_heights,
        .column_lines = .{ .before = extent.cols_before, .repeats = arrangement.cols.lines.repeats },
        .row_lines = .{ .before = extent.rows_before, .repeats = arrangement.rows.lines.repeats },
    });
    return height;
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

/// The item whose baseline is the first or the last one of the grid: one in its first or last row, if
/// possible one that shares its baseline with others.
fn itemAt(items: []const Item, last: bool) ?*const Item {
    var best: ?*const Item = null;
    for (items) |*it| {
        const old = best orelse {
            best = it;
            continue;
        };
        const row = if (last) it.cell.row + it.cell.row_span else it.cell.row;
        const old_row = if (last) old.cell.row + old.cell.row_span else old.cell.row;
        if (row != old_row) {
            if ((row < old_row) != last) best = it;
        } else if (it.alignment.sharesBaseline() != old.alignment.sharesBaseline()) {
            if (it.alignment.sharesBaseline()) best = it;
        } else if (it.cell.col != old.cell.col and (it.cell.col < old.cell.col) != last) best = it;
    }
    return best;
}

const Grid = struct {
    tree: *LayoutTree,
    x: f32,
    y: f32,
    cols: []Track,
    rows: []const Track,
    measurer: TextMeasurer,
    depth: usize,

    fn sizeColumns(self: *const Grid, gs: *const style.LayoutStyle, wants: []Contribution, content_w: f32, gap: f32) void {
        const mode = gs.justify_content;
        grid_tracks.sizeTracks(self.cols, wants, .{ .available = content_w, .gap = gap, .stretches = mode == .normal });
        grid_tracks.spreadTracks(self.cols, mode, content_w - grid_tracks.extent(self.cols, gap), gs.safe.justify_content);
    }

    /// What the items want from the columns now that the rows have a size, if that is something else
    /// than before. `known` tells for which items the height of the area was known before.
    fn columnWantsInRows(self: *const Grid, a: std.mem.Allocator, items: []Item, known: []const bool, row_gap: f32) LayoutError!?[]Contribution {
        if (!self.tree.has_ratios and !self.tree.has_frames) return null;
        const changes = for (items, known) |*it, was_known| {
            if (was_known or !it.widthNeedsHeight(self.tree)) continue;
            if (!for (self.colsOf(it)) |*t| {
                if (t.dependsOnItems()) break true;
            } else false) continue;
            const auto = style.indefinite;
            const height = grid_tracks.extent(self.rowsOf(it), row_gap);
            const before = try content_width.outerWidths(self.tree, it.id, it.wantedHeightsIn(self.tree, auto), self.measurer, self.depth);
            const after = try content_width.outerWidths(self.tree, it.id, it.wantedHeightsIn(self.tree, height), self.measurer, self.depth);
            if (!std.meta.eql(before, after)) break true;
        } else false;
        if (!changes) return null;
        const heights = try a.dupe(Track, self.rows);
        for (heights) |*t| t.* = .{ .min = .{ .px = t.size }, .max = .{ .px = t.size }, .size = t.size, .start = t.start, .collapsed = t.collapsed };
        return try Arrangement.columnWants(a, self.tree, items, self.cols, heights, row_gap, null, self.measurer, self.depth);
    }

    /// Fills `wants` with what the items want from the rows.
    fn measureRows(self: *const Grid, a: std.mem.Allocator, items: []Item, wants: []Contribution, row_gap: f32) LayoutError!void {
        for (wants, items) |*want, *it| {
            const height = try self.measure(it, row_gap);
            const s = &self.tree.nodes.items[it.id].style;
            const edge = s.border.vert() + s.padding.vert();
            const gives_up = (s.overflow_y.isScrollContainer() or s.min_height != .auto) and s.height.resolve(style.indefinite) == null;
            const least = s.margin.vert() + edge + sizing.clampAxis(0, s.min_height, s.max_height, style.indefinite, s.box_sizing, edge);
            const automatic = if (gives_up) @min(least, height) else height;
            const is_content = s.min_height == .auto and s.height.resolve(style.indefinite) == null;
            want.* = .{ .start = it.cell.row, .span = it.cell.row_span, .automatic = automatic, .least = if (is_content) @min(least, automatic) else automatic, .min = height, .max = height };
            if (is_content and self.tree.isTurned(it.id)) {
                // Its lines may break where the row ends.
                const lengths = try frames.lineLengths(self.tree, it.id, self.measurer, self.depth);
                const outer = s.margin.vert() + edge;
                want.min = @max(least, outer + sizing.clampAxis(lengths.min_w, s.min_height, s.max_height, style.indefinite, s.box_sizing, edge));
                want.max = @max(least, outer + sizing.clampAxis(lengths.max_w, s.min_height, s.max_height, style.indefinite, s.box_sizing, edge));
                want.automatic = @min(want.automatic, want.min);
            }
            want.automatic = grid_tracks.automaticIn(self.rowsOf(it), want.automatic, want.least);
        }
        try grid_items.shareBaselines(a, self.tree, items, .y, wants, self.rows.len);
    }

    fn colsOf(self: *const Grid, it: *const Item) []const Track {
        return self.cols[it.cell.col..][0..it.cell.col_span];
    }

    fn rowsOf(self: *const Grid, it: *const Item) []const Track {
        return self.rows[it.cell.row..][0..it.cell.row_span];
    }

    /// Lays out an item in its columns and returns the height that it takes with its margins.
    fn measure(self: *const Grid, it: *Item, row_gap: f32) LayoutError!f32 {
        const area_w = areaOf(self.colsOf(it));
        edges.resolveEdges(self.tree, it.id, area_w);
        const area_h = grid_columns.knownExtent(self.rowsOf(it), row_gap);
        const n = &self.tree.nodes.items[it.id];
        n.definite_width = try it.widthIn(self.tree, area_w, area_h, self.measurer, self.depth);
        n.definite_height = it.heightsIn(self.tree, area_h).given;
        try flow.layoutNode(self.tree, it.id, self.x, self.y, area_w, area_h, self.measurer, self.depth);
        it.width = n.geom.content.w;
        return n.geom.margin.h;
    }

    /// The boxes that have the grid as their containing block.
    const Contained = struct { absolute: bool, fixed: bool };

    /// Remembers the areas of these boxes below `id`.
    fn noteAreas(self: *const Grid, id: NodeId, arrangement: *const Arrangement, which: Contained, depth: usize) LayoutError!void {
        if (depth > box.max_depth or !which.absolute and !which.fixed) return;
        for (self.tree.nodes.items[id].children.items) |cid| {
            const s = &self.tree.nodes.items[cid].style;
            if (s.display == .none) continue;
            if (s.position == .absolute and which.absolute or s.position == .fixed and which.fixed) {
                try self.tree.outer_areas.ensureUnusedCapacity(self.tree.allocator, 1);
                self.noteArea(cid, arrangement);
            }
            try self.noteAreas(cid, arrangement, .{
                .absolute = which.absolute and !s.establishesAbsoluteContainingBlock(false),
                .fixed = which.fixed and !s.establishesFixedContainingBlock(),
            }, depth + 1);
        }
    }

    fn noteArea(self: *const Grid, id: NodeId, arrangement: *const Arrangement) void {
        const s = &self.tree.nodes.items[id].style;
        const names: grid_placement.LineNames = if (s.grid_line_names) |names| names.* else .{};
        const extent = arrangement.extent;
        const col = grid_placement.resolveOuterLines(s.grid_column_start, s.grid_column_end, s.grid_column_span, names.column_start, names.column_end, names.column_span, &arrangement.cols.lines, extent.cols_before, self.cols.len);
        const row = grid_placement.resolveOuterLines(s.grid_row_start, s.grid_row_end, s.grid_row_span, names.row_start, names.row_end, names.row_span, &arrangement.rows.lines, extent.rows_before, self.rows.len);
        const area: tree_mod.OuterArea = .{
            .left = startAt(self.cols, col[0]),
            .right = endAt(self.cols, col[1]),
            .top = startAt(self.rows, row[0]),
            .bottom = endAt(self.rows, row[1]),
        };
        if (std.meta.eql(area, .{})) {
            _ = self.tree.outer_areas.remove(id);
        } else self.tree.outer_areas.putAssumeCapacity(id, area);
    }

    /// Where an area starts that starts at a line.
    fn startAt(tracks: []const Track, line: ?usize) ?f32 {
        const at = line orelse return null;
        return if (at < tracks.len) tracks[at].start else endAt(tracks, at);
    }

    fn endAt(tracks: []const Track, line: ?usize) ?f32 {
        const at = line orelse return null;
        if (tracks.len == 0) return 0;
        return if (at == 0) tracks[0].start else tracks[at - 1].start + tracks[at - 1].size;
    }

    /// Lays the item out again if that makes a difference now that the size of its area is known.
    fn fitItem(self: *const Grid, it: *const Item) LayoutError!void {
        const tree = self.tree;
        const n = &tree.nodes.items[it.id];
        const s = &n.style;
        const area_w = areaOf(self.colsOf(it));
        const area_h = areaOf(self.rowsOf(it));

        const fills = it.fillsHeight(tree);
        const relative = s.height.isRelative() or s.min_height.isRelative() or s.max_height.isRelative();
        const height = if (fills) it.heightIn(tree, area_h) else n.geom.content.h;
        // With a ratio the width may follow from the height.
        const width = if (relative or fills and !it.must_fill_width) try it.widthIn(tree, area_w, area_h, self.measurer, self.depth) else null;
        const widens = if (width) |w| @abs(w - n.geom.content.w) > 1.0 / 128.0 else false;
        // A turned item has been laid out in other ways since, to find what it wants.
        if ((relative or widens or tree.isTurned(it.id) or fills and tree.dependsOnHeight(it.id, height, true)) and tree.relayouts_left > 0) {
            tree.relayouts_left -= 1;
            n.definite_width = width orelse it.width;
            if (fills) n.definite_height = height;
            try flow.layoutNode(tree, it.id, self.x, self.y, area_w, area_h, self.measurer, self.depth);
        }
        n.has_given_height = fills or s.height.isRelative();
    }

    fn sharedOffset(self: *const Grid, it: *const Item, axis: Axis, shared: []const baseline.Room, free: f32) f32 {
        const shift = it.shift(self.tree, axis, shared);
        return if (it.lines.get(axis).baseline.from_end) free - shift else shift;
    }

    fn placeItem(self: *const Grid, it: *const Item, col_baselines: []const baseline.Room, row_baselines: []const baseline.Room) void {
        const tree = self.tree;
        const n = &tree.nodes.items[it.id];
        const s = &n.style;
        const area_w = areaOf(self.colsOf(it));
        const area_h = areaOf(self.rowsOf(it));
        const height = if (it.fillsHeight(tree)) it.heightIn(tree, area_h) else n.geom.content.h;
        const content: box.Rect = .{ .x = n.geom.content.x, .y = n.geom.content.y, .w = n.geom.content.w, .h = height };
        const free_w = area_w - (content.w + s.padding.horiz() + s.border.horiz() + s.margin.horiz());
        const free_h = area_h - (content.h + s.padding.vert() + s.border.vert() + s.margin.vert());
        // `auto` margins take the free space, although scripts read them as zero.
        const dx = if (it.auto_margins[1] or it.auto_margins[3])
            autoMargin(free_w, it.auto_margins[3], it.auto_margins[1])
        else if (it.safe_justify and free_w < 0) 0 else switch (it.justify) {
            .stretch, .flex_start => 0,
            .center => snap(free_w / 2),
            .flex_end => free_w,
            .baseline, .last_baseline => self.sharedOffset(it, .x, col_baselines, free_w),
        };
        const dy = if (it.auto_margins[0] or it.auto_margins[2])
            autoMargin(free_h, it.auto_margins[0], it.auto_margins[2])
        else if (it.safe_align and free_h < 0) 0 else switch (it.alignment) {
            .stretch, .flex_start => 0,
            .center => snap(free_h / 2),
            .flex_end => free_h,
            .baseline, .last_baseline => self.sharedOffset(it, .y, row_baselines, free_h),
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
