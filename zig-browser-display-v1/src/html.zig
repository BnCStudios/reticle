const std = @import("std");
const assert = std.debug.assert;

pub const max_nodes: usize = 512;
pub const max_attrs: usize = 1024;
pub const max_text_bytes: usize = 64 * 1024;
pub const max_style_bytes: usize = 32 * 1024;
pub const max_stylesheets: usize = 8;
pub const max_stack_depth: usize = 64;
pub const max_href_bytes: usize = 256;
pub const max_title_bytes: usize = 128;

pub const null_node: u16 = std.math.maxInt(u16);

pub const NodeKind = enum(u8) {
    document,
    element,
    text,
};

pub const Tag = enum(u8) {
    unknown,
    html,
    head,
    title,
    meta,
    link,
    style,
    script,
    body,
    header,
    nav,
    main,
    aside,
    footer,
    section,
    article,
    div,
    span,
    p,
    h1,
    h2,
    h3,
    h4,
    ul,
    ol,
    li,
    a,
    strong,
    em,
    code,
    pre,
    form,
    label,
    input,
    button,
    img,
    br,
    hr,

    pub fn fromName(raw: []const u8) Tag {
        var lower: [16]u8 = undefined;
        if (raw.len == 0 or raw.len > lower.len) return .unknown;
        for (raw, 0..) |ch, i| lower[i] = std.ascii.toLower(ch);
        return std.meta.stringToEnum(Tag, lower[0..raw.len]) orelse .unknown;
    }

    pub fn isVoid(self: Tag) bool {
        return switch (self) {
            .meta, .link, .input, .img, .br, .hr => true,
            else => false,
        };
    }
};

pub const Slice = struct {
    start: u32 = 0,
    len: u32 = 0,

    pub fn of(self: Slice, buf: []const u8) []const u8 {
        if (self.len == 0) return "";
        return buf[self.start .. self.start + self.len];
    }
};

pub const Attr = struct {
    name: Slice = .{},
    value: Slice = .{},
};

pub const Node = struct {
    kind: NodeKind = .element,
    tag: Tag = .unknown,
    parent: u16 = null_node,
    first_child: u16 = null_node,
    last_child: u16 = null_node,
    next_sibling: u16 = null_node,
    attr_start: u16 = 0,
    attr_count: u16 = 0,
    text: Slice = .{},
};

pub const StylesheetLink = struct {
    href: [max_href_bytes]u8 = @splat(0),
    len: usize = 0,

    pub fn slice(self: *const StylesheetLink) []const u8 {
        return self.href[0..self.len];
    }
};

