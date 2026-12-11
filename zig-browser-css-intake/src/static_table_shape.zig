const std = @import("std");
const dom = @import("dom");
const table = @import("layout").AutoTable;

pub const Error = error{ UnsupportedTableShape, TableShapeLimit };
pub const Role = enum { table, caption, header_group, body_group, footer_group, row, header_cell, data_cell };
pub const Section = enum { header, body, footer };
const GroupKind = struct { section: Section, role: Role };
const none: u16 = std.math.maxInt(u16);

/// Structural validation cannot prove HTML attributes or used CSS. A caller
/// must supply proofs for each semantic node, including the absence of spans,
/// display overrides, competing borders, unsupported width or text features,
/// and non-static placement. The compiler will not silently opt in.
pub const Policy = struct {
    ctx: *const anyopaque,
    admit: *const fn (*const anyopaque, u16, Role) bool,
    // Computed CSS layout roles, never new HTML element identities.
    css_role: ?*const fn (*const anyopaque, u16) ?Role = null,
};

pub const Cell = struct {
    node: u16,
    kind: enum { header, data },
};
pub const Row = struct { node: u16, section: Section };
pub const Shape = struct {
    table_node: u16,
    caption: ?u16 = null,
    columns: usize = 0,
    rows: [table.max_rows]Row = undefined,
    row_count: usize = 0,
    cells: [table.max_rows * table.max_columns]Cell = undefined,
    cell_count: usize = 0,
};

fn sectionRole(tag: []const u8) ?GroupKind {
    if (dom.eq(tag, "thead")) return .{ .section = .header, .role = .header_group };
    if (dom.eq(tag, "tbody")) return .{ .section = .body, .role = .body_group };
    if (dom.eq(tag, "tfoot")) return .{ .section = .footer, .role = .footer_group };
    return null;
}

fn hasRole(policy: Policy, id: u16, tag: []const u8, expected: Role, html: []const u8) bool {
    if (policy.css_role) |classify| return switch (expected) {
        .table, .row, .data_cell => classify(policy.ctx, id) == expected,
        else => false,
    };
    return dom.eq(tag, html);
}

fn finishRow(shape: *Shape, row_start: usize) Error!void {
    const n = shape.cell_count - row_start;
    if (n == 0) return error.UnsupportedTableShape;
    if (shape.columns == 0) shape.columns = n else if (shape.columns != n) return error.UnsupportedTableShape;
}

/// Lower one explicit/recovered HTML table subtree without cloning markup.
/// This preserves source node IDs for style, glyphs, paint and diagnostics.
/// Accepting an attribute-safe grid does not itself admit rendering.
pub fn lower(doc: dom.Document, root: u16, policy: Policy) Error!Shape {
    if (root >= doc.nodes.len or doc.nodes.len >= none) return error.UnsupportedTableShape;
    if (doc.nodes[root].kind != .element or !hasRole(policy, root, doc.nodes[root].value, .table, "table") or !policy.admit(policy.ctx, root, .table))
        return error.UnsupportedTableShape;

    var shape: Shape = .{ .table_node = root };
    var active_group: u16 = none;
    var active_row: u16 = none;
    var active_leaf: u16 = none;
    var group_seen = false;
    var direct_seen = false;
    var section: Section = .body;
    var previous_section: ?Section = null;
    var row_start: usize = 0;

    for (doc.nodes[root + 1 ..], root + 1..) |node, raw_id| {
        const parent = node.parent orelse break;
        if (parent < root) break;
        const id: u16 = @intCast(raw_id);
        if (node.kind == .text) {
            if (active_leaf != none and parent == active_leaf) continue;
            if (dom.trim(node.value).len == 0 and (parent == root or parent == active_group or parent == active_row)) continue;
            return error.UnsupportedTableShape;
        }

        if (parent == root) {
            if (active_row != none) try finishRow(&shape, row_start);
            active_group = none;
            active_row = none;
            active_leaf = none;
            if (policy.css_role == null and dom.eq(node.value, "caption")) {
                if (shape.caption != null or !policy.admit(policy.ctx, id, .caption))
                    return error.UnsupportedTableShape;
                shape.caption = id;
                active_leaf = id;
                continue;
            }
            if (if (policy.css_role == null) sectionRole(node.value) else null) |g| {
                if (direct_seen or (previous_section != null and @backingInt(g.section) < @backingInt(previous_section.?)) or
                    (previous_section == g.section and g.section != .body) or !policy.admit(policy.ctx, id, g.role))
                    return error.UnsupportedTableShape;
                active_group = id;
                group_seen = true;
                section = g.section;
                previous_section = g.section;
                continue;
            }
            if (group_seen or !hasRole(policy, id, node.value, .row, "tr")) return error.UnsupportedTableShape;
            direct_seen = true;
            section = .body;
        }

        if (parent == root or parent == active_group) {
            if (!hasRole(policy, id, node.value, .row, "tr") or !policy.admit(policy.ctx, id, .row))
                return error.UnsupportedTableShape;
            if (shape.row_count == table.max_rows) return error.TableShapeLimit;
            if (active_row != none) try finishRow(&shape, row_start);
            shape.rows[shape.row_count] = .{ .node = id, .section = section };
            shape.row_count += 1;
            row_start = shape.cell_count;
            active_row = id;
            active_leaf = none;
        } else if (parent == active_row) {
            const header = policy.css_role == null and dom.eq(node.value, "th");
            if ((!header and !hasRole(policy, id, node.value, .data_cell, "td")) or !policy.admit(policy.ctx, id, if (header) .header_cell else .data_cell))
                return error.UnsupportedTableShape;
            if (shape.cell_count - row_start == table.max_columns) return error.TableShapeLimit;
            shape.cells[shape.cell_count] = .{ .node = id, .kind = if (header) .header else .data };
            shape.cell_count += 1;
            active_leaf = id;
        } else return error.UnsupportedTableShape;
    }
    if (active_row != none) try finishRow(&shape, row_start);
    if (shape.row_count == 0 or shape.cell_count != shape.row_count * shape.columns) return error.UnsupportedTableShape;
    return shape;
}

