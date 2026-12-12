//! Structural source binder for a marker-free positioned grid List with
//! one full-span subgrid wrapper per row and one inner full-span subgrid.
//! This establishes membership, never visible paint, clipping or hit authority.
const std = @import("std");
const dom = @import("dom");
const css = @import("cascade");
const hold = error.UnprovedIntrinsicGridList;
const max_rows = 32;
const max_columns = 32;
const max_source_cells = 256;

pub const Observation = struct {
    style: css.Style,
    hidden: bool,
    /// Independent generated/marker ink, not just a principal display check.
    generated_or_marker: bool,
    /// Exact direct native href; never derive a route from the source tag.
    hyperlink: bool,
};
pub const Observe = struct {
    ctx: *const anyopaque,
    get: *const fn (*const anyopaque, u16) ?Observation,
    fn at(self: Observe, index: u16) !Observation {
        const value = self.get(self.ctx, index) orelse return hold;
        if (value.hidden or value.generated_or_marker or (value.style.direction orelse .ltr) != .ltr)
            return hold;
        return value;
    }
};
pub const Lane = struct {
    row: u16,
    inner: u16,
    first_cell: u16,
    navigation_source: ?u16,
    trailing_empty_auto_rows: u8,
};
pub const Bound = struct {
    root: u16,
    parent: u16,
    /// Native ordered lookup, indexed from zero within the row/column tape.
    columns: u8,
    lanes: [max_rows]Lane = undefined,
    count: u8 = 0,
    sources: [max_source_cells]u16 = undefined,
    cells: u16 = 0,
};

fn autoInset(v: ?css.Offset) bool {
    const value = v orelse return true;
    return value == .auto or (value == .px and value.px == 0);
}
fn autoLine(v: ?css.Grid.Line) bool {
    return (v orelse .auto) == .auto;
}
fn eligibleNeutral(style: css.Style) bool {
    return style.z_index == null and style.isolation != .isolate and
        (style.mix_blend_mode orelse .normal) == .normal and (style.opacity orelse 1) == 1 and
        style.contain == null and (style.content_visibility orelse .visible) == .visible and
        style.transform == null and style.translate == null and style.scale == null and
        style.clip == null and (style.clip_path orelse .none) == .none and
        (style.filter orelse .none) == .none and style.neutral_filter == null and style.backdrop_filter == null and
        (style.overflow_x orelse .visible) == .visible and (style.overflow_y orelse .visible) == .visible;
}
fn fullSpan(style: css.Style, columns: u8) bool {
    const list = style.grid_template_columns orelse return false;
    if (style.display != .grid or !eligibleNeutral(style) or
        (style.position orelse .static) != .static or
        !list.subgrid or list.len != 0 or list.named_len != 0 or list.auto_repeat != null or
        !autoLine(style.grid_row_start) or !autoLine(style.grid_row_end) or
        (style.grid_auto_flow orelse .row) != .row)
        return false;
    const first = style.grid_column_start orelse return false;
    const last = style.grid_column_end orelse return false;
    if (first != .line or first.line != 1) return false;
    return (last == .from_end and last.from_end == 1) or
        (last == .line and last.line == columns + 1);
}
fn autoRows(style: css.Style) !u8 {
    if ((style.row_gap orelse 0) != 0) return hold;
    var explicit: usize = if (style.grid_template_areas) |areas| areas.rows else 0;
    for ([_]?css.Grid.List{ style.grid_template_rows, style.grid_auto_rows }, 0..) |given, role| {
        const rows = given orelse continue;
        const count = rows.expandedLen();
        if (rows.subgrid or rows.auto_repeat != null or rows.named_len != 0 or count > max_rows)
            return hold;
        for (0..count) |i| {
            const track = rows.trackAt(i);
            if (!track.auto_track or track.min_content_track or track.flex != null or track.minimum != 0 or track.maximum != null)
                return hold;
        }
        if (role == 0) explicit = @max(explicit, count);
    }
    return @intCast(@max(1, explicit));
}
fn rootColumns(style: css.Style) !u8 {
    const list = style.grid_template_columns orelse return hold;
    const count = list.expandedLen();
    if (!eligibleNeutral(style) or style.display != .grid or style.position != .relative or style.list_style != .none or
        !autoInset(style.top) or !autoInset(style.right) or !autoInset(style.bottom) or !autoInset(style.left) or
        !autoInset(style.inset_inline_start) or !autoInset(style.inset_inline_end) or
        !autoInset(style.inset_block_start) or !autoInset(style.inset_block_end) or
        !autoLine(style.grid_column_start) or !autoLine(style.grid_column_end) or
        !autoLine(style.grid_row_start) or !autoLine(style.grid_row_end) or
        (style.grid_auto_flow orelse .row) != .row or
        (if (style.grid_template_areas) |areas| areas.rows != 0 else false) or
        list.subgrid or list.named_len != 0 or list.auto_repeat != null or count == 0 or count > max_columns)
        return hold;
    for (0..count) |i| {
        const track = list.trackAt(i);
        if (!track.auto_track or track.min_content_track or track.flex != null or track.minimum != 0 or track.maximum != null)
            return hold;
    }
    return @intCast(count);
}

fn element(node: dom.Node, tag: []const u8) bool {
    return node.kind == .element and dom.eq(node.value, tag);
}

