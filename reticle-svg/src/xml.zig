const std = @import("std");

pub const Attr = struct {
    name: []const u8,
    value: []const u8,
};

pub const Node = struct {
    tag: []const u8,
    attrs: []const Attr,
    parent: ?usize = null,
    first_child: ?usize = null,
    last_child: ?usize = null,
    next_sibling: ?usize = null,

    pub fn getAttr(self: Node, name: []const u8) ?[]const u8 {
        for (self.attrs) |a| {
            if (std.mem.eql(u8, a.name, name)) return a.value;
        }
        return null;
    }
};

pub const XmlLimits = struct {
    max_input_bytes: usize = 512 * 1024,
    max_nodes: usize = 8_192,
    max_depth: usize = 64,
    max_attrs_per_node: usize = 64,
};

pub const XmlError = error{
    InputTooLarge,
    NodeLimitExceeded,
    DepthLimitExceeded,
    AttrLimitExceeded,
    MalformedXml,
    OutOfMemory,
};

pub const Document = struct {
    nodes: []Node,
    root: ?usize,
    arena: std.heap.ArenaAllocator,

    pub fn deinit(self: *Document) void {
        self.arena.deinit();
    }
};

pub fn parse(allocator: std.mem.Allocator, input: []const u8, limits: XmlLimits) XmlError!Document {
    if (input.len > limits.max_input_bytes) return error.InputTooLarge;

    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const aa = arena.allocator();

    var nodes: std.ArrayList(Node) = .empty;
    var stack: std.ArrayList(usize) = .empty;
    var root: ?usize = null;

    var i: usize = 0;
    while (i < input.len) {
        const lt = std.mem.indexOfScalarPos(u8, input, i, '<') orelse input.len;
        const after_root = root != null and stack.items.len == 0;
        if (after_root) for (input[i..lt]) |c| if (!isWs(c)) return error.MalformedXml;
        if (lt == input.len) break;
        i = lt + 1;
        if (i >= input.len) return error.MalformedXml;

        if (std.mem.startsWith(u8, input[i..], "!--")) {
            i += 3;
            const end = std.mem.indexOfPos(u8, input, i, "-->") orelse return error.MalformedXml;
            i = end + 3;
            continue;
        }

        if (input[i] == '?') {
            i += 1;
            const end = std.mem.indexOfPos(u8, input, i, "?>") orelse return error.MalformedXml;
            i = end + 2;
            continue;
        }

        // Only comments, processing instructions and white space follow the root.
        if (after_root) return error.MalformedXml;

        if (std.mem.startsWith(u8, input[i..], "![CDATA[")) {
            i += 8;
            const end = std.mem.indexOfPos(u8, input, i, "]]>") orelse return error.MalformedXml;
            i = end + 3;
            continue;
        }

        if (input[i] == '!') {
            i += 1;
            var depth_bang: usize = 1;
            while (i < input.len and depth_bang > 0) : (i += 1) {
                if (input[i] == '<') depth_bang += 1 else if (input[i] == '>') depth_bang -= 1;
            }
            if (depth_bang != 0) return error.MalformedXml;
            continue;
        }

        if (input[i] == '/') {
            i += 1;
            skipWs(input, &i);
            const name_start = i;
            while (i < input.len and isNameChar(input[i])) : (i += 1) {}
            const close_tag = input[name_start..i];
            skipWs(input, &i);
            if (i >= input.len or input[i] != '>') return error.MalformedXml;
            i += 1;

            if (stack.items.len == 0) return error.MalformedXml;
            const top = stack.items[stack.items.len - 1];
            if (!std.mem.eql(u8, nodes.items[top].tag, close_tag)) return error.MalformedXml;
            _ = stack.pop();
            continue;
        }

        if (stack.items.len >= limits.max_depth) return error.DepthLimitExceeded;
        if (nodes.items.len >= limits.max_nodes) return error.NodeLimitExceeded;

        const tag_start = i;
        while (i < input.len and isNameChar(input[i])) : (i += 1) {}
        const tag = input[tag_start..i];
        if (tag.len == 0) return error.MalformedXml;

        var attrs: std.ArrayList(Attr) = .empty;
        var self_closing = false;

        while (true) {
            skipWs(input, &i);
            if (i >= input.len) return error.MalformedXml;
            if (input[i] == '>') {
                i += 1;
                break;
            }
            if (input[i] == '/' and i + 1 < input.len and input[i + 1] == '>') {
                i += 2;
                self_closing = true;
                break;
            }

            if (attrs.items.len >= limits.max_attrs_per_node) return error.AttrLimitExceeded;

            const aname_start = i;
            while (i < input.len and isNameChar(input[i])) : (i += 1) {}
            const aname = input[aname_start..i];
            if (aname.len == 0) return error.MalformedXml;

            skipWs(input, &i);
            if (i >= input.len or input[i] != '=') return error.MalformedXml;
            i += 1;
            skipWs(input, &i);
            if (i >= input.len or (input[i] != '"' and input[i] != '\'')) return error.MalformedXml;

            const quote = input[i];
            i += 1;
            const aval_start = i;
            while (i < input.len and input[i] != quote) : (i += 1) {}
            if (i >= input.len) return error.MalformedXml;
            const aval_raw = input[aval_start..i];
            i += 1;

            const aval = try unescapeEntities(aa, aval_raw);
            try attrs.append(aa, .{
                .name = try aa.dupe(u8, aname),
                .value = aval,
            });
        }

        const parent_idx: ?usize = if (stack.items.len > 0) stack.items[stack.items.len - 1] else null;
        const node_idx = nodes.items.len;
        try nodes.append(aa, .{
            .tag = try aa.dupe(u8, tag),
            .attrs = try attrs.toOwnedSlice(aa),
            .parent = parent_idx,
        });

        if (parent_idx) |p| {
            if (nodes.items[p].first_child == null) {
                nodes.items[p].first_child = node_idx;
            } else if (nodes.items[p].last_child) |last| {
                nodes.items[last].next_sibling = node_idx;
            }
            nodes.items[p].last_child = node_idx;
        } else if (root == null) {
            root = node_idx;
        }

        if (!self_closing) {
            try stack.append(aa, node_idx);
        }
    }

    if (stack.items.len != 0) return error.MalformedXml;

    return .{
        .nodes = try nodes.toOwnedSlice(aa),
        .root = root,
        .arena = arena,
    };
}

