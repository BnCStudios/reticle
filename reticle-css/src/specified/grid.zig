//! The shorthands of grid lines and grid templates.

const std = @import("std");
const component = @import("component.zig");
const grammars = @import("grammars.zig");
const properties = @import("../properties/grid.zig");
const syntax = @import("syntax.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Component = component.Component;
const eql = std.mem.eql;

fn slashIn(items: []const Component) usize {
    for (items, 0..) |item, i| if (item.kind == .slash) return i;
    return items.len;
}

/// Lines between slashes. A missing one is the name of the line that it mirrors, or `auto`.
pub fn takeLines(a: Allocator, items: []const Component, values: []?[]const u8) Error!bool {
    const line = grammars.of("grid-row-start");
    var rest = items;
    var count: usize = 0;
    while (true) {
        if (count == values.len) return false;
        const slash = slashIn(rest);
        values[count] = try syntax.match(a, line, rest[0..slash]) orelse return false;
        count += 1;
        if (slash == rest.len) break;
        rest = rest[slash + 1 ..];
    }
    for (values[count..], count..) |*value, i| {
        const mirrored = values[if (i >= 2) i - 2 else 0].?;
        value.* = if (properties.isLineName(mirrored)) mirrored else "auto";
    }
    return true;
}

pub fn linesText(a: Allocator, values: []const []const u8) Error![]const u8 {
    var len = values.len;
    while (len > 1) : (len -= 1) {
        const mirrored = values[if (len > 2) len - 3 else 0];
        if (!eql(u8, values[len - 1], if (properties.isLineName(mirrored)) mirrored else "auto")) break;
    }
    return std.mem.join(a, " / ", values[0..len]);
}

const names = syntax.parse("'[' <line-name>+ ']'");
const track_size = syntax.parse("<length-percentage [0,]> | <flex [0,]> | min-content | max-content | auto | minmax( [ <length-percentage [0,]> | min-content | max-content | auto ] , " ++
    "[ <length-percentage [0,]> | <flex [0,]> | min-content | max-content | auto ] ) | fit-content( <length-percentage [0,]> )");

/// The rows, columns and areas of `grid-template`.
pub fn takeTemplate(a: Allocator, items: []const Component, values: *[3]?[]const u8) Error!bool {
    values[2] = "none";
    if (items.len == 1 and items[0].is("none")) {
        values[0] = "none";
        values[1] = "none";
        return true;
    }
    const slash = slashIn(items);
    const before = items[0..slash];
    values[1] = "none";
    if (slash < items.len) values[1] = try syntax.match(a, grammars.of("grid-template-columns"), items[slash + 1 ..]) orelse return false;
    for (before) |item| {
        if (item.kind == .string) break;
    } else {
        if (slash == items.len) return false;
        values[0] = try syntax.match(a, grammars.of("grid-template-rows"), before) orelse return false;
        return true;
    }
    // The columns next to areas are a plain list.
    for (items[@min(slash + 1, items.len)..]) |item| if (item.isFunction("repeat") or item.is("subgrid") or item.is("none")) return false;

    var areas: std.ArrayList(Component) = .empty;
    var sizes: syntax.Text = .empty;
    var open_names: syntax.Text = .empty;
    var i: usize = 0;
    while (i < before.len) {
        while (i < before.len and before[i].kind == .brackets) : (i += 1) {
            const text = try syntax.match(a, names, before[i .. i + 1]) orelse return false;
            if (text.len > 2) try syntax.append(a, &open_names, text[1 .. text.len - 1]);
        }
        if (open_names.items.len > 0) {
            try syntax.append(a, &sizes, try std.fmt.allocPrint(a, "[{s}]", .{open_names.items}));
            open_names = .empty;
        }
        if (i == before.len) break;
        if (before[i].kind != .string) return false;
        try areas.append(a, before[i]);
        i += 1;
        const size = if (i < before.len) try syntax.match(a, track_size, before[i .. i + 1]) else null;
        if (size != null) i += 1;
        try syntax.append(a, &sizes, size orelse "auto");
    }
    values[0] = sizes.items;
    values[2] = try syntax.match(a, grammars.of("grid-template-areas"), areas.items) orelse return false;
    return true;
}

pub fn templateText(a: Allocator, v: *const [3][]const u8) Error!?[]const u8 {
    if (eql(u8, v[2], "none")) {
        if (eql(u8, v[0], "none") and eql(u8, v[1], "none")) return "none";
        return try std.mem.join(a, " / ", v[0..2]);
    }
    const areas = try component.parse(a, v[2]) orelse return null;
    const sizes = try component.parse(a, v[0]) orelse return null;
    if (std.mem.startsWith(u8, v[1], "subgrid") or std.mem.find(u8, v[1], "repeat(") != null) return null;
    var out: syntax.Text = .empty;
    var i: usize = 0;
    for (areas) |area| {
        if (i < sizes.len and sizes[i].kind == .brackets) {
            try syntax.append(a, &out, sizes[i].source);
            i += 1;
        }
        try syntax.append(a, &out, area.source);
        if (i == sizes.len or sizes[i].is("none") or sizes[i].is("subgrid") or sizes[i].isFunction("repeat") or sizes[i].kind == .brackets) return null;
        if (!sizes[i].is("auto")) try syntax.append(a, &out, sizes[i].source);
        i += 1;
    }
    if (i < sizes.len and sizes[i].kind == .brackets) {
        try syntax.append(a, &out, sizes[i].source);
        i += 1;
    }
    if (i < sizes.len) return null;
    if (!eql(u8, v[1], "none")) try syntax.append(a, &out, try std.fmt.allocPrint(a, "/ {s}", .{v[1]}));
    return out.items;
}

/// `values`: the template's rows, columns and areas, the automatic flow, columns and rows.
pub fn takeGrid(a: Allocator, items: []const Component, values: *[6]?[]const u8) Error!bool {
    values[3] = "row";
    values[4] = "auto";
    values[5] = "auto";
    const slash = slashIn(items);
    const flows = [2]bool{ hasFlow(items[0..slash]), slash < items.len and hasFlow(items[slash + 1 ..]) };
    if (!flows[0] and !flows[1]) return takeTemplate(a, items, values[0..3]);
    if (slash == items.len or (flows[0] and flows[1])) return false;
    // The side with `auto-flow` gives the automatic tracks and the other one the template.
    const by_column = flows[1];
    const flow = if (by_column) items[slash + 1 ..] else items[0..slash];
    const explicit = if (by_column) items[0..slash] else items[slash + 1 ..];
    values[0] = "none";
    values[1] = "none";
    values[2] = "none";
    values[if (by_column) 0 else 1] = try syntax.match(a, grammars.of("grid-template-rows"), explicit) orelse return false;
    var at: usize = 0;
    var dense = false;
    while (at < flow.len and at < 2) : (at += 1) {
        if (flow[at].is("dense")) dense = true else if (!flow[at].is("auto-flow")) break;
    }
    if (at == 2 and !dense) return false;
    values[3] = if (by_column) (if (dense) "column dense" else "column") else if (dense) "dense" else "row";
    if (at < flow.len) values[if (by_column) 4 else 5] = try syntax.match(a, grammars.of("grid-auto-rows"), flow[at..]) orelse return false;
    return true;
}

fn hasFlow(items: []const Component) bool {
    for (items) |item| if (item.is("auto-flow")) return true;
    return false;
}

pub fn gridText(a: Allocator, v: *const [6][]const u8) Error!?[]const u8 {
    if (eql(u8, v[3], "row") and eql(u8, v[4], "auto") and eql(u8, v[5], "auto")) return templateText(a, v[0..3]);
    if (!eql(u8, v[2], "none")) return null;
    const by_column = std.mem.startsWith(u8, v[3], "column");
    const template, const other, const tracks, const unused = if (by_column) .{ v[0], v[1], v[4], v[5] } else .{ v[1], v[0], v[5], v[4] };
    if (!eql(u8, other, "none") or !eql(u8, unused, "auto")) return null;
    var flow: syntax.Text = .empty;
    try syntax.append(a, &flow, "auto-flow");
    if (std.mem.endsWith(u8, v[3], "dense")) try syntax.append(a, &flow, "dense");
    if (!eql(u8, tracks, "auto")) try syntax.append(a, &flow, tracks);
    return try std.mem.join(a, " / ", if (by_column) &.{ template, flow.items } else &.{ flow.items, template });
}