pub const Document = struct {
    nodes: [max_nodes]Node = undefined,
    node_count: u16 = 0,
    attrs: [max_attrs]Attr = undefined,
    attr_count: u16 = 0,
    text_buf: [max_text_bytes]u8 = undefined,
    text_len: usize = 0,
    inline_css: [max_style_bytes]u8 = undefined,
    inline_css_len: usize = 0,
    links: [max_stylesheets]StylesheetLink = @splat(.{}),
    link_count: usize = 0,
    title_buf: [max_title_bytes]u8 = @splat(0),
    title_len: usize = 0,

    pub fn reset(self: *Document) void {
        self.node_count = 1;
        self.nodes[0] = .{ .kind = .document, .tag = .unknown };
        self.attr_count = 0;
        self.text_len = 0;
        self.inline_css_len = 0;
        self.link_count = 0;
        self.title_len = 0;
    }

    pub fn title(self: *const Document) []const u8 {
        return self.title_buf[0..self.title_len];
    }

    pub fn inlineCss(self: *const Document) []const u8 {
        return self.inline_css[0..self.inline_css_len];
    }

    pub fn nodeText(self: *const Document, idx: u16) []const u8 {
        assert(idx < self.node_count);
        return self.nodes[idx].text.of(&self.text_buf);
    }

    pub fn getAttr(self: *const Document, idx: u16, name: []const u8) ?[]const u8 {
        assert(idx < self.node_count);
        const node = &self.nodes[idx];
        var i: u16 = 0;
        while (i < node.attr_count) : (i += 1) {
            const attr = self.attrs[node.attr_start + i];
            const k = attr.name.of(&self.text_buf);
            if (std.ascii.eqlIgnoreCase(k, name)) {
                return attr.value.of(&self.text_buf);
            }
        }
        return null;
    }

    pub fn hasClass(self: *const Document, idx: u16, class_name: []const u8) bool {
        const raw = self.getAttr(idx, "class") orelse return false;
        var it = std.mem.tokenizeAny(u8, raw, " \t\r\n");
        while (it.next()) |tok| {
            if (std.mem.eql(u8, tok, class_name)) return true;
        }
        return false;
    }

    pub fn hasAttr(self: *const Document, idx: u16, name: []const u8) bool {
        return self.getAttr(idx, name) != null;
    }

    fn appendBytes(self: *Document, raw: []const u8, decode_entities: bool) Slice {
        const start: u32 = @intCast(self.text_len);
        var i: usize = 0;
        while (i < raw.len and self.text_len < max_text_bytes) {
            if (decode_entities and raw[i] == '&') {
                if (decodeEntity(raw[i..])) |decoded| {
                    self.text_buf[self.text_len] = decoded.ch;
                    self.text_len += 1;
                    i += decoded.consumed;
                    continue;
                }
            }
            self.text_buf[self.text_len] = raw[i];
            self.text_len += 1;
            i += 1;
        }
        return .{ .start = start, .len = @as(u32, @intCast(self.text_len)) - start };
    }

    fn appendCollapsedText(self: *Document, raw: []const u8) Slice {
        const start: u32 = @intCast(self.text_len);
        var i: usize = 0;
        var in_space = false;
        while (i < raw.len and self.text_len < max_text_bytes) {
            var ch = raw[i];
            var step: usize = 1;
            if (ch == '&') {
                if (decodeEntity(raw[i..])) |decoded| {
                    ch = decoded.ch;
                    step = decoded.consumed;
                }
            }
            i += step;
            if (ch == ' ' or ch == '\t' or ch == '\r' or ch == '\n') {
                if (!in_space and self.text_len > start) {
                    self.text_buf[self.text_len] = ' ';
                    self.text_len += 1;
                    in_space = true;
                }
                continue;
            }
            in_space = false;
            self.text_buf[self.text_len] = ch;
            self.text_len += 1;
        }
        while (self.text_len > start and self.text_buf[self.text_len - 1] == ' ') {
            self.text_len -= 1;
        }
        return .{ .start = start, .len = @as(u32, @intCast(self.text_len)) - start };
    }

    fn addNode(self: *Document, parent: u16, node: Node) ?u16 {
        if (self.node_count >= max_nodes) return null;
        const idx = self.node_count;
        self.node_count += 1;
        self.nodes[idx] = node;
        self.nodes[idx].parent = parent;
        if (self.nodes[parent].first_child == null_node) {
            self.nodes[parent].first_child = idx;
            self.nodes[parent].last_child = idx;
        } else {
            const last = self.nodes[parent].last_child;
            self.nodes[last].next_sibling = idx;
            self.nodes[parent].last_child = idx;
        }
        return idx;
    }

    fn appendInlineCss(self: *Document, css: []const u8) void {
        if (css.len == 0) return;
        const avail = max_style_bytes - self.inline_css_len;
        if (avail == 0) return;
        const n = @min(css.len, avail);
        @memcpy(self.inline_css[self.inline_css_len .. self.inline_css_len + n], css[0..n]);
        self.inline_css_len += n;
        if (self.inline_css_len < max_style_bytes) {
            self.inline_css[self.inline_css_len] = '\n';
            self.inline_css_len += 1;
        }
    }

    fn addStylesheetLink(self: *Document, href: []const u8) void {
        if (href.len == 0 or href.len > max_href_bytes or self.link_count >= max_stylesheets) return;
        var slot = &self.links[self.link_count];
        @memcpy(slot.href[0..href.len], href);
        slot.len = href.len;
        self.link_count += 1;
    }
};

const EntityDecoded = struct { ch: u8, consumed: usize };