pub fn unescapeEntities(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    if (std.mem.indexOfScalar(u8, raw, '&') == null) {
        return allocator.dupe(u8, raw);
    }

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    // The first `;` after `i`, kept between steps so that many `&` stay linear.
    var next_semi: usize = 0;
    while (i < raw.len) {
        if (raw[i] == '&') {
            if (next_semi <= i) next_semi = std.mem.indexOfScalarPos(u8, raw, i + 1, ';') orelse raw.len;
            if (next_semi < raw.len) {
                const semi = next_semi;
                const ent = raw[i + 1 .. semi];
                if (std.mem.eql(u8, ent, "lt")) {
                    try out.append(allocator, '<');
                    i = semi + 1;
                    continue;
                } else if (std.mem.eql(u8, ent, "gt")) {
                    try out.append(allocator, '>');
                    i = semi + 1;
                    continue;
                } else if (std.mem.eql(u8, ent, "amp")) {
                    try out.append(allocator, '&');
                    i = semi + 1;
                    continue;
                } else if (std.mem.eql(u8, ent, "quot")) {
                    try out.append(allocator, '"');
                    i = semi + 1;
                    continue;
                } else if (std.mem.eql(u8, ent, "apos")) {
                    try out.append(allocator, '\'');
                    i = semi + 1;
                    continue;
                } else if (ent.len >= 2 and ent[0] == '#') {
                    const cp_val: ?u21 = if (ent[1] == 'x' or ent[1] == 'X')
                        std.fmt.parseInt(u21, ent[2..], 16) catch null
                    else
                        std.fmt.parseInt(u21, ent[1..], 10) catch null;
                    if (cp_val) |cp| {
                        var buf: [4]u8 = undefined;
                        const safe_cp: u21 = if (cp > 0 and cp <= 0x10FFFF and !(cp >= 0xD800 and cp <= 0xDFFF)) cp else 0xFFFD;
                        const n = std.unicode.utf8Encode(safe_cp, &buf) catch 0;
                        if (n > 0) {
                            try out.appendSlice(allocator, buf[0..n]);
                            i = semi + 1;
                            continue;
                        }
                    }
                }
            }
        }
        try out.append(allocator, raw[i]);
        i += 1;
    }

    return out.toOwnedSlice(allocator);
}

fn isWs(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r';
}

fn skipWs(s: []const u8, i: *usize) void {
    while (i.* < s.len and isWs(s[i.*])) : (i.* += 1) {}
}

fn isNameChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c == ':' or c == '.';
}