fn testPolicy(ctx: *const anyopaque, index: u16, _: Role) bool {
    const disallowed: *const u16 = @ptrCast(@alignCast(ctx));
    return index != disallowed.*;
}

test "lower explicit semantic grids while preserving source roles, groups and the exact cell order" {
    const source =
        "<table><caption>Caption</caption><thead><tr><th>A</th><th>B</th></tr></thead>" ++
        "<tbody><tr><td>C</td><td>D</td></tr></tbody><tbody><tr><td>E</td><td>F</td></tr></tbody>" ++
        "<tfoot><tr><td>G</td><td>H</td></tr></tfoot></table><p>Sibling</p>";
    const a = std.testing.allocator;
    const tree = try dom.parse(a, source, .{});
    defer tree.deinit(a);
    const shape = try lower(tree, 0, .{ .ctx = &none, .admit = testPolicy });
    try std.testing.expectEqual(@as(?u16, 1), shape.caption);
    try std.testing.expectEqual(@as(usize, 2), shape.columns);
    try std.testing.expectEqual(@as(usize, 4), shape.row_count);
    try std.testing.expectEqual(Section.header, shape.rows[0].section);
    try std.testing.expectEqual(Section.footer, shape.rows[3].section);
    try std.testing.expectEqualStrings("th", tree.nodes[shape.cells[0].node].value);
    try std.testing.expectEqualStrings("td", tree.nodes[shape.cells[7].node].value);
    try std.testing.expectError(error.UnsupportedTableShape, lower(tree, 0, .{ .ctx = &shape.cells[4].node, .admit = testPolicy }));
}

test "ragged, nested, reordered and ambiguous table trees remain outside the profile" {
    const a = std.testing.allocator;
    for ([_][]const u8{
        "<table><tbody><tr><td>X</td></tr><tr><td>X</td><td>X</td></tr></tbody></table>",
        "<table><tr><td><span>X</span></td></tr></table>",
        "<table><caption>One</caption><caption>Two</caption><tr><td>X</td></tr></table>",
        "<table><tfoot><tr><td>X</td></tr></tfoot><tbody><tr><td>X</td></tr></tbody></table>",
        "<table><tr><td>X</td></tr><tbody><tr><td>X</td></tr></tbody></table>",
        "<table><colgroup></colgroup><tr><td>X</td></tr></table>",
    }) |source| {
        const tree = try dom.parse(a, source, .{});
        defer tree.deinit(a);
        try std.testing.expectError(error.UnsupportedTableShape, lower(tree, 0, .{ .ctx = &none, .admit = testPolicy }));
    }
}

fn testCssRole(ctx: *const anyopaque, id: u16) ?Role {
    const roles: *const [6]?Role = @ptrCast(@alignCast(ctx));
    return if (id < roles.len) roles[id] else null;
}

fn testPermitCss(_: *const anyopaque, _: u16, _: Role) bool {
    return true;
}

test "typed CSS grid keeps source tags and refuses unproved or non-data roles" {
    const a = std.testing.allocator;
    const tree = try dom.parse(a, "<div><div><div>A</div><div>B</div></div></div>", .{});
    defer tree.deinit(a);
    var roles: [6]?Role = .{ .table, .row, .data_cell, null, .data_cell, null };
    const policy: Policy = .{ .ctx = &roles, .admit = testPermitCss, .css_role = testCssRole };
    const shape = try lower(tree, 0, policy);
    try std.testing.expectEqual(@as(usize, 2), shape.columns);
    try std.testing.expectEqual(@as(u16, 4), shape.cells[1].node);
    try std.testing.expectEqualStrings("div", tree.nodes[shape.cells[1].node].value);
    roles[4] = .header_cell;
    try std.testing.expectError(error.UnsupportedTableShape, lower(tree, 0, policy));
    roles[4] = null;
    try std.testing.expectError(error.UnsupportedTableShape, lower(tree, 0, policy));
    try std.testing.expectError(error.UnsupportedTableShape, lower(tree, 0, .{ .ctx = &roles, .admit = testPermitCss }));
}
