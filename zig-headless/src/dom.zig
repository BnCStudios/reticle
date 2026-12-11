const std = @import("std");

pub const document_byte_limit = 1024 * 1024;

pub const Limits = struct {
    bytes: usize = document_byte_limit,
    nodes: u16 = 16 * 1024,
    depth: u16 = 128,
};

pub const Kind = enum { element, text };
pub const Node = struct {
    kind: Kind,
    parent: ?u16,
    // Borrowed from input; element names retain source case and text retains entities.
    value: []const u8,
};

pub const Document = struct {
    nodes: []Node,

    pub fn assertInvariants(doc: Document) void {
        for (doc.nodes, 0..) |node, i| {
            std.debug.assert(node.value.len != 0);
            if (node.parent) |parent| {
                std.debug.assert(parent < i);
                std.debug.assert(doc.nodes[parent].kind == .element);
            }
        }
    }

    pub fn deinit(doc: Document, allocator: std.mem.Allocator) void {
        allocator.free(doc.nodes);
    }
};

pub const Error = std.mem.Allocator.Error || error{
    InputTooLarge,
    InvalidUtf8,
    NulInInput,
    NodeLimit,
    DepthLimit,
    UnterminatedMarkup,
    UnsupportedEndTag,
    UnclosedElement,
};

const standards_space = " \t\r\n\x0c";
const explicit_html_doctype = "<!doctype html>";

/// Exact standards doctype, either at the previous ordinary prefix or
/// behind one bounded, closed, inert leading HTML bogus comment in
/// XML-declaration form. No document mode, foreign markup, or XML parsing
/// authority comes from the declaration.
pub fn hasExplicitStandardsDoctype(source: []const u8) bool {
    const start = std.mem.trimStart(u8, source, standards_space);
    return std.ascii.startsWithIgnoreCase(start, explicit_html_doctype) or xmlBomlessPreambleEnd(source) != null;
}

fn xmlBomlessPreambleEnd(source: []const u8) ?usize {
    const limit = @min(source.len, 1024);
    const prefix = source[0..limit];
    if (prefix.len < 7 or !std.mem.startsWith(u8, prefix, "<?xml") or
        std.mem.indexOfScalar(u8, standards_space, prefix[5]) == null) return null;
    const terminator = std.mem.indexOfScalarPos(u8, prefix, 6, '>') orelse return null;
    // HTML tokenizer closes a bogus comment at the first >, even inside
    // quotes. Never leap past a different terminator or past input.
    if (prefix[terminator - 1] != '?' or std.mem.indexOfScalar(u8, prefix[6 .. terminator - 1], '<') != null)
        return null;
    const end = terminator + 1;
    var rest = std.mem.trimStart(u8, prefix[end..], standards_space);
    while (std.mem.startsWith(u8, rest, "<!--")) {
        const close = std.mem.indexOf(u8, rest[4..], "-->") orelse return null;
        const comment = rest[4..][0..close];
        if (std.mem.indexOf(u8, comment, "<!--") != null or std.mem.indexOf(u8, comment, "--!>") != null or
            std.mem.startsWith(u8, comment, ">") or std.mem.startsWith(u8, comment, "->"))
            return null;
        rest = std.mem.trimStart(u8, rest[4 + close + 3 ..], standards_space);
    }
    return if (std.ascii.startsWithIgnoreCase(rest, explicit_html_doctype)) end else null;
}