fn decodeEntity(s: []const u8) ?EntityDecoded {
    const pairs = [_]struct { seq: []const u8, ch: u8 }{
        .{ .seq = "&amp;", .ch = '&' },
        .{ .seq = "&lt;", .ch = '<' },
        .{ .seq = "&gt;", .ch = '>' },
        .{ .seq = "&quot;", .ch = '"' },
        .{ .seq = "&#39;", .ch = '\'' },
        .{ .seq = "&apos;", .ch = '\'' },
        .{ .seq = "&nbsp;", .ch = ' ' },
        .{ .seq = "&mdash;", .ch = '-' },
        .{ .seq = "&ndash;", .ch = '-' },
        .{ .seq = "&rarr;", .ch = '>' },
    };
    for (pairs) |p| {
        if (std.mem.startsWith(u8, s, p.seq)) {
            return .{ .ch = p.ch, .consumed = p.seq.len };
        }
    }
    return null;
}

pub fn parse(html_src: []const u8, doc: *Document) void {
    doc.reset();
    var stack: [max_stack_depth]u16 = undefined;
    var depth: usize = 1;
    stack[0] = 0;

    var i: usize = 0;
    while (i < html_src.len) {
        if (html_src[i] == '<') {
            if (std.mem.startsWith(u8, html_src[i..], "<!--")) {
                if (std.mem.indexOf(u8, html_src[i + 4 ..], "-->")) |end_rel| {
                    i += 4 + end_rel + 3;
                } else {
                    break;
                }
                continue;
            }
            if (i + 1 < html_src.len and html_src[i + 1] == '!') {
                if (std.mem.indexOfScalar(u8, html_src[i..], '>')) |gt| {
                    i += gt + 1;
                } else {
                    break;
                }
                continue;
            }
            if (i + 1 < html_src.len and html_src[i + 1] == '/') {
                const gt = std.mem.indexOfScalar(u8, html_src[i..], '>') orelse break;
                const tag_name = std.mem.trim(u8, html_src[i + 2 .. i + gt], " \t\r\n");
                const close_tag = Tag.fromName(tag_name);
                var sp = depth;
                while (sp > 1) {
                    sp -= 1;
                    if (doc.nodes[stack[sp]].tag == close_tag) {
                        depth = sp;
                        break;
                    }
                }
                i += gt + 1;
                continue;
            }

            // Open tag
            const tag_end_rel = findTagEnd(html_src[i..]) orelse break;
            const inside = html_src[i + 1 .. i + tag_end_rel];
            i += tag_end_rel + 1;

            const trimmed_inside = std.mem.trim(u8, inside, " \t\r\n");
            if (trimmed_inside.len == 0) continue;

            var self_closing = false;
            var tag_body = trimmed_inside;
            if (tag_body[tag_body.len - 1] == '/') {
                self_closing = true;
                tag_body = std.mem.trimEnd(u8, tag_body[0 .. tag_body.len - 1], " \t\r\n");
            }

            const name_end = std.mem.indexOfAny(u8, tag_body, " \t\r\n/") orelse tag_body.len;
            const tag = Tag.fromName(tag_body[0..name_end]);
            const attr_src = if (name_end < tag_body.len) tag_body[name_end..] else "";

            const attr_start = doc.attr_count;
            parseAttrs(doc, attr_src);
            const attr_count = doc.attr_count - attr_start;

            const parent = stack[depth - 1];
            const node_idx = doc.addNode(parent, .{
                .kind = .element,
                .tag = tag,
                .attr_start = attr_start,
                .attr_count = attr_count,
            }) orelse continue;

            if (tag == .link) {
                if (doc.getAttr(node_idx, "rel")) |rel| {
                    if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, rel, " \t"), "stylesheet")) {
                        if (doc.getAttr(node_idx, "href")) |href| {
                            doc.addStylesheetLink(href);
                        }
                    }
                }
            }

            if (tag == .style or tag == .script) {
                const close_needle = if (tag == .style) "</style>" else "</script>";
                const end_rel = findCaseInsensitive(html_src[i..], close_needle) orelse (html_src.len - i);
                if (tag == .style) {
                    doc.appendInlineCss(html_src[i .. i + end_rel]);
                }
                i = @min(html_src.len, i + end_rel + close_needle.len);
                continue;
            }

            if (!self_closing and !tag.isVoid() and depth < max_stack_depth) {
                stack[depth] = node_idx;
                depth += 1;
            }
            continue;
        }

        // Text run
        const next_lt = std.mem.indexOfScalar(u8, html_src[i..], '<') orelse (html_src.len - i);
        const raw_text = html_src[i .. i + next_lt];
        i += next_lt;

        const parent = stack[depth - 1];
        if (doc.nodes[parent].tag == .title) {
            const t_trimmed = std.mem.trim(u8, raw_text, " \t\r\n");
            const n = @min(t_trimmed.len, max_title_bytes - doc.title_len);
            @memcpy(doc.title_buf[doc.title_len .. doc.title_len + n], t_trimmed[0..n]);
            doc.title_len += n;
            continue;
        }
        const slice = doc.appendCollapsedText(raw_text);
        if (slice.len > 0) {
            _ = doc.addNode(parent, .{
                .kind = .text,
                .tag = .unknown,
                .text = slice,
            });
        }
    }
}

