//! The cells that the items of a grid take, and what they ask of its columns. Layout and the widths
//! that the content of a grid can have share this.

const std = @import("std");
const box = @import("box.zig");
const content_width = @import("content_width.zig");
const grid_placement = @import("grid_placement.zig");
const grid_template = @import("grid_template.zig");
const grid_tracks = @import("grid_tracks.zig");
const style = @import("style.zig");
const text_measure = @import("text_measure.zig");
const tree_mod = @import("tree.zig");

const Cell = grid_placement.Cell;
const Contribution = grid_tracks.Contribution;
const Item = @import("grid_items.zig").Item;
const LayoutError = box.LayoutError;
const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const TextMeasurer = text_measure.TextMeasurer;
const Track = grid_tracks.Track;
const TrackSize = style.TrackSize;

/// The explicit tracks of a grid in one direction.
pub const Axis = struct {
    sizes: []const TrackSize,
    auto: []const TrackSize,
    /// The tracks of `sizes` that empty ones among collapse, if any do.
    collapsible: struct { at: usize = 0, len: usize = 0 } = .{},
    lines: grid_placement.Axis,

    fn init(a: std.mem.Allocator, template: *const grid_template.Template, auto: []const TrackSize, areas: []const grid_template.Area, least: usize, of_rows: bool, space: f32, gap: f32) LayoutError!Axis {
        const repeats = template.repeats(space, gap);
        const sizes = try repeated(a, template, repeats);
        return .{
            .sizes = sizes,
            .auto = auto,
            .collapsible = if (template.collapses) .{ .at = template.repeat_at, .len = repeats * template.repeat_len } else .{},
            .lines = .{ .count = @max(sizes.len, least), .template = template, .repeats = repeats, .areas = areas, .of_rows = of_rows },
        };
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

    /// All tracks, of which `before` are implicit ones ahead of the explicit ones. `basis` is the
    /// size that percentages refer to.
    pub fn tracks(self: *const Axis, a: std.mem.Allocator, count: usize, before: usize, basis: f32) LayoutError![]Track {
        const out = try a.alloc(Track, count);
        for (out, 0..) |*track, i| {
            const size: TrackSize = if (i >= before and i - before < self.sizes.len)
                self.sizes[i - before]
            else if (self.auto.len == 0)
                .auto
            else if (i < before)
                // Counted back from the explicit tracks.
                self.auto[self.auto.len - 1 - (before - 1 - i) % self.auto.len]
            else
                self.auto[(i - before - self.sizes.len) % self.auto.len];
            track.* = .init(size, basis);
        }
        return out;
    }

    /// Collapses the empty tracks of `repeat(auto-fit, ...)`.
    fn collapse(self: *const Axis, all: []Track, before: usize, cells: []const Cell) void {
        if (self.collapsible.len == 0) return;
        for (all[before + self.collapsible.at ..][0..self.collapsible.len]) |*t| t.collapsed = true;
        for (cells) |cell| {
            const first = if (self.lines.of_rows) cell.row else cell.col;
            const span = if (self.lines.of_rows) cell.row_span else cell.col_span;
            for (all[first..][0..span]) |*t| t.collapsed = false;
        }
    }
};

pub const Arrangement = struct {
    cols: Axis,
    rows: Axis,
    /// The cell of each item.
    cells: []const Cell,
    extent: grid_placement.Extent,

    /// Finds the cells of `items`, which are children of `id`. The sizes are those of the content
    /// box, as far as they are known. Everything in the result comes from `a`.
    pub fn init(a: std.mem.Allocator, tree: *const LayoutTree, id: NodeId, items: []const NodeId, width: f32, height: f32) LayoutError!Arrangement {
        const gs = &tree.nodes.items[id].style;
        const grid = try a.create(grid_template.Grid);
        grid.* = if (gs.grid) |g| g.* else .{
            .columns = try templateOf(a, gs.grid_template_columns, gs.grid_template_columns_spec),
            .rows = try templateOf(a, gs.grid_template_rows, gs.grid_template_rows_spec),
        };
        const cols: Axis = try .init(a, &grid.columns, grid.auto_columns, grid.areas, grid.area_columns, false, width, gs.usedColumnGap(width));
        const rows: Axis = try .init(a, &grid.rows, grid.auto_rows, grid.areas, grid.area_rows, true, height, gs.usedRowGap(height));

        const requests = try a.alloc(grid_placement.Request, items.len);
        for (requests, items) |*request, item| {
            const s = &tree.nodes.items[item].style;
            const names: grid_placement.LineNames = if (s.grid_line_names) |names| names.* else .{};
            request.* = .{
                .col = grid_placement.resolveLines(s.grid_column_start, s.grid_column_end, s.grid_column_span, names.column_start, names.column_end, &cols.lines),
                .row = grid_placement.resolveLines(s.grid_row_start, s.grid_row_end, s.grid_row_span, names.row_start, names.row_end, &rows.lines),
            };
        }
        const cells = try a.alloc(Cell, items.len);
        const extent: grid_placement.Extent = if (items.len == 0)
            .{ .cols = cols.lines.count, .rows = rows.lines.count, .cols_before = 0, .rows_before = 0 }
        else
            try grid_placement.place(a, cols.lines.count, rows.lines.count, gs.grid_flow, requests, cells);
        return .{ .cols = cols, .rows = rows, .cells = cells, .extent = extent };
    }

    pub fn columnTracks(self: *const Arrangement, a: std.mem.Allocator, basis: f32) LayoutError![]Track {
        const tracks = try self.cols.tracks(a, self.extent.cols, self.extent.cols_before, basis);
        self.cols.collapse(tracks, self.extent.cols_before, self.cells);
        return tracks;
    }

    pub fn rowTracks(self: *const Arrangement, a: std.mem.Allocator, basis: f32) LayoutError![]Track {
        const tracks = try self.rows.tracks(a, self.extent.rows, self.extent.rows_before, basis);
        self.rows.collapse(tracks, self.extent.rows_before, self.cells);
        return tracks;
    }

    /// What each item wants from the columns that it covers. The sizes of the rows are used where they
    /// do not depend on the items.
    pub fn columnWants(a: std.mem.Allocator, tree: *const LayoutTree, items: []const Item, cols: []const Track, rows: []const Track, row_gap: f32, measurer: TextMeasurer, depth: usize) LayoutError![]Contribution {
        const wants = try a.alloc(Contribution, items.len);
        for (wants, items) |*want, *item| {
            const heights = item.wantedHeightsIn(tree, knownExtent(rows[item.cell.row..][0..item.cell.row_span], row_gap));
            want.* = try wantOf(tree, item.id, item.cell, heights, cols, measurer, depth);
        }
        return wants;
    }

    /// The same without looking at rows, if no width in the tree follows from a height.
    fn plainWants(self: *const Arrangement, a: std.mem.Allocator, tree: *const LayoutTree, ids: []const NodeId, cols: []const Track, measurer: TextMeasurer, depth: usize) LayoutError![]Contribution {
        const wants = try a.alloc(Contribution, ids.len);
        for (wants, ids, self.cells) |*want, id, cell| want.* = try wantOf(tree, id, cell, .{}, cols, measurer, depth);
        return wants;
    }

    /// The same in a grid whose content box has this height, if any.
    fn wantsInHeight(self: *const Arrangement, a: std.mem.Allocator, tree: *const LayoutTree, ids: []const NodeId, gs: *const style.LayoutStyle, cols: []const Track, height: ?f32, measurer: TextMeasurer, depth: usize) LayoutError![]Contribution {
        const items = try a.alloc(Item, ids.len);
        for (items, ids, self.cells) |*it, id, cell| it.* = .init(tree, id, cell, gs);
        const basis = height orelse style.indefinite;
        const rows = try self.rowTracks(a, basis);
        const gap = gs.usedRowGap(basis);
        // A lone row that stretches is as high as the grid, unless its items are higher.
        if (height) |h| if (rows.len == 1 and rows[0].max == .auto and gs.align_content == .stretch) {
            rows[0] = .init(.{ .px = h }, basis);
        };
        grid_tracks.sizeTracks(rows, &.{}, .{ .available = height, .gap = gap, .stretches = false });
        return columnWants(a, tree, items, cols, rows, gap, measurer, depth);
    }

    /// An item whose columns do not depend on it is not measured.
    fn wantOf(tree: *const LayoutTree, id: NodeId, cell: Cell, heights: content_width.Heights, cols: []const Track, measurer: TextMeasurer, depth: usize) LayoutError!Contribution {
        const widths: content_width.OuterWidths = for (cols[cell.col..][0..cell.col_span]) |*t| {
            if (t.dependsOnItems()) break try content_width.outerWidths(tree, id, heights, measurer, depth);
        } else .{ .automatic = 0, .min_w = 0, .max_w = 0 };
        return .{ .start = cell.col, .span = cell.col_span, .automatic = widths.automatic, .min = widths.min_w, .max = widths.max_w };
    }
};

/// The size of an area, or an indefinite one if that depends on the items.
pub fn knownExtent(tracks: []const Track, gap: f32) f32 {
    for (tracks) |*t| if (t.dependsOnItems()) return style.indefinite;
    return grid_tracks.extent(tracks, gap);
}

fn templateOf(a: std.mem.Allocator, tracks: []const TrackSize, spec: []const u8) LayoutError!grid_template.Template {
    return if (tracks.len > 0 or spec.len == 0) .{ .tracks = tracks } else grid_template.parseTemplate(a, spec, .{});
}

/// The widths of the content box of a grid between which it can shrink to fit. `height` is that of
/// the content box, if it is known.
pub fn contentWidths(tree: *const LayoutTree, id: NodeId, height: ?f32, measurer: TextMeasurer, depth: usize) LayoutError!content_width.Widths {
    var arena_state: std.heap.ArenaAllocator = .init(tree.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const gs = &tree.nodes.items[id].style;
    var ids: std.ArrayList(NodeId) = .empty;
    for (tree.nodes.items[id].children.items) |cid| {
        const s = &tree.nodes.items[cid].style;
        if (s.display == .none or s.position == .absolute or s.position == .fixed) continue;
        try ids.append(a, cid);
    }
    const arrangement: Arrangement = try .init(a, tree, id, ids.items, style.indefinite, height orelse style.indefinite);
    const cols = try arrangement.columnTracks(a, style.indefinite);
    const wants = if (tree.has_ratios or tree.has_frames)
        try arrangement.wantsInHeight(a, tree, ids.items, gs, cols, height, measurer, depth + 1)
    else
        try arrangement.plainWants(a, tree, ids.items, cols, measurer, depth + 1);
    // An `auto` track is as wide as a word of its items if the grid shrinks to them.
    for (wants) |*want| want.automatic = @max(want.automatic, want.min);

    const gap = gs.usedColumnGap(style.indefinite);
    const least, const most = grid_tracks.leastAndMost(cols, wants, gap);
    return .{ .min_w = least, .max_w = most };
}