pub fn parse(allocator: std.mem.Allocator, source: []const u8, limits: Limits) Error!Document {
    if (source.len > limits.bytes) return error.InputTooLarge;
    if (!std.unicode.utf8ValidateSlice(source)) return error.InvalidUtf8;
    if (std.mem.indexOfScalar(u8, source, 0) != null) return error.NulInInput;
    var nodes: std.ArrayList(Node) = .empty;
    errdefer nodes.deinit(allocator);
    const Open = struct { index: u16, svg_children: bool };
    var stack: std.ArrayList(Open) = .empty;
    defer stack.deinit(allocator);
    var i: usize = xmlBomlessPreambleEnd(source) orelse 0;
    while (i < source.len) {
        const open = if (stack.items.len == 0) null else stack.items[stack.items.len - 1];
        const parent = if (open) |item| item.index else null;
        if (source[i] == '<') {
            if (std.mem.startsWith(u8, source[i..], "<!--")) {
                i += 4 + (std.mem.indexOf(u8, source[i + 4 ..], "-->") orelse return error.UnterminatedMarkup) + 3;
                continue;
            }
            if (source.len - i >= 9 and eq(source[i .. i + 9], "<!doctype")) {
                i = (try tagEnd(source, i + 9)) + 1;
                continue;
            }
            const is_close = i + 1 < source.len and source[i + 1] == '/';
            const name_begin = i + 1 + @as(usize, @intFromBool(is_close));
            if (name_begin < source.len and std.ascii.isAlphabetic(source[name_begin])) {
                var name_end = name_begin + 1;
                while (name_end < source.len and isNameByte(source[name_end])) : (name_end += 1) {}
                const name = source[name_begin..name_end];
                const end = try tagEnd(source, name_end);
                i = end + 1;
                if (is_close) {
                    if (!eq(trim(source[name_end..end]), "")) return error.UnsupportedEndTag;
                    const p = parent orelse return error.UnsupportedEndTag;
                    if (!eq(nodes.items[p].value, name)) return error.UnsupportedEndTag;
                    _ = stack.pop();
                } else {
                    const child = try append(allocator, &nodes, limits.nodes, .{
                        .kind = .element,
                        .parent = parent,
                        .value = name,
                    });
                    const svg = (if (open) |item| item.svg_children else false) or eq(name, "svg");
                    if (if (svg) foreignSelfCloses(source[name_end..end]) else isVoid(name)) continue;
                    if (stack.items.len >= limits.depth) return error.DepthLimit;
                    if (!svg and (eq(name, "script") or eq(name, "style") or eq(name, "textarea") or eq(name, "title"))) {
                        const raw_end, const after_end = try rawClose(source, i, name);
                        if (!eq(name, "script") and !eq(name, "style") and raw_end > i) {
                            _ = try append(allocator, &nodes, limits.nodes, .{ .kind = .text, .parent = child, .value = source[i..raw_end] });
                        }
                        i = after_end;
                    } else {
                        try stack.append(allocator, .{
                            .index = child,
                            .svg_children = svg and !eq(name, "foreignObject") and !eq(name, "desc") and !eq(name, "title"),
                        });
                    }
                }
                continue;
            }
        }
        const begin = i;
        i += 1;
        while (i < source.len and source[i] != '<') : (i += 1) {}
        _ = try append(allocator, &nodes, limits.nodes, .{ .kind = .text, .parent = parent, .value = source[begin..i] });
    }
    if (stack.items.len != 0) return error.UnclosedElement;
    return .{ .nodes = try nodes.toOwnedSlice(allocator) };
}

fn append(allocator: std.mem.Allocator, nodes: *std.ArrayList(Node), max: u16, node: Node) Error!u16 {
    if (nodes.items.len >= max) return error.NodeLimit;
    const index: u16 = @intCast(nodes.items.len);
    try nodes.append(allocator, node);
    return index;
}

pub fn trim(bytes: []const u8) []const u8 {
    return std.mem.trim(u8, bytes, " \t\r\n\x0c");
}

pub fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

fn isNameByte(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '-' or c == ':' or c == '_';
}

fn isVoid(name: []const u8) bool {
    for ([_][]const u8{ "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr" }) |tag| {
        if (eq(name, tag)) return true;
    }
    return false;
}

fn tagEnd(source: []const u8, start: usize) Error!usize {
    var quote: ?u8 = null;
    for (source[start..], start..) |c, i| {
        if (quote) |q| {
            if (c == q) quote = null;
        } else switch (c) {
            '"', '\'' => quote = c,
            '>' => return i,
            else => {},
        }
    }
    return error.UnterminatedMarkup;
}

/// In SVG a terminal solidus is a token flag only outside an attribute
/// value. For example, fill=red/> has value "red/" and does not close.
fn foreignSelfCloses(raw: []const u8) bool {
    const State = enum { before_name, name, after_name, before_value, double, single, unquoted };
    var state: State = .before_name;
    for (raw, 0..) |c, i| {
        const space = trim(raw[i..][0..1]).len == 0;
        switch (state) {
            .before_name, .after_name => {
                if (space) continue;
                if (c == '/' and i + 1 == raw.len) return true;
                state = if (state == .after_name and c == '=') .before_value else .name;
            },
            .name => {
                if (space) {
                    state = .after_name;
                } else if (c == '=') {
                    state = .before_value;
                } else if (c == '/') {
                    if (i + 1 == raw.len) return true;
                    state = .before_name;
                }
            },
            .before_value => {
                if (space) continue;
                state = switch (c) {
                    '"' => .double,
                    '\'' => .single,
                    else => .unquoted,
                };
            },
            .double => if (c == '"') {
                state = .before_name;
            },
            .single => if (c == '\'') {
                state = .before_name;
            },
            .unquoted => if (space) {
                state = .before_name;
            },
        }
    }
    return false;
}

fn rawClose(source: []const u8, start: usize, name: []const u8) Error!struct { usize, usize } {
    var i = start;
    while (i < source.len) : (i += 1) {
        if (source.len - i < 2 + name.len + 1) break;
        if (source[i] != '<' or source[i + 1] != '/' or !eq(source[i + 2 ..][0..name.len], name)) continue;
        var j = i + 2 + name.len;
        while (j < source.len and std.ascii.isWhitespace(source[j])) : (j += 1) {}
        if (j < source.len and source[j] == '>') return .{ i, j + 1 };
    }
    return error.UnclosedElement;
}

