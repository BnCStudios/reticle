const std = @import("std");
const tree = @import("browser_tree.zig");
const Allocator = std.mem.Allocator;
const html_ns = "http://www.w3.org/1999/xhtml";

pub const Mode = enum { inner, outer };
pub const Attribute = struct {
    name: []const u8,
    local_name: []const u8,
    namespace: ?[]const u8 = null,
    value: []const u8,
};
pub const Row = struct {
    kind: tree.DiagnosticKind,
    parent: ?u16 = null,
    value: []const u8,
    namespace: ?[]const u8 = null,
    attributes: []const Attribute = &.{},
    processing_target: ?[]const u8 = null,
};
pub const Options = struct {
    mode: Mode = .inner,
    root: ?u16 = null,
    context: ?tree.FragmentContext = null,
    scripting: tree.ParserScripting = .disabled,
    output_limit: usize = 16 * 1024 * 1024,
    depth_limit: usize = 128,
    node_limit: usize = 4096,
};

pub fn fromDiagnostic(a: Allocator, nodes: []const tree.DiagnosticRow) ![]Row {
    const rows = try a.alloc(Row, nodes.len);
    for (nodes, rows) |n, *r| {
        const attrs = try a.alloc(Attribute, n.attributes.len);
        for (n.attributes, attrs) |v, *w| w.* = .{
            .name = v.name,
            .local_name = v.local_name,
            .namespace = v.namespace,
            .value = v.value,
        };
        r.* = .{ .kind = n.kind, .parent = n.parent, .value = n.value, .namespace = n.namespace, .attributes = attrs, .processing_target = n.processing_target };
    }
    return rows;
}

pub fn serialize(a: Allocator, rows: []const Row, options: Options) ![]u8 {
    if ((options.mode == .outer and options.root == null) or
        (options.root != null and options.context != null)) return error.InvalidSerializationRoot;
    if (rows.len > options.node_limit or rows.len > @as(usize, std.math.maxInt(u16)) + 1) return error.NodeLimit;
    var out: Output = .{ .a = a, .limit = options.output_limit, .options = options };
    errdefer out.bytes.deinit(a);
    // End positions permit a single traversal with constant-time subtree skips.
    const ends = try a.alloc(usize, rows.len);
    defer a.free(ends);
    try indexSubtrees(a, rows, ends, options.depth_limit);
    if (options.root) |root| {
        if (root >= rows.len or rows[root].kind != .element) return error.InvalidSerializationRoot;
        if (options.mode == .outer) {
            _ = try out.node(rows, ends, root, false);
        } else if (!isVoid(rows[root])) {
            try out.children(rows, ends, root + @as(usize, 1), ends[root], rawText(rows[root], options.scripting));
        }
    } else {
        const raw = if (options.context) |context|
            context.namespace == .html and rawName(context.local_name, options.scripting)
        else
            false;
        try out.children(rows, ends, 0, rows.len, raw);
    }
    return out.bytes.toOwnedSlice(a);
}

fn indexSubtrees(a: Allocator, rows: []const Row, ends: []usize, max_depth: usize) !void {
    const stack = try a.alloc(u16, @min(rows.len, max_depth));
    defer a.free(stack);
    var depth: usize = 0;
    for (rows, 0..) |row, i| {
        while (depth != 0 and row.parent != stack[depth - 1]) {
            depth -= 1;
            ends[stack[depth]] = i;
        }
        if (row.parent != null and depth == 0) return error.InvalidSerializationTree;
        if (row.kind == .element) {
            if (depth == stack.len) return error.DepthLimit;
            stack[depth] = @intCast(i);
            depth += 1;
        } else {
            if (row.attributes.len != 0 or row.namespace != null) return error.InvalidSerializationTree;
            ends[i] = i + 1;
        }
    }
    while (depth != 0) {
        depth -= 1;
        ends[stack[depth]] = rows.len;
    }
}