const Children = struct {
    doc: dom.Document,
    owner: u16,
    cursor: usize,
    fn begin(doc: dom.Document, owner: u16) Children {
        return .{ .doc = doc, .owner = owner, .cursor = @as(usize, owner) + 1 };
    }
    fn next(self: *Children) !?u16 {
        while (self.cursor < self.doc.nodes.len) {
            const pos = self.cursor;
            const node = self.doc.nodes[pos];
            const parent = node.parent orelse return null;
            if (parent < self.owner) return null;
            self.cursor += 1;
            if (parent != self.owner) continue;
            if (node.kind == .element) return std.math.cast(u16, pos) orelse return hold;
            if (dom.trim(node.value).len != 0) return hold;
        }
        return null;
    }
};

/// Called before publishing an alternate principal. All observed values
/// must come from the current document's native computed style, not an
/// intercepted browser's rects or stale source ID.
pub fn bind(doc: dom.Document, root: u16, parent: u16, style: Observe) !Bound {
    if (root >= doc.nodes.len or parent >= root or doc.nodes[root].parent != parent or
        !element(doc.nodes[root], "ul"))
        return hold;
    const own = try style.at(root);
    if (own.hyperlink) return hold;
    const columns = try rootColumns(own.style);
    var result: Bound = .{ .root = root, .parent = parent, .columns = columns };
    var row_iter = Children.begin(doc, root);
    while (try row_iter.next()) |row| {
        if (result.count == max_rows or result.cells + columns > max_source_cells or !element(doc.nodes[row], "li"))
            return hold;
        const row_style = try style.at(row);
        if (row_style.hyperlink or row_style.style.list_style != .none or
            !fullSpan(row_style.style, columns) or try autoRows(row_style.style) != 1)
            return hold;
        var direct = Children.begin(doc, row);
        const inner = (try direct.next()) orelse return hold;
        if ((try direct.next()) != null) return hold;
        const inside = try style.at(inner);
        if (!fullSpan(inside.style, columns) or
            !(element(doc.nodes[inner], "a") or element(doc.nodes[inner], "div")) or
            (inside.hyperlink != element(doc.nodes[inner], "a")))
            return hold;
        const row_tracks = try autoRows(inside.style);
        var cells = Children.begin(doc, inner);
        result.lanes[result.count] = .{ .row = row, .inner = inner, .first_cell = result.cells, .navigation_source = if (inside.hyperlink) inner else null, .trailing_empty_auto_rows = row_tracks - 1 };
        for (0..columns) |_| {
            const cell = (try cells.next()) orelse return hold;
            const candidate = try style.at(cell);
            if (candidate.hyperlink or (candidate.style.position orelse .static) != .static or
                !autoLine(candidate.style.grid_column_start) or !autoLine(candidate.style.grid_column_end) or
                !autoLine(candidate.style.grid_row_start) or !autoLine(candidate.style.grid_row_end) or
                !(element(doc.nodes[cell], "div") or element(doc.nodes[cell], "span")))
                return hold;
            // A cell's descendants, text, border and paint are retained.
            // This tape does not certify effects or waive their validation.
            result.sources[result.cells] = cell;
            result.cells += 1;
        }
        if ((try cells.next()) != null) return hold;
        result.count += 1;
    }
    if (result.count == 0 or result.cells != @as(u16, result.count) * columns)
        return hold;
    return result;
}

const Fixture = struct {
    doc: dom.Document,
    cols: css.Grid.List,
    inherited: css.Grid.List,
    areas: css.Grid.Areas,
    invalidate: ?u16 = null,
    fn observe(ptr: *const anyopaque, idx: u16) ?Observation {
        const self: *const Fixture = @ptrCast(@alignCast(ptr));
        const tag = self.doc.nodes[idx].value;
        var ob: Observation = .{ .style = .{}, .hidden = false, .generated_or_marker = idx == self.invalidate, .hyperlink = false };
        if (dom.eq(tag, "ul")) {
            ob.style.display = .grid;
            ob.style.grid_template_columns = self.cols;
            ob.style.position = .relative;
            ob.style.list_style = .none;
        } else if (dom.eq(tag, "li") or dom.eq(tag, "a")) {
            ob.style.display = .grid;
            ob.style.grid_template_columns = self.inherited;
            ob.style.list_style = .none;
            ob.style.grid_column_start = .{ .line = 1 };
            ob.style.grid_column_end = .{ .from_end = 1 };
            ob.hyperlink = dom.eq(tag, "a");
            if (ob.hyperlink) ob.style.grid_template_areas = self.areas;
        }
        return ob;
    }
};
test "direct live rows retain link owner and reject generated/competing source" {
    const a = std.testing.allocator;
    const raw = "<section><ul><li><a href='/owned'><div>Left</div> <span>Right</span></a></li></ul></section>";
    const doc = try dom.parse(a, raw, .{});
    defer doc.deinit(a);
    var fixture: Fixture = .{ .doc = doc, .cols = try css.Grid.List.parse("repeat(2,auto)"), .inherited = try css.Grid.List.parse("subgrid"), .areas = try css.Grid.Areas.parse("\"a b\" \"c c\" \"d d\"") };
    const recipe: Observe = .{ .ctx = &fixture, .get = Fixture.observe };
    const owned = try bind(doc, 1, 0, recipe);
    try std.testing.expectEqual(@as(u8, 2), owned.columns);
    try std.testing.expectEqual(@as(u8, 1), owned.count);
    try std.testing.expectEqual(@as(?u16, 3), owned.lanes[0].navigation_source);
    try std.testing.expectEqual(@as(u16, 2), owned.cells);
    try std.testing.expectEqual(@as(u8, 2), owned.lanes[0].trailing_empty_auto_rows);
    fixture.invalidate = owned.sources[1];
    try std.testing.expectError(hold, bind(doc, 1, 0, recipe));
    try std.testing.expectError(hold, bind(doc, 1, 1, recipe));
}
