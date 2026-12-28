//! Pages with more of something than most have are laid out to their end.

const std = @import("std");
const render = @import("render");

/// A page of `start`, `count` times `part`, and `end`.
fn repeated(allocator: std.mem.Allocator, start: []const u8, part: []const u8, count: usize, end: []const u8) ![]u8 {
    var html: std.ArrayList(u8) = .empty;
    errdefer html.deinit(allocator);
    try html.ensureTotalCapacity(allocator, 64 + start.len + part.len * count + end.len);
    html.appendSliceAssumeCapacity("<!doctype html><body style='margin:0'>");
    html.appendSliceAssumeCapacity(start);
    for (0..count) |_| html.appendSliceAssumeCapacity(part);
    html.appendSliceAssumeCapacity(end);
    return html.toOwnedSlice(allocator);
}

/// Checks where the element with the id `z` lies.
fn expectEnd(start: []const u8, part: []const u8, count: usize, end: []const u8, expected: [4]f32) !void {
    const allocator = std.testing.allocator;
    const html = try repeated(allocator, start, part, count, end);
    defer allocator.free(html);
    var page = try render.buildPage(allocator, html, .{ .viewport_width = 320, .viewport_height = 240 });
    defer page.deinit();
    const b = page.tree.nodes.items[page.findLayoutNodeById("z") orelse return error.TestUnexpectedResult].geom.border;
    try std.testing.expectEqual(expected, [4]f32{ b.x, b.y, b.w, b.h });
}

const last = "<div id=z style='height:3px'></div>";

test "many children, floats, items and words are all laid out" {
    try expectEnd("", "<p style='margin:0;height:1px'></p>", 20_000, last, .{ 0, 20_000, 320, 3 });
    try expectEnd("", "<i style='float:left;width:32px;height:2px'></i>", 5_000, "<div id=z style='clear:both;height:3px'></div>", .{ 0, 1_000, 320, 3 });
    try expectEnd("<div style='display:flex;flex-wrap:wrap'>", "<i style='width:32px;height:2px'></i>", 5_000, "</div>" ++ last, .{ 0, 1_000, 320, 3 });
    try expectEnd("<div style='display:grid;grid-template-columns:repeat(10,1fr)'>", "<i style='height:2px'></i>", 5_000, "</div>" ++ last, .{ 0, 1_000, 320, 3 });
    try expectEnd("<div style='line-height:2px;width:1px'>", "a b ", 10_000, "</div>" ++ last, .{ 0, 40_000, 320, 3 });
    try expectEnd("<div style='line-height:2px'>", "<br>", 20_000, "</div>" ++ last, .{ 0, 40_000, 320, 3 });
}

test "a table may have any number of rows, cells and columns" {
    const table = "<table style='border-spacing:0'>";
    const cell = "<td style='padding:0'><p style='margin:0;width:1px;height:1px'></p>";
    try expectEnd(table, "<tr>" ++ cell, 5_000, "</table>" ++ last, .{ 0, 5_000, 320, 3 });
    try expectEnd(table ++ "<tr>", cell, 300, "<td id=z style='padding:0;width:5px'></table>", .{ 300, 0, 5, 1 });
    // The cells after the last column that is kept lie on one another in it.
    try expectEnd(table ++ "<tr>", cell, 5_000, "<td id=z style='padding:0'></table>", .{ 4_095, 0, 1, 1 });
    try expectEnd(table ++ "<tr>", "<td colspan=1000 style='padding:0'>", 100, "<td id=z colspan=1000 style='padding:0'></table>", .{ 0, 0, 0, 0 });
    try expectEnd(table, "<tr><td rowspan=65534 style='padding:0'>", 5_000, "</table>" ++ last, .{ 0, 0, 320, 3 });
}

/// What building a page allocates altogether, which grows with the work.
fn costOf(html: []const u8) !usize {
    var counted: std.testing.FailingAllocator = .init(std.testing.allocator, .{});
    var page = try render.buildPage(counted.allocator(), html, .{ .viewport_width = 320, .viewport_height = 240 });
    defer page.deinit();
    return counted.allocated_bytes;
}

test "cells over many columns cost no more than others" {
    const allocator = std.testing.allocator;
    const wide = "<td colspan=1000>a<td colspan=1000>a<td colspan=1000>a<td colspan=1000>a<td colspan=1000>a";
    const narrow = "<td colspan=1>a   <td colspan=1>a   <td colspan=1>a   <td colspan=1>a   <td colspan=1>a   ";
    for ([_]struct { []const u8, []const u8, usize, usize }{
        .{ "<table><tr>" ++ wide ++ "<tr>" ++ wide, "<table><tr>" ++ narrow ++ "<tr>" ++ narrow, 1_000, 16 << 20 },
        .{ "<table><tr>" ++ wide, "<table><tr>" ++ narrow, 40, 32 << 20 },
    }, [_]bool{ false, true }) |case, is_nested| {
        const wide_part, const narrow_part, const count, const more = case;
        const skip: usize = if (is_nested) 0 else "<table>".len;
        const start = if (is_nested) "" else "<table>";
        const wide_page = try repeated(allocator, start, wide_part[skip..], count, "");
        defer allocator.free(wide_page);
        const narrow_page = try repeated(allocator, start, narrow_part[skip..], count, "");
        defer allocator.free(narrow_page);
        const cost = try costOf(wide_page);
        const usual = try costOf(narrow_page);
        if (cost <= usual + more) continue;
        std.debug.print("{d} bytes instead of {d}\n", .{ cost, usual });
        return error.TestUnexpectedResult;
    }
}

test "boxes go below all floats once looking for a place beside them took too long" {
    const allocator = std.testing.allocator;
    var html: std.ArrayList(u8) = .empty;
    defer html.deinit(allocator);
    try html.appendSlice(allocator, "<!doctype html><body style='margin:0'>");
    // Each of these floats ends at another height, and each block looks beside all of them.
    for (0..4_000) |i| try html.print(allocator, "<i style='float:left;width:0;height:{d}px'></i>", .{i + 1});
    for (0..100) |_| try html.appendSlice(allocator, "<p style='margin:0 0 -4001px;width:400px;height:1px;overflow:hidden'></p>");
    try html.appendSlice(allocator, "<div id=z style='height:3px;overflow:hidden;width:320px'></div>");
    var page = try render.buildPage(allocator, html.items, .{ .viewport_width = 320, .viewport_height = 240 });
    defer page.deinit();
    try std.testing.expectEqual(0, page.tree.float_checks_left);
    try std.testing.expectEqual(4_000, page.tree.nodes.items[page.findLayoutNodeById("z") orelse return error.TestUnexpectedResult].geom.border.y);
}

test "boxes deeper in each other than layout goes are left out" {
    inline for (.{ "block", "inline", "inline-block", "flex", "inline-flex", "grid", "table", "inline-table", "table-row", "table-cell", "contents", "flow-root" }) |display| {
        for ([_][]const u8{ "", "position:absolute;", "float:left;" }) |more| {
            var part_buf: [96]u8 = undefined;
            const part = try std.fmt.bufPrint(&part_buf, "<div style='{s}display:{s}'>", .{ more, display });
            try expectEnd("<div id=z style='height:3px'></div>", part, 220, "x", .{ 0, 0, 320, 3 });
        }
    }
}

test "columns that wrap measure what is in them once" {
    const part = "<div style='display:flex;flex-flow:column wrap;width:max-content;height:100px;padding-left:1px'>";
    try expectEnd("<div id=z style='height:3px'></div>", part, 100, "<div style='width:7px;height:9px'></div>", .{ 0, 0, 320, 3 });
}
