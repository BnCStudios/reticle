//! An inert, opt-in application/xhtml+xml snapshot. The host never renders
//! XML through HTML recovery or grants the XML parser I/O or scripting.
const std = @import("std");
const dom = @import("dom");
const cascade = @import("cascade");
const intake = @import("intake");
const layout = @import("layout");
const xml = @import("static_xhtml.zig");

fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

fn among(raw: []const u8, known: []const []const u8) bool {
    for (known) |name| if (eq(raw, name)) return true;
    return false;
}

pub fn prepare(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, prefs: intake.Preferences, receipt: *intake.Certification, page: *intake.Frame) !void {
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rows = try xml.parse(a, source, .{ .bytes = intake.max_input, .nodes = intake.max_snapshot_nodes, .depth = 64 });
    const nodes = try a.alloc(dom.Node, rows.len);
    const attrs = try a.alloc(intake.TreeAttrs, rows.len);
    for (rows, nodes, attrs) |row, *node, *attrs_row| {
        if (row.kind == .element and among(row.value, &.{
            "script", "noscript", "template", "iframe", "object", "embed", "frame",   "frameset",    "base", "portal",
            "audio",  "video",    "source",   "track",  "img",    "input", "picture", "fencedframe",
        })) return error.UnsupportedXhtmlElement;
        var stock_sheet = false;
        if (eq(row.value, "link") and prefs.pinned_ahem != null) {
            var has_href = false;
            var has_rel = false;
            for (row.attrs) |attr| {
                if (eq(attr.name, "href")) has_href = eq(attr.value, "/fonts/ahem.css");
                if (eq(attr.name, "rel")) has_rel = std.ascii.eqlIgnoreCase(std.mem.trim(u8, attr.value, " \t\r\n"), "stylesheet");
            }
            stock_sheet = has_href and has_rel;
        }
        const attributes = try a.alloc(cascade.Attribute, row.attrs.len);
        var used: usize = 0;
        for (row.attrs) |attr| {
            // The XMLNS declaration is not a no-namespace attribute for
            // an unqualified CSS attribute selector.
            if (eq(attr.name, "xmlns")) continue;
            const link = eq(row.value, "link");
            if (std.ascii.startsWithIgnoreCase(attr.name, "on") or
                among(attr.name, &.{ "src", "srcdoc", "srcset", "background", "poster", "ping", "action", "formaction" }) or
                (eq(attr.name, "href") and !link) or
                (eq(row.value, "meta") and eq(attr.name, "http-equiv")))
                return error.UnsupportedXhtmlExternalResource;
            // The only link relations admitted are inert metadata. CSS,
            // icons, preloads, archives and unknown semantics are refused.
            if (link and eq(attr.name, "rel") and !stock_sheet) {
                var tokens = std.mem.tokenizeAny(u8, attr.value, " \t\r\n\x0c");
                while (tokens.next()) |token| {
                    for ([_][]const u8{ "help", "author", "reviewer", "match", "mismatch", "bookmark", "alternate", "license" }) |rel| {
                        if (std.ascii.eqlIgnoreCase(token, rel)) break;
                    } else return error.UnsupportedXhtmlExternalResource;
                }
            }
            attributes[used] = .{ .name = attr.name, .value = attr.value };
            used += 1;
        }
        node.* = .{
            .kind = if (row.kind == .element) .element else .text,
            .parent = row.parent,
            .value = row.value,
        };
        attrs_row.* = .{ .attributes = attributes[0..used] };
    }
    try intake.buildCertifiedRecoveredTree(allocator, source, .{ .nodes = nodes }, attrs, options, prefs, receipt, page);
}