fn findTagEnd(s: []const u8) ?usize {
    var quote: u8 = 0;
    for (s, 0..) |ch, idx| {
        if (quote != 0) {
            if (ch == quote) quote = 0;
            continue;
        }
        if (ch == '"' or ch == '\'') {
            quote = ch;
        } else if (ch == '>') {
            return idx;
        }
    }
    return null;
}

fn findCaseInsensitive(haystack: []const u8, needle: []const u8) ?usize {
    if (needle.len == 0 or needle.len > haystack.len) return null;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(haystack[i .. i + needle.len], needle)) return i;
    }
    return null;
}

fn parseAttrs(doc: *Document, src: []const u8) void {
    var i: usize = 0;
    while (i < src.len and doc.attr_count < max_attrs) {
        while (i < src.len and isSpace(src[i])) : (i += 1) {}
        if (i >= src.len) break;
        const name_start = i;
        while (i < src.len and !isSpace(src[i]) and src[i] != '=' and src[i] != '/') : (i += 1) {}
        const name_raw = src[name_start..i];
        if (name_raw.len == 0) {
            i += 1;
            continue;
        }
        while (i < src.len and isSpace(src[i])) : (i += 1) {}
        var val_raw: []const u8 = "";
        if (i < src.len and src[i] == '=') {
            i += 1;
            while (i < src.len and isSpace(src[i])) : (i += 1) {}
            if (i < src.len and (src[i] == '"' or src[i] == '\'')) {
                const q = src[i];
                i += 1;
                const v_start = i;
                while (i < src.len and src[i] != q) : (i += 1) {}
                val_raw = src[v_start..i];
                if (i < src.len and src[i] == q) i += 1;
            } else {
                const v_start = i;
                while (i < src.len and !isSpace(src[i])) : (i += 1) {}
                val_raw = src[v_start..i];
            }
        }
        const name_slice = doc.appendBytes(name_raw, false);
        const val_slice = doc.appendBytes(val_raw, true);
        doc.attrs[doc.attr_count] = .{ .name = name_slice, .value = val_slice };
        doc.attr_count += 1;
    }
}

fn isSpace(ch: u8) bool {
    return ch == ' ' or ch == '\t' or ch == '\r' or ch == '\n';
}

test "parse real html extracts title, external stylesheets, inline style, and entities" {
    const src =
        \\<!DOCTYPE html>
        \\<html><head>
        \\  <title>Real Web &amp; Docs</title>
        \\  <link rel="stylesheet" href="../assets/theme.css">
        \\  <style>.hero { color: #fff; }</style>
        \\</head><body>
        \\  <!-- comment -->
        \\  <nav class="top-nav"><a href="/next">Next &rarr;</a></nav>
        \\  <main id="content"><p>Hello &amp; welcome</p><img src="/pic.png" alt="Diagram"></main>
        \\</body></html>
    ;
    var doc: Document = undefined;
    parse(src, &doc);
    try std.testing.expectEqualStrings("Real Web &amp; Docs", doc.title());
    try std.testing.expectEqual(@as(usize, 1), doc.link_count);
    try std.testing.expectEqualStrings("../assets/theme.css", doc.links[0].slice());
    try std.testing.expect(std.mem.indexOf(u8, doc.inlineCss(), ".hero") != null);
    try std.testing.expect(doc.node_count > 8);
}