const Output = struct {
    a: Allocator,
    bytes: std.ArrayList(u8) = .empty,
    limit: usize,
    options: Options,

    fn add(self: *Output, slice: []const u8) !void {
        if (slice.len > self.limit - self.bytes.items.len) return error.SerializationLimit;
        try self.bytes.appendSlice(self.a, slice);
    }

    fn escaped(self: *Output, s: []const u8, attribute: bool) !void {
        var i: usize = 0;
        var previous: usize = 0;
        while (i < s.len) {
            var consumed: usize = 1;
            const replacement: ?[]const u8 = switch (s[i]) {
                '&' => "&amp;",
                '<' => "&lt;",
                '>' => "&gt;",
                '"' => if (attribute) "&quot;" else null,
                0xc2 => if (i + 1 < s.len and s[i + 1] == 0xa0) escaped_nbsp: {
                    consumed = 2;
                    break :escaped_nbsp "&nbsp;";
                } else null,
                else => null,
            };
            if (replacement) |r| {
                try self.add(s[previous..i]);
                try self.add(r);
                previous = i + consumed;
            }
            i += consumed;
        }
        try self.add(s[previous..]);
    }

    fn attributeName(self: *Output, attr: Attribute) !void {
        const ns = attr.namespace orelse return self.add(attr.name);
        if (same(ns, "http://www.w3.org/XML/1998/namespace")) {
            try self.add("xml:");
        } else if (same(ns, "http://www.w3.org/2000/xmlns/")) {
            if (!same(attr.local_name, "xmlns")) try self.add("xmlns:");
        } else if (same(ns, "http://www.w3.org/1999/xlink")) {
            try self.add("xlink:");
        } else {
            return self.add(attr.name);
        }
        try self.add(attr.local_name);
    }

    fn children(self: *Output, rows: []const Row, ends: []const usize, start: usize, end: usize, raw: bool) error{ OutOfMemory, SerializationLimit, InvalidSerializationTree }!void {
        var p = start;
        while (p < end) p = try self.node(rows, ends, p, raw);
    }

    fn node(self: *Output, rows: []const Row, ends: []const usize, p: usize, raw: bool) !usize {
        const r = rows[p];
        switch (r.kind) {
            .text => if (raw) try self.add(r.value) else try self.escaped(r.value, false),
            .comment => {
                try self.add("<!--");
                try self.add(r.value);
                try self.add("-->");
            },
            .processing_instruction => {
                const target = r.processing_target orelse return error.InvalidSerializationTree;
                try self.add("<?");
                try self.add(target);
                try self.add(" ");
                try self.add(r.value);
                try self.add("?>");
            },
            .element => {
                try self.add("<");
                try self.add(r.value);
                for (r.attributes) |attr| {
                    try self.add(" ");
                    try self.attributeName(attr);
                    try self.add("=\"");
                    try self.escaped(attr.value, true);
                    try self.add("\"");
                }
                try self.add(">");
                if (!isVoid(r)) {
                    try self.children(rows, ends, p + 1, ends[p], rawText(r, self.options.scripting));
                    try self.add("</");
                    try self.add(r.value);
                    try self.add(">");
                }
            },
        }
        return ends[p];
    }
};

fn same(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
fn one(name: []const u8, names: []const []const u8) bool {
    for (names) |candidate| if (same(name, candidate)) return true;
    return false;
}
fn isHtml(r: Row) bool {
    return same(r.namespace orelse return false, html_ns);
}
fn isVoid(r: Row) bool {
    // Serialization intentionally retains historical void elements, even
    // some that authors can no longer use in conforming HTML documents.
    return isHtml(r) and one(r.value, &.{ "area", "base", "basefont", "bgsound", "br", "col", "embed", "frame", "hr", "img", "input", "keygen", "link", "meta", "param", "source", "track", "wbr" });
}
fn rawName(name: []const u8, scripting: tree.ParserScripting) bool {
    return one(name, &.{ "style", "script", "xmp", "iframe", "noembed", "noframes", "plaintext" }) or
        (scripting == .enabled and same(name, "noscript"));
}
fn rawText(r: Row, scripting: tree.ParserScripting) bool {
    return isHtml(r) and rawName(r.value, scripting);
}

test "HTML fragment serialization is not a sanitizer or source echo" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const doc = try tree.observeDocument(a, "<div id=test><template><br><b x='&amp;&nbsp;<>'>é</b></template><!-- comment --></div>", .{});
    const rows = try fromDiagnostic(a, doc.rows);
    try std.testing.expectEqualStrings("<template><br><b x=\"&amp;&nbsp;&lt;&gt;\">é</b></template><!-- comment -->", try serialize(a, rows, .{ .root = 3 }));
    try std.testing.expectError(error.SerializationLimit, serialize(a, rows, .{ .root = 3, .output_limit = 4 }));
    try std.testing.expectError(error.InvalidSerializationTree, serialize(a, &.{.{ .kind = .text, .value = "x", .parent = 40 }}, .{}));
}
