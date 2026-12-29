//! Tables in Markdown have one line for each row, so only those become one whose cells hold no more than
//! that. Others were made for the look of the page.

const std = @import("std");
const dom_runtime = @import("dom_runtime");
const markdown = @import("markdown.zig");

const Converter = markdown.Converter;
const NodeId = dom_runtime.NodeId;
const none = dom_runtime.none;

/// More of them are no table that anybody reads, and pages may ask for any number.
const max_columns = 100;

const Cell = struct { id: NodeId, is_shown: bool, is_header: bool, columns: usize, rows: usize };
const Row = struct { cells: []const Cell, is_head: bool };

/// False when the table is none, and nothing was written.
pub fn write(self: *Converter, id: NodeId, state: markdown.State) !bool {
    if (self.text.is_flat) return false;
    if (self.doc.getAttribute(id, "role")) |role| for ([_][]const u8{ "presentation", "none" }) |plain| {
        if (std.ascii.eqlIgnoreCase(role, plain)) return false;
    };
    if (hasBlocks(self, id, state.depth)) return false;
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var rows: std.ArrayList(Row) = .empty;
    try collect(self, arena, id, state, false, &rows);

    // Where cells of rows above reach down to.
    var reach: [max_columns]usize = @splat(0);
    var width: usize = 0;
    for (rows.items, 0..) |row, y| {
        var x: usize = 0;
        for (row.cells) |cell| {
            while (x < max_columns and reach[x] > y) x += 1;
            if (cell.columns > max_columns - x) return false;
            for (reach[x..][0..cell.columns]) |*end| end.* = y +| cell.rows;
            x += cell.columns;
        }
        width = @max(width, x);
    }
    if (width < 2) return false;

    try captions(self, id, state);
    self.text.leave(.block);
    const has_head = rows.items[0].is_head or for (rows.items[0].cells) |cell| {
        if (!cell.is_header) break false;
    } else true;
    var line: std.ArrayList(u8) = .empty;
    reach = @splat(0);
    if (!has_head) {
        for (0..width) |_| try line.appendSlice(arena, "|  ");
        try line.append(arena, '|');
        try self.text.raw(line.items);
        try separator(self, arena, width);
    }
    for (rows.items, 0..) |row, y| {
        line.clearRetainingCapacity();
        var x: usize = 0;
        for (row.cells) |cell| {
            while (x < max_columns and reach[x] > y) : (x += 1) try line.appendSlice(arena, "|  ");
            try line.appendSlice(arena, "| ");
            var inner = state;
            inner.is_shown = cell.is_shown;
            inner.is_bold = cell.is_header;
            inner.depth += 3;
            const inside = try self.apart(cell.id, inner);
            defer self.gpa.free(inside.text);
            for (inside.text) |c| {
                if (c == '|') try line.append(arena, '\\');
                try line.append(arena, c);
            }
            try line.append(arena, ' ');
            for (1..cell.columns) |_| try line.appendSlice(arena, "|  ");
            for (reach[x..][0..cell.columns]) |*end| end.* = y +| cell.rows;
            x += cell.columns;
        }
        while (x < width) : (x += 1) try line.appendSlice(arena, "|  ");
        try line.append(arena, '|');
        if (y == 0 and has_head) {
            try self.text.raw(line.items);
            try separator(self, arena, width);
        } else try self.text.line(line.items);
    }
    self.text.leave(.block);
    return true;
}

fn separator(self: *Converter, arena: std.mem.Allocator, width: usize) !void {
    var line: std.ArrayList(u8) = .empty;
    for (0..width) |_| try line.appendSlice(arena, "| --- ");
    try line.append(arena, '|');
    try self.text.line(line.items);
}

/// Whether something is in it that needs lines of its own.
fn hasBlocks(self: *const Converter, id: NodeId, depth: usize) bool {
    if (depth > self.doc.limits.max_depth) return true;
    var child = self.doc.nodes.at(id).first_child;
    while (child != none) : (child = self.doc.nodes.at(child).next_sibling) {
        const node = self.doc.nodes.at(child);
        if (node.kind != .element) continue;
        for ([_][]const u8{ "table", "h1", "h2", "h3", "h4", "h5", "h6", "pre", "blockquote" }) |tag| if (std.mem.eql(u8, node.tag, tag)) return true;
        if (hasBlocks(self, child, depth + 1)) return true;
    }
    return false;
}

fn captions(self: *Converter, id: NodeId, state: markdown.State) !void {
    var child = self.doc.nodes.at(id).first_child;
    while (child != none) : (child = self.doc.nodes.at(child).next_sibling) {
        const node = self.doc.nodes.at(child);
        if (node.kind != .element or !std.mem.eql(u8, node.tag, "caption")) continue;
        const seen = self.look(child, node, state) orelse continue;
        var inner = state;
        inner.is_shown = seen.is_shown;
        self.text.leave(.block);
        try self.children(child, inner);
        self.text.leave(.block);
    }
}

fn collect(self: *Converter, arena: std.mem.Allocator, id: NodeId, state: markdown.State, is_head: bool, rows: *std.ArrayList(Row)) std.mem.Allocator.Error!void {
    var child = self.doc.nodes.at(id).first_child;
    while (child != none) : (child = self.doc.nodes.at(child).next_sibling) {
        const node = self.doc.nodes.at(child);
        if (node.kind != .element) continue;
        const is = struct {
            fn is(tag: []const u8, names: []const []const u8) bool {
                for (names) |name| if (std.mem.eql(u8, tag, name)) return true;
                return false;
            }
        }.is;
        if (id != child and is(node.tag, &.{ "thead", "tbody", "tfoot" })) {
            if (!is(self.doc.nodes.at(id).tag, &.{"table"})) continue;
            try collect(self, arena, child, state, is(node.tag, &.{"thead"}), rows);
            continue;
        }
        if (!is(node.tag, &.{"tr"}) or !(self.look(child, node, state) orelse continue).has_box) continue;
        var cells: std.ArrayList(Cell) = .empty;
        var at = node.first_child;
        while (at != none) : (at = self.doc.nodes.at(at).next_sibling) {
            const cell = self.doc.nodes.at(at);
            if (cell.kind != .element or !is(cell.tag, &.{ "td", "th" })) continue;
            const seen = self.look(at, cell, state) orelse continue;
            if (!seen.has_box) continue;
            try cells.append(arena, .{
                .id = at,
                .is_shown = seen.is_shown,
                .is_header = is(cell.tag, &.{"th"}),
                .columns = span(self.doc.getAttribute(at, "colspan")),
                .rows = span(self.doc.getAttribute(at, "rowspan")),
            });
        }
        if (cells.items.len > 0) try rows.append(arena, .{ .cells = cells.items, .is_head = is_head });
    }
}

fn span(text: ?[]const u8) usize {
    const number = std.fmt.parseInt(u16, std.mem.trim(u8, text orelse return 1, " \t\r\n"), 10) catch return 1;
    return @max(number, 1);
}
