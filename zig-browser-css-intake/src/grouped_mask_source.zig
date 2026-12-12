//! Source census only for the bounded signed SVG/three-plate mask family.
//! The witness conveys no stylesheet, image decoder, or paint permission.
const std = @import("std");
const dom = @import("dom");
const c = @import("cascade");
const input = @import("indexed_source.zig");
const inline_mask = @import("svg_mask_inline.zig");
pub const Held = error{UnprovedGroupedMaskSource};
pub const Epoch = struct { document_sha256: [32]u8, generation: u64 };
pub const Circle = union(enum) { white_stroke: i16, black_disk: i16 };
pub const Image = struct { node: u16, plate: u16, route: []const u8, empty_alt: bool };
pub const Owner = struct {
    epoch: Epoch,
    group: u16,
    host: u16,
    defs: u16,
    mask: u16,
    consumer: u16,
    plates: [3]u16,
    circles: [5]u16,
    operations: [5]Circle,
    images: [6]Image,
    fragment: []const u8,
    source_style: []const u8,
    presentation_fill: []const u8,
};
fn element(rows: []const input.NodeInfo, id: u16) Held!c.Element {
    if (id >= rows.len) return error.UnprovedGroupedMaskSource;
    return rows[id].element orelse error.UnprovedGroupedMaskSource;
}
fn equals(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
fn required(attrs: []const c.Attribute, name: []const u8) Held![]const u8 {
    var result: ?[]const u8 = null;
    for (attrs) |attr| if (std.ascii.eqlIgnoreCase(attr.name, name)) {
        if (result != null) return error.UnprovedGroupedMaskSource;
        result = attr.value;
    };
    return result orelse error.UnprovedGroupedMaskSource;
}
fn literal(attrs: []const c.Attribute, name: []const u8, value: []const u8) bool {
    return equals(required(attrs, name) catch return false, value);
}
fn children(doc: dom.Document, parent: u16, out: []u16) Held!void {
    var count: usize = 0;
    for (doc.nodes[@as(usize, parent) + 1 ..], @as(usize, parent) + 1..) |node, i| {
        if (node.parent != parent) continue;
        if (node.kind == .text and std.mem.trim(u8, node.value, " \t\r\n\x0c").len == 0) continue;
        if (node.kind != .element or count == out.len or i > std.math.maxInt(u16)) return error.UnprovedGroupedMaskSource;
        out[count] = @intCast(i);
        count += 1;
    }
    if (count != out.len) return error.UnprovedGroupedMaskSource;
}
fn leaves(doc: dom.Document, ids: []const u16) Held!void {
    for (doc.nodes) |node| if (node.parent) |p| {
        if (std.mem.indexOfScalar(u16, ids, p) != null and
            !(node.kind == .text and std.mem.trim(u8, node.value, " \t\r\n\x0c").len == 0))
            return error.UnprovedGroupedMaskSource;
    };
}

pub fn identify(epoch: Epoch, html: []const u8, doc: dom.Document, rows: []const input.NodeInfo, host: u16) Held!Owner {
    if (epoch.generation == 0 or std.mem.allEqual(u8, &epoch.document_sha256, 0) or
        rows.len != doc.nodes.len or host >= doc.nodes.len) return error.UnprovedGroupedMaskSource;
    var actual: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(html, &actual, .{});
    if (!std.mem.eql(u8, &actual, &epoch.document_sha256)) return error.UnprovedGroupedMaskSource;
    const begin = @intFromPtr(html.ptr);
    for (doc.nodes, rows) |node, row| {
        const pos = @intFromPtr(node.value.ptr);
        if (pos < begin or pos - begin > html.len or node.value.len > html.len - (pos - begin))
            return error.UnprovedGroupedMaskSource;
        if (node.kind == .element) {
            const e = row.element orelse return error.UnprovedGroupedMaskSource;
            if (e.tag.ptr != node.value.ptr or e.tag.len != node.value.len) return error.UnprovedGroupedMaskSource;
        }
    }
    const group = doc.nodes[host].parent orelse return error.UnprovedGroupedMaskSource;
    var ancestor: ?u16 = group;
    while (ancestor) |id| : (ancestor = doc.nodes[id].parent) {
        const tag = doc.nodes[id].value;
        if (std.ascii.eqlIgnoreCase(tag, "svg") or std.ascii.eqlIgnoreCase(tag, "math") or std.ascii.eqlIgnoreCase(tag, "template"))
            return error.UnprovedGroupedMaskSource;
    }

    const group_el = try element(rows, group);
    const host_el = try element(rows, host);
    if (!equals(group_el.tag, "span") or !equals(host_el.tag, "svg") or host_el.attributes.len != 4 or
        !literal(host_el.attributes, "width", "58") or !literal(host_el.attributes, "height", "26") or
        !literal(host_el.attributes, "viewBox", "-1 -1 58 26")) return error.UnprovedGroupedMaskSource;
    _ = try required(host_el.attributes, "class"); // No inference of styles from the class tokens.
    var group_children: [4]u16 = undefined;
    try children(doc, group, &group_children);
    if (group_children[3] != host) return error.UnprovedGroupedMaskSource;
    var host_children: [2]u16 = undefined;
    try children(doc, host, &host_children);
    const defs = host_children[0];
    const consumer = host_children[1];
    const defs_el = try element(rows, defs);
    const dst = try element(rows, consumer);
    if (!equals(defs_el.tag, "defs") or defs_el.attributes.len != 0 or !equals(dst.tag, "rect") or dst.attributes.len != 6)
        return error.UnprovedGroupedMaskSource;
    var mask_child: [1]u16 = undefined;
    try children(doc, defs, &mask_child);
    const mask = mask_child[0];
    const source = try element(rows, mask);
    if (!equals(source.tag, "mask") or source.attributes.len != 7 or
        !literal(source.attributes, "maskUnits", "userSpaceOnUse")) return error.UnprovedGroupedMaskSource;
    for ([_]c.Element{ source, dst }) |e| {
        if (!literal(e.attributes, "x", "-1") or !literal(e.attributes, "y", "-1") or
            !literal(e.attributes, "width", "58") or !literal(e.attributes, "height", "26"))
            return error.UnprovedGroupedMaskSource;
    }
    const fragment = try required(source.attributes, "id");
    if (fragment.len == 0 or fragment.len > 64) return error.UnprovedGroupedMaskSource;
    for (fragment) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '_' and ch != '-') return error.UnprovedGroupedMaskSource;
    const link = try required(dst.attributes, "mask");
    if (link.len != fragment.len + 6 or !std.mem.startsWith(u8, link, "url(#") or
        !std.mem.endsWith(u8, link, ")") or !equals(link[5 .. link.len - 1], fragment))
        return error.UnprovedGroupedMaskSource;
    var occurrences: usize = 0;
    for (rows) |row| if (row.element) |e| {
        for (e.attributes) |attr| {
            if (std.ascii.eqlIgnoreCase(attr.name, "id") and equals(attr.value, fragment)) occurrences += 1;
        }
    };
    if (occurrences != 1) return error.UnprovedGroupedMaskSource;

    const style = try required(source.attributes, "style");
    if ((inline_mask.parse(style) catch return error.UnprovedGroupedMaskSource) != .luminance)
        return error.UnprovedGroupedMaskSource;
    var out: Owner = .{ .epoch = epoch, .group = group, .host = host, .defs = defs, .mask = mask, .consumer = consumer, .plates = group_children[0..3].*, .circles = undefined, .operations = undefined, .images = undefined, .fragment = fragment, .source_style = style, .presentation_fill = try required(dst.attributes, "fill") };
    try children(doc, mask, &out.circles);
    for (out.circles, [_][]const u8{ "12", "28", "28", "44", "44" }, [_]i16{ 13, 29, 29, 45, 45 }, 0..) |id, x, center, i| {
        const e = try element(rows, id);
        if (!equals(e.tag, "circle") or !literal(e.attributes, "cx", x) or !literal(e.attributes, "cy", "12"))
            return error.UnprovedGroupedMaskSource;
        if (i == 1 or i == 3) {
            if (e.attributes.len != 4 or !literal(e.attributes, "fill", "black") or !literal(e.attributes, "r", "12"))
                return error.UnprovedGroupedMaskSource;
            out.operations[i] = .{ .black_disk = center };
        } else {
            if (e.attributes.len != 5 or !literal(e.attributes, "fill", "none") or !literal(e.attributes, "stroke", "white") or !literal(e.attributes, "r", "12.5"))
                return error.UnprovedGroupedMaskSource;
            out.operations[i] = .{ .white_stroke = center };
        }
    }
    var image_nodes: [6]u16 = undefined;
    for (out.plates, 0..) |plate, i| {
        const e = try element(rows, plate);
        if (!equals(e.tag, "span")) return error.UnprovedGroupedMaskSource;
        try children(doc, plate, image_nodes[2 * i ..][0..2]);
        for (image_nodes[2 * i ..][0..2], 0..) |img, j| {
            const a = try element(rows, img);
            if (!equals(a.tag, "img") or !literal(a.attributes, "width", "14") or !literal(a.attributes, "height", "14"))
                return error.UnprovedGroupedMaskSource;
            const route = try required(a.attributes, "src");
            // Record the actual source, not a grant to fetch or omit bytes.
            if (route.len == 0 or route.len > 256) return error.UnprovedGroupedMaskSource;
            out.images[2 * i + j] = .{ .node = img, .plate = plate, .route = route, .empty_alt = literal(a.attributes, "alt", "") };
        }
    }
    try leaves(doc, &out.circles);
    try leaves(doc, &.{consumer});
    try leaves(doc, &image_nodes);
    return out;
}

/// Locate exactly one matching candidate by its source topology, never by
/// fixed document ordinals or a hostname. Multiple proved groups are still
/// outside the consumed single-isolated-owner contract.
pub fn locate(epoch: Epoch, html: []const u8, doc: dom.Document, rows: []const input.NodeInfo) Held!Owner {
    var candidate: ?Owner = null;
    if (doc.nodes.len != rows.len) return error.UnprovedGroupedMaskSource;
    for (doc.nodes, 0..) |node, i| {
        if (node.kind != .element or !equals(node.value, "mask") or i > std.math.maxInt(u16)) continue;
        const defs = node.parent orelse continue;
        const host = doc.nodes[defs].parent orelse continue;
        const witness = identify(epoch, html, doc, rows, host) catch continue;
        if (witness.mask != i or candidate != null) return error.UnprovedGroupedMaskSource;
        candidate = witness;
    }
    return candidate orelse error.UnprovedGroupedMaskSource;
}
