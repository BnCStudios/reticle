//! Real HTML label/input and decorative SVG owner checks. No CSS rules or
//! DOM indices come from the comparator. Layout and paint are distinct.
const std = @import("std");

pub const Attr = struct { name: []const u8, value: []const u8 };
pub const Node = struct {
    parent: ?u16 = null,
    element: bool = false,
    value: []const u8 = "",
    attrs: []const Attr = &.{},
};
pub const Reader = struct {
    state: *const anyopaque,
    view: *const fn (*const anyopaque, u16) Node,
    len: usize,
    pub fn node(r: Reader, source: u16) !Node {
        if (source >= r.len) return error.UnprovedContainedSearchSource;
        return r.view(r.state, source);
    }
};
pub const Error = error{UnprovedContainedSearchSource};
pub const Owned = struct {
    form: u16,
    label: u16,
    label_text: u16,
    holder: u16,
    icon: u16,
    svg: u16,
    svg_path: u16,
    input: u16,
    section: u16,
    name: []const u8,
    placeholder: []const u8,
};
const guard = error.UnprovedContainedSearchSource;
fn equal(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
fn attribute(n: anytype, k: []const u8) Error!?[]const u8 {
    var result: ?[]const u8 = null;
    for (n.attrs) |attr| {
        if (!equal(attr.name, k)) continue;
        if (result != null) return guard;
        result = attr.value;
    }
    return result;
}
fn direct(r: anytype, parent: u16, comptime tags: []const []const u8) Error![tags.len]u16 {
    var output: [tags.len]u16 = undefined;
    var i = @as(usize, parent) + 1;
    var count: usize = 0;
    while (i < r.len) : (i += 1) {
        const n = try r.node(@intCast(i));
        if (n.parent == null or n.parent.? < parent) break;
        if (n.parent != parent) continue;
        if (comptime tags.len == 0) return guard;
        if (count == tags.len or n.element != (tags[count].len != 0) or
            (n.element and !equal(n.value, tags[count]))) return guard;
        output[count] = @intCast(i);
        count += 1;
    }
    if (count != tags.len) return guard;
    return output;
}
fn noExtraAttrs(n: anytype, allowed: []const []const u8) bool {
    for (n.attrs) |attr| {
        const present = for (allowed) |expected| {
            if (equal(attr.name, expected)) break true;
        } else false;
        if (!present) return false;
    }
    return true;
}
fn text(v: []const u8) bool {
    if (v.len == 0 or v.len > 64 or v[0] == ' ' or v[v.len - 1] == ' ') return false;
    for (v) |c| if (!std.ascii.isAlphanumeric(c) and c != ' ') return false;
    return true;
}

pub fn bind(r: anytype, parent: u16, form: u16, section: u16) Error!Owned {
    if (r.len > std.math.maxInt(u16) or !std.meta.eql(try direct(r, parent, &.{ "form", "section" }), [2]u16{ form, section })) return guard;
    const form_attrs = try r.node(form);
    if (!noExtraAttrs(form_attrs, &.{ "class", "data-hover" })) return guard;
    const children = try direct(r, form, &.{ "label", "div" });
    const label = try r.node(children[0]);
    if (!noExtraAttrs(label, &.{ "class", "for" })) return guard;
    const label_leaf = (try direct(r, children[0], &.{""}))[0];
    const name = (try r.node(label_leaf)).value;
    const form_tree = try direct(r, children[1], &.{ "div", "input" });
    const input = try r.node(form_tree[1]);
    if (!noExtraAttrs(input, &.{ "class", "placeholder", "value", "type", "id" }) or
        !equal((try attribute(input, "type")) orelse return guard, "text") or
        ((try attribute(input, "value")) orelse return guard).len != 0) return guard;
    const id = (try attribute(input, "id")) orelse return guard;
    const label_target = (try attribute(label, "for")) orelse return guard;
    const placeholder = (try attribute(input, "placeholder")) orelse return guard;
    if (id.len == 0 or id.len > 48 or !std.mem.eql(u8, label_target, id) or !text(name) or !text(placeholder)) return guard;
    for (id) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-' and c != ':') return guard;
    for (0..r.len) |source| {
        if (source == form_tree[1]) continue;
        const matched = (try attribute(try r.node(@intCast(source)), "id")) orelse continue;
        if (std.mem.eql(u8, matched, id)) return guard;
    }
    const svg = (try direct(r, form_tree[0], &.{"svg"}))[0];
    const svg_path = (try direct(r, svg, &.{"path"}))[0];
    _ = try direct(r, svg_path, &.{});
    _ = try direct(r, form_tree[1], &.{});
    return .{
        .form = form,
        .label = children[0],
        .label_text = label_leaf,
        .holder = children[1],
        .icon = form_tree[0],
        .svg = svg,
        .svg_path = svg_path,
        .input = form_tree[1],
        .section = section,
        .name = name,
        .placeholder = placeholder,
    };
}

fn fixtureView(ptr: *const anyopaque, at: u16) Node {
    const rows: *const [11]Node = @ptrCast(@alignCast(ptr));
    return rows[at];
}
const fixture = [11]Node{
    .{ .element = true, .value = "div" },
    .{ .parent = 0, .element = true, .value = "form" },
    .{ .parent = 1, .element = true, .value = "label", .attrs = &.{.{ .name = "for", .value = ":x:" }} },
    .{ .parent = 2, .value = "Search" },
    .{ .parent = 1, .element = true, .value = "div" },
    .{ .parent = 4, .element = true, .value = "div" },
    .{ .parent = 5, .element = true, .value = "svg" },
    .{ .parent = 6, .element = true, .value = "path" },
    .{ .parent = 4, .element = true, .value = "input", .attrs = &.{
        .{ .name = "id", .value = ":x:" },
        .{ .name = "type", .value = "text" },
        .{ .name = "value", .value = "" },
        .{ .name = "placeholder", .value = "Find a video" },
    } },
    .{ .parent = 0, .element = true, .value = "section" },
    .{ .parent = 9, .element = true, .value = "div" },
};
test "preserve real name, placeholder and vector source independently" {
    const owned = try bind(Reader{ .state = &fixture, .view = fixtureView, .len = fixture.len }, 0, 1, 9);
    try std.testing.expectEqualStrings("Search", owned.name);
    try std.testing.expectEqualStrings("Find a video", owned.placeholder);
    try std.testing.expectEqual(@as(u16, 7), owned.svg_path);
}
test "a duplicate id or wrong explicit input type cannot receive the label" {
    var doc = fixture;
    const r: Reader = .{ .state = &doc, .view = fixtureView, .len = doc.len };
    doc[10].attrs = &.{.{ .name = "id", .value = ":x:" }};
    try std.testing.expectError(guard, bind(r, 0, 1, 9));
    doc = fixture;
    doc[8].attrs = &.{
        .{ .name = "id", .value = ":x:" },
        .{ .name = "type", .value = "password" },
        .{ .name = "value", .value = "" },
        .{ .name = "placeholder", .value = "Find a video" },
    };
    try std.testing.expectError(guard, bind(r, 0, 1, 9));
}
