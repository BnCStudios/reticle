//! Fresh static file-pseudo ownership from actual HTML parsing, not
//! substring guesses, document-size relaxation, or an input attribute
//! picked from a projected renderer snapshot.
const std = @import("std");
const html = @import("browser_tree");
const html_ns = "http://www.w3.org/1999/xhtml";
pub const Mutation = enum { unknown, none_for_this_frame, possible };
pub const Census = struct {
    bytes_sha256: [32]u8,
    generation: u32,
    html_inputs: u16,
    file_inputs: u16,
    radio_inputs: u16,
    search_inputs: u16,
    observed_native_input_owners: ?u16 = null,
};

fn names(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
fn htmlEl(row: html.DomRow) bool {
    return row.kind == .element and names(row.namespace orelse "", html_ns);
}
fn isInertTemplateContents(rows: []const html.DomRow, subject: usize) !bool {
    var n: usize = subject;
    while (rows[n].parent) |p| {
        if (p >= n) return error.UnprovedFileControlInventory;
        n = p;
        const row = rows[n];
        if (htmlEl(row) and names(row.value, "template")) return true;
    }
    return false;
}

pub fn observe(allocator: std.mem.Allocator, source: []const u8, generation: u32, mutation: Mutation) !Census {
    return observeKinds(void, allocator, source, generation, mutation);
}
/// This narrow owner observes only file membership; never grants any
/// of the renderer's native input-role inventory or activation.
pub fn observeNoFile(allocator: std.mem.Allocator, source: []const u8, generation: u32, mutation: Mutation) !Census {
    const measured = try observe(allocator, source, generation, mutation);
    if (measured.file_inputs != 0) return error.ActiveFileControl;
    return measured;
}

pub fn observeKinds(comptime Roles: type, allocator: std.mem.Allocator, source: []const u8, generation: u32, mutation: Mutation) !Census {
    if (mutation != .none_for_this_frame or generation == 0) return error.UnprovedFileControlInventory;
    var storage: std.heap.ArenaAllocator = .init(allocator);
    defer storage.deinit();
    // Use the parser's existing bounded source/node/depth policy. Its real
    // tokenizer decides namespaces, template body ownership, replacement
    // of NUL in data and first duplicate attributes. No raw size shortcut.
    const rows = try html.parseDomIncludingTemplateContents(storage.allocator(), source, .{});
    var found: Census = .{ .bytes_sha256 = undefined, .generation = generation, .html_inputs = 0, .file_inputs = 0, .radio_inputs = 0, .search_inputs = 0, .observed_native_input_owners = if (Roles == void) null else 0 };
    for (rows, 0..) |row, i| {
        if (row.parent) |p| if (p >= i) return error.UnprovedFileControlInventory;
        if (!htmlEl(row)) continue;
        if (names(row.value, "template")) for (row.attributes) |attr| {
            if (attr.namespace == null and (names(attr.name, "shadowrootmode") or names(attr.name, "shadowroot")))
                return error.UnprovedFileControlInventory;
        };
        if (!names(row.value, "input") or try isInertTemplateContents(rows, i)) continue;
        found.html_inputs += 1;
        for (row.attributes) |attr| {
            if (attr.namespace != null or !names(attr.name, "type")) continue;
            // Chromium recognizes an exact ASCII-insensitive enumerated
            // token from the parser: whitespace/unknown values become text.
            if (std.ascii.eqlIgnoreCase(attr.value, "file")) found.file_inputs += 1;
            if (std.ascii.eqlIgnoreCase(attr.value, "radio")) found.radio_inputs += 1;
            if (std.ascii.eqlIgnoreCase(attr.value, "search")) found.search_inputs += 1;
            if (Roles != void) found.observed_native_input_owners.? |= Roles.fromEffectiveType(attr.value);
            break;
        }
    }
    std.crypto.hash.sha2.Sha256.hash(source, &found.bytes_sha256, .{});
    return found;
}
test "live, numeric-escaped and HTML integration point file controls are counted; synthetic-looking script data is inert" {
    const a = std.testing.allocator;
    const source = "<!doctype html><script>var stale = '<input type=file>';</script><template><input type=file></template>" ++
        "<svg><input type=file/></svg><svg><foreignObject><input type='f&#105;le'></foreignObject></svg>" ++
        "<input type=radio type=file><input type=FILE type=radio><input type=' file '>";
    const seen = try observe(a, source, 8, .none_for_this_frame);
    // SVG input impostor is not an HTML input; foreignObject restores HTML.
    try std.testing.expectEqual(@as(u16, 4), seen.html_inputs);
    try std.testing.expectEqual(@as(u16, 2), seen.file_inputs);
    try std.testing.expectError(error.UnprovedFileControlInventory, observe(a, source, 8, .possible));
    try std.testing.expectError(error.UnprovedFileControlInventory, observe(a, source, 8, .unknown));
    try std.testing.expectError(error.UnprovedFileControlInventory, observe(a, source, 0, .none_for_this_frame));
    try std.testing.expectError(error.UnprovedFileControlInventory, observe(a, "<div><template shadowrootmode=open><input type=file></template></div>", 8, .none_for_this_frame));
}

test "no-file owner uses connected native type semantics and refuses a live or mutable artifact" {
    const a = std.testing.allocator;
    const source = "<!doctype html><input><input type=' file '><input type=bad><input type=text type=file>" ++
        "<template><input type=file></template><script>var text='<input type=file>';</script>";
    const dormant = try observeNoFile(a, source, 9, .none_for_this_frame);
    try std.testing.expectEqual(@as(u16, 4), dormant.html_inputs);
    try std.testing.expectEqual(@as(u16, 0), dormant.file_inputs);
    try std.testing.expectEqual(@as(?u16, null), dormant.observed_native_input_owners);
    try std.testing.expectEqual(@as(u32, 9), dormant.generation);
    for ([_][]const u8{
        "<input type=file>",
        "<input type=FILE type=text>",
        "<input type='f&#105;le'>",
        "<input type=file hidden>",
        "<svg><foreignObject><input type=file></foreignObject></svg>",
    }) |live| try std.testing.expectError(error.ActiveFileControl, observeNoFile(a, live, 9, .none_for_this_frame));
    try std.testing.expectError(error.UnprovedFileControlInventory, observeNoFile(a, source, 9, .possible));
    try std.testing.expectError(error.UnprovedFileControlInventory, observeNoFile(a, source, 9, .unknown));
    try std.testing.expectError(error.UnprovedFileControlInventory, observeNoFile(a, source, 0, .none_for_this_frame));
    try std.testing.expectError(error.UnprovedFileControlInventory, observeNoFile(a, "<div><template shadowrootmode=open><input type=file></template></div>", 9, .none_for_this_frame));
}

test "connected stock search census is independent of file and radio roles" {
    const a = std.testing.allocator;
    const source = "<!doctype html><input><input type=' search '><input type=text type=search>" ++
        "<template><input type=search></template><svg><input type=search/></svg>" ++
        "<script>var hint = '<input type=search>';</script><input type=radio><input type=file>";
    const quiet = try observe(a, source, 6, .none_for_this_frame);
    try std.testing.expectEqual(@as(u16, 5), quiet.html_inputs);
    try std.testing.expectEqual(@as(u16, 0), quiet.search_inputs);
    try std.testing.expectEqual(@as(u16, 1), quiet.file_inputs);
    try std.testing.expectEqual(@as(u16, 1), quiet.radio_inputs);
    try std.testing.expectEqual(@as(?u16, null), quiet.observed_native_input_owners);
    for ([_][]const u8{
        "<input type=search>",
        "<input type=SeArCh type=text>",
        "<input type='s&#101;arch'>",
        "<input type=search hidden>",
        "<svg><foreignObject><input type=search></foreignObject></svg>",
    }) |active| {
        const shown = try observe(a, active, 6, .none_for_this_frame);
        try std.testing.expectEqual(@as(u16, 1), shown.search_inputs);
    }
    try std.testing.expectError(error.UnprovedFileControlInventory, observe(a, source, 6, .possible));
    try std.testing.expectError(error.UnprovedFileControlInventory, observe(a, source, 6, .unknown));
    try std.testing.expectError(error.UnprovedFileControlInventory, observe(a, source, 0, .none_for_this_frame));
    try std.testing.expectError(error.UnprovedFileControlInventory, observe(a, "<div><template shadowrootmode=closed><input type=search></template></div>", 6, .none_for_this_frame));
}