test "source-backed preorder, case insensitive closers and quoted tag boundaries" {
    const src = "<!doctype html><DIV attr='> x'><p>world</p><br></div>";
    const doc = try parse(std.testing.allocator, src, .{});
    defer doc.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 4), doc.nodes.len);
    try std.testing.expectEqualStrings("DIV", doc.nodes[0].value);
    try std.testing.expectEqual(@as(?u16, 1), doc.nodes[2].parent);
    try std.testing.expectEqualStrings("world", doc.nodes[2].value);
    try std.testing.expectEqual(@as(?u16, 0), doc.nodes[3].parent);
}

test "raw text states do not expose markup from script or CSS as nodes" {
    const src = "<title>a<b &amp; b</TITLE ><script>if (x < 2) { '</scripted>'; }</script><style>x { content: '<p>'; }</style><!--<p>--><textarea>x<y</textarea>";
    const doc = try parse(std.testing.allocator, src, .{});
    defer doc.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 6), doc.nodes.len);
    try std.testing.expectEqualStrings("a<b &amp; b", doc.nodes[1].value);
    try std.testing.expectEqualStrings("x<y", doc.nodes[5].value);
}

test "refuses malformed or oversized input without partial result" {
    const a = std.testing.allocator;
    try std.testing.expectError(error.InvalidUtf8, parse(a, "\xff", .{}));
    try std.testing.expectError(error.NulInInput, parse(a, "\x00", .{}));
    try std.testing.expectError(error.UnterminatedMarkup, parse(a, "<!--", .{}));
    try std.testing.expectError(error.UnsupportedEndTag, parse(a, "<p></div>", .{}));
    try std.testing.expectError(error.UnclosedElement, parse(a, "<div>", .{}));
    try std.testing.expectError(error.InputTooLarge, parse(a, "hi", .{ .bytes = 1 }));
    try std.testing.expectError(error.NodeLimit, parse(a, "<p>hi</p>", .{ .nodes = 1 }));
    try std.testing.expectError(error.DepthLimit, parse(a, "<p><b></b></p>", .{ .depth = 1 }));
}

test "SVG self-closing syntax is namespace and attribute aware" {
    const a = std.testing.allocator;
    const html = "<svg><g><path d='M0 0'/><use href=#p /></g><foreignObject><div>Hi</div><svg><path/></svg></foreignObject></svg><p>After</p>";
    const doc = try parse(a, html, .{});
    defer doc.deinit(a);
    try std.testing.expectEqual(@as(usize, 11), doc.nodes.len);
    try std.testing.expectEqual(@as(?u16, 1), doc.nodes[3].parent);
    try std.testing.expectEqual(@as(?u16, 7), doc.nodes[8].parent);
    try std.testing.expectEqual(@as(?u16, null), doc.nodes[9].parent);
    try std.testing.expectError(error.UnsupportedEndTag, parse(a, "<svg><path fill=red/></svg>", .{}));
    try std.testing.expectError(error.UnsupportedEndTag, parse(a, "<div><span/></div>", .{}));
    try std.testing.expectError(error.UnsupportedEndTag, parse(a, "<svg><foreignObject><div/></foreignObject></svg>", .{}));
    const source = "<svg><path fill=red/></path></svg>";
    const slash_value = try parse(a, source, .{});
    defer slash_value.deinit(a);
    try std.testing.expectEqual(@as(usize, 2), slash_value.nodes.len);
}

test "bounded XML-shaped inert HTML preamble preserves explicit standards doctype and source nodes" {
    const prefix = "<?xml version='1.0' encoding='utf-8'?>";
    const body = "<!doctype html><button>Go</button>";
    try std.testing.expect(hasExplicitStandardsDoctype(body));
    try std.testing.expect(hasExplicitStandardsDoctype(prefix ++ body));
    try std.testing.expect(hasExplicitStandardsDoctype(prefix ++ "<!-- local -->" ++ body));
    try std.testing.expect(!hasExplicitStandardsDoctype(" " ++ prefix ++ body));
    try std.testing.expect(!hasExplicitStandardsDoctype(prefix ++ "TEXT" ++ body));
    try std.testing.expect(!hasExplicitStandardsDoctype("<?xml version='1 > 2'?>" ++ body));
    try std.testing.expect(!hasExplicitStandardsDoctype("<?xml version='1.0'>" ++ body));
    try std.testing.expect(!hasExplicitStandardsDoctype(prefix ++ "<!--><!-- real -->" ++ body));
    try std.testing.expect(!hasExplicitStandardsDoctype(prefix ++ "<!doctype html PUBLIC 'old'>"));
    const a = std.testing.allocator;
    const doc = try parse(a, prefix ++ "<!-- local -->" ++ body, .{});
    defer doc.deinit(a);
    try std.testing.expectEqual(@as(usize, 2), doc.nodes.len);
    try std.testing.expectEqualStrings("button", doc.nodes[0].value);
    try std.testing.expectEqualStrings("Go", doc.nodes[1].value);
}
