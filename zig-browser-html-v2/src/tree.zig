//! Bounded HTML5 tree builder with real-world error recovery.
//!
//! Supports implicit `<html>`/`<head>`/`<body>` insertion, void elements,
//! `<p>` auto-closing on block-level tags, `<li>`/`<dt>`/`<dd>`/`<option>`/
//! `<tr>`/`<td>`/`<th>` implicit closing, implicit `<tbody>` insertion, and
//! lightweight active formatting element reconstruction / adoption-agency
//! recovery for misnested formatting tags (e.g. `<b><i></b></i>`).

const std = @import("std");
const tokenizer = @import("tokenizer.zig");

pub const NodeId = u32;
pub const none: NodeId = std.math.maxInt(NodeId);

pub const Limits = struct {
    max_nodes: usize = 100_000,
    max_depth: usize = 256,
    max_active_formatting: usize = 64,
    tokenizer: tokenizer.Limits = .{},
};

pub const Error = tokenizer.Error || error{
    TooManyNodes,
    MaxDepthExceeded,
};

pub const NodeKind = enum {
    document,
    doctype,
    element,
    text,
    comment,
};

pub const Node = struct {
    kind: NodeKind,
    parent: NodeId = none,
    first_child: NodeId = none,
    last_child: NodeId = none,
    prev_sibling: NodeId = none,
    next_sibling: NodeId = none,
    /// Lowercased element tag name (for `.element`).
    tag: []const u8 = "",
    /// Owned attributes slice (for `.element`).
    attrs: []tokenizer.Attribute = &.{},
    /// Decoded text / comment / doctype payload.
    text: []const u8 = "",
    self_closing: bool = false,
};

pub const Document = struct {
    arena: std.heap.ArenaAllocator,
    nodes: std.ArrayListUnmanaged(Node) = .empty,
    root: NodeId = 0,
    html_id: NodeId = none,
    head_id: NodeId = none,
    body_id: NodeId = none,

    pub fn deinit(self: *Document) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn get(self: *const Document, id: NodeId) *const Node {
        std.debug.assert(id < self.nodes.items.len);
        return &self.nodes.items[id];
    }

    pub fn getMut(self: *Document, id: NodeId) *Node {
        std.debug.assert(id < self.nodes.items.len);
        return &self.nodes.items[id];
    }

    pub fn isElement(self: *const Document, id: NodeId, tag: []const u8) bool {
        if (id == none or id >= self.nodes.items.len) return false;
        const n = &self.nodes.items[id];
        return n.kind == .element and std.mem.eql(u8, n.tag, tag);
    }

    pub fn getAttr(self: *const Document, id: NodeId, name: []const u8) ?[]const u8 {
        if (id == none or id >= self.nodes.items.len) return null;
        const n = &self.nodes.items[id];
        if (n.kind != .element) return null;
        for (n.attrs) |attr| {
            if (std.mem.eql(u8, attr.name, name)) return attr.value;
        }
        return null;
    }

    pub fn hasAttr(self: *const Document, id: NodeId, name: []const u8) bool {
        return self.getAttr(id, name) != null;
    }

    pub fn findFirst(self: *const Document, tag: []const u8) ?NodeId {
        for (self.nodes.items, 0..) |n, i| {
            if (n.kind == .element and std.mem.eql(u8, n.tag, tag)) {
                return @intCast(i);
            }
        }
        return null;
    }

    pub fn textContent(self: *const Document, id: NodeId, allocator: std.mem.Allocator) ![]u8 {
        var out: std.ArrayListUnmanaged(u8) = .empty;
        errdefer out.deinit(allocator);
        try self.collectText(id, allocator, &out);
        return try out.toOwnedSlice(allocator);
    }

    fn collectText(
        self: *const Document,
        id: NodeId,
        allocator: std.mem.Allocator,
        out: *std.ArrayListUnmanaged(u8),
    ) !void {
        if (id == none or id >= self.nodes.items.len) return;
        const n = &self.nodes.items[id];
        if (n.kind == .text) {
            try out.appendSlice(allocator, n.text);
            return;
        }
        if (n.kind == .element and (std.mem.eql(u8, n.tag, "script") or std.mem.eql(u8, n.tag, "style"))) {
            return;
        }
        var child = n.first_child;
        while (child != none) {
            try self.collectText(child, allocator, out);
            child = self.nodes.items[child].next_sibling;
        }
    }

    pub fn appendChild(self: *Document, parent_id: NodeId, child_id: NodeId) void {
        if (parent_id == child_id) return;
        const parent = self.getMut(parent_id);
        const child = self.getMut(child_id);
        child.parent = parent_id;
        child.prev_sibling = parent.last_child;
        child.next_sibling = none;
        if (parent.last_child != none) {
            self.getMut(parent.last_child).next_sibling = child_id;
        } else {
            parent.first_child = child_id;
        }
        parent.last_child = child_id;
    }
};

pub fn isVoidElement(tag: []const u8) bool {
    const void_tags = [_][]const u8{
        "area",  "base", "br",   "col",   "embed",  "hr",    "img",
        "input", "link", "meta", "param", "source", "track", "wbr",
    };
    for (void_tags) |v| {
        if (std.mem.eql(u8, tag, v)) return true;
    }
    return false;
}

pub fn isMetadataTag(tag: []const u8) bool {
    const tags = [_][]const u8{
        "base", "link", "meta", "noscript", "script", "style", "template", "title",
    };
    for (tags) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

pub fn isBlockClosingP(tag: []const u8) bool {
    const tags = [_][]const u8{
        "address", "article", "aside",    "blockquote", "details", "dialog",
        "div",     "dl",      "fieldset", "figcaption", "figure",  "footer",
        "form",    "h1",      "h2",       "h3",         "h4",      "h5",
        "h6",      "header",  "hgroup",   "hr",         "main",    "nav",
        "ol",      "p",       "pre",      "section",    "table",   "ul",
    };
    for (tags) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

pub fn isFormattingTag(tag: []const u8) bool {
    const tags = [_][]const u8{
        "a", "b", "code", "em", "font", "i", "mark", "s", "small", "span", "strong", "sub", "sup", "u",
    };
    for (tags) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

fn isTableSection(tag: []const u8) bool {
    return std.mem.eql(u8, tag, "tbody") or
        std.mem.eql(u8, tag, "thead") or
        std.mem.eql(u8, tag, "tfoot");
}

fn isWhitespaceOnly(s: []const u8) bool {
    for (s) |c| {
        if (c != ' ' and c != '\t' and c != '\n' and c != '\r' and c != '\x0c') return false;
    }
    return true;
}

const FormattingEntry = struct {
    node_id: NodeId,
    tag: []const u8,
    attrs: []tokenizer.Attribute,
};

const Builder = struct {
    doc: *Document,
    limits: Limits,
    stack: std.ArrayListUnmanaged(NodeId) = .empty,
    active_formatting: std.ArrayListUnmanaged(FormattingEntry) = .empty,
    in_head: bool = false,
    body_started: bool = false,

    fn arenaAlloc(self: *Builder) std.mem.Allocator {
        return self.doc.arena.allocator();
    }

    fn createNode(self: *Builder, node: Node) Error!NodeId {
        if (self.doc.nodes.items.len >= self.limits.max_nodes) return error.TooManyNodes;
        const id: NodeId = @intCast(self.doc.nodes.items.len);
        try self.doc.nodes.append(self.arenaAlloc(), node);
        return id;
    }

    fn current(self: *Builder) NodeId {
        if (self.stack.items.len == 0) return self.doc.root;
        return self.stack.items[self.stack.items.len - 1];
    }

    fn pushStack(self: *Builder, id: NodeId) Error!void {
        if (self.stack.items.len >= self.limits.max_depth) return error.MaxDepthExceeded;
        try self.stack.append(self.arenaAlloc(), id);
    }

    fn currentHasTag(self: *Builder, tag: []const u8) bool {
        return self.doc.isElement(self.current(), tag);
    }

    fn findOpenIndex(self: *Builder, tag: []const u8) ?usize {
        var i = self.stack.items.len;
        while (i > 0) {
            i -= 1;
            if (self.doc.isElement(self.stack.items[i], tag)) return i;
        }
        return null;
    }

    fn popToAndIncluding(self: *Builder, idx: usize) void {
        self.stack.items.len = idx;
    }

    fn ensureHtml(self: *Builder) Error!void {
        if (self.doc.html_id != none) return;
        const html_tag = try self.arenaAlloc().dupe(u8, "html");
        const id = try self.createNode(.{ .kind = .element, .tag = html_tag });
        self.doc.appendChild(self.doc.root, id);
        self.doc.html_id = id;
        try self.pushStack(id);
    }

    fn ensureHead(self: *Builder) Error!void {
        try self.ensureHtml();
        if (self.doc.head_id != none) return;
        const head_tag = try self.arenaAlloc().dupe(u8, "head");
        const id = try self.createNode(.{ .kind = .element, .tag = head_tag });
        self.doc.appendChild(self.doc.html_id, id);
        self.doc.head_id = id;
        try self.pushStack(id);
        self.in_head = true;
    }

    fn ensureBody(self: *Builder) Error!void {
        try self.ensureHtml();
        if (self.in_head) {
            if (self.findOpenIndex("head")) |hidx| {
                self.popToAndIncluding(hidx);
            }
            self.in_head = false;
        }
        if (self.doc.body_id != none) return;
        const body_tag = try self.arenaAlloc().dupe(u8, "body");
        const id = try self.createNode(.{ .kind = .element, .tag = body_tag });
        self.doc.appendChild(self.doc.html_id, id);
        self.doc.body_id = id;
        try self.pushStack(id);
        self.body_started = true;
    }

    fn closeIfOpenInScope(self: *Builder, tag: []const u8) void {
        var i = self.stack.items.len;
        while (i > 0) {
            i -= 1;
            const node = self.doc.get(self.stack.items[i]);
            if (std.mem.eql(u8, node.tag, tag)) {
                self.popToAndIncluding(i);
                return;
            }
            // Stop at scope boundaries so we don't accidentally close outer elements.
            if (std.mem.eql(u8, node.tag, "body") or
                std.mem.eql(u8, node.tag, "html") or
                std.mem.eql(u8, node.tag, "table") or
                std.mem.eql(u8, node.tag, "td") or
                std.mem.eql(u8, node.tag, "th"))
            {
                return;
            }
        }
    }

    fn pushActiveFormatting(self: *Builder, node_id: NodeId, tag: []const u8, attrs: []tokenizer.Attribute) Error!void {
        if (self.active_formatting.items.len >= self.limits.max_active_formatting) {
            // Bounded Noah's Ark-style eviction of oldest entry.
            _ = self.active_formatting.orderedRemove(0);
        }
        try self.active_formatting.append(self.arenaAlloc(), .{
            .node_id = node_id,
            .tag = tag,
            .attrs = attrs,
        });
    }

    fn removeActiveFormatting(self: *Builder, node_id: NodeId) void {
        var i = self.active_formatting.items.len;
        while (i > 0) {
            i -= 1;
            if (self.active_formatting.items[i].node_id == node_id) {
                _ = self.active_formatting.orderedRemove(i);
                return;
            }
        }
    }

    fn cloneAttrs(self: *Builder, attrs: []const tokenizer.Attribute) Error![]tokenizer.Attribute {
        if (attrs.len == 0) return &.{};
        const out = try self.arenaAlloc().alloc(tokenizer.Attribute, attrs.len);
        for (attrs, 0..) |a, i| {
            out[i] = .{
                .name = try self.arenaAlloc().dupe(u8, a.name),
                .value = try self.arenaAlloc().dupe(u8, a.value),
            };
        }
        return out;
    }

    fn handleStartTag(self: *Builder, st: tokenizer.StartTag, tok: *tokenizer.Tokenizer) Error!void {
        const tag = st.name;

        // Explicit <html> / <head> / <body>
        if (std.mem.eql(u8, tag, "html")) {
            if (self.doc.html_id == none) {
                const id = try self.createNode(.{
                    .kind = .element,
                    .tag = tag,
                    .attrs = st.attrs,
                    .self_closing = st.self_closing,
                });
                self.doc.appendChild(self.doc.root, id);
                self.doc.html_id = id;
                try self.pushStack(id);
            }
            return;
        }
        if (std.mem.eql(u8, tag, "head")) {
            if (self.doc.head_id == none and !self.body_started) {
                try self.ensureHtml();
                const id = try self.createNode(.{
                    .kind = .element,
                    .tag = tag,
                    .attrs = st.attrs,
                    .self_closing = st.self_closing,
                });
                self.doc.appendChild(self.doc.html_id, id);
                self.doc.head_id = id;
                try self.pushStack(id);
                self.in_head = true;
            }
            return;
        }
        if (std.mem.eql(u8, tag, "body")) {
            if (self.doc.body_id == none) {
                try self.ensureHtml();
                if (self.in_head) {
                    if (self.findOpenIndex("head")) |hidx| self.popToAndIncluding(hidx);
                    self.in_head = false;
                }
                const id = try self.createNode(.{
                    .kind = .element,
                    .tag = tag,
                    .attrs = st.attrs,
                    .self_closing = st.self_closing,
                });
                self.doc.appendChild(self.doc.html_id, id);
                self.doc.body_id = id;
                try self.pushStack(id);
                self.body_started = true;
            }
            return;
        }

        // Route metadata elements to <head> if body hasn't started yet.
        if (!self.body_started and isMetadataTag(tag)) {
            try self.ensureHead();
        } else if (!self.in_head or !isMetadataTag(tag)) {
            if (self.in_head and std.mem.eql(u8, tag, "noscript")) {
                // Keep <noscript> in <head> when inside <head>.
            } else if (!self.body_started) {
                try self.ensureBody();
            }
        }

        // Implicit closing rules.
        if (isBlockClosingP(tag)) {
            self.closeIfOpenInScope("p");
        }
        if (std.mem.eql(u8, tag, "li")) {
            self.closeIfOpenInScope("li");
        }
        if (std.mem.eql(u8, tag, "dt") or std.mem.eql(u8, tag, "dd")) {
            self.closeIfOpenInScope("dt");
            self.closeIfOpenInScope("dd");
        }
        if (std.mem.eql(u8, tag, "option")) {
            self.closeIfOpenInScope("option");
        }
        if (std.mem.eql(u8, tag, "optgroup")) {
            self.closeIfOpenInScope("option");
            self.closeIfOpenInScope("optgroup");
        }
        if (std.mem.eql(u8, tag, "td") or std.mem.eql(u8, tag, "th")) {
            self.closeIfOpenInScope("td");
            self.closeIfOpenInScope("th");
        }
        if (std.mem.eql(u8, tag, "tr")) {
            self.closeIfOpenInScope("td");
            self.closeIfOpenInScope("th");
            self.closeIfOpenInScope("tr");
            // Implicit <tbody> when <tr> appears directly inside <table>.
            if (self.currentHasTag("table")) {
                const tbody_tag = try self.arenaAlloc().dupe(u8, "tbody");
                const tbody_id = try self.createNode(.{ .kind = .element, .tag = tbody_tag });
                self.doc.appendChild(self.current(), tbody_id);
                try self.pushStack(tbody_id);
            }
        }
        if (isTableSection(tag)) {
            self.closeIfOpenInScope("td");
            self.closeIfOpenInScope("th");
            self.closeIfOpenInScope("tr");
            if (self.currentHasTag("tbody") or self.currentHasTag("thead") or self.currentHasTag("tfoot")) {
                self.stack.items.len -= 1;
            }
        }

        const id = try self.createNode(.{
            .kind = .element,
            .tag = tag,
            .attrs = st.attrs,
            .self_closing = st.self_closing,
        });
        self.doc.appendChild(self.current(), id);

        if (isVoidElement(tag) or st.self_closing) {
            // Void / self-closing elements do not enter the open element stack
            // or trigger RAWTEXT/RCDATA modes (except keep standard HTML behavior
            // where <script/> is still non-void in HTML5 if not truly empty).
            if (!std.mem.eql(u8, tag, "script") and !std.mem.eql(u8, tag, "style")) {
                return;
            }
            if (st.self_closing) return;
        }

        try self.pushStack(id);

        if (isFormattingTag(tag)) {
            try self.pushActiveFormatting(id, tag, st.attrs);
        }

        if (tokenizer.isRawtextTag(tag)) {
            tok.setContentMode(.rawtext, tag);
        } else if (tokenizer.isRcdataTag(tag)) {
            tok.setContentMode(.rcdata, tag);
        }
    }

    fn handleEndTag(self: *Builder, tag: []const u8) Error!void {
        if (std.mem.eql(u8, tag, "head")) {
            if (self.findOpenIndex("head")) |idx| {
                self.popToAndIncluding(idx);
            }
            self.in_head = false;
            return;
        }
        if (std.mem.eql(u8, tag, "body") or std.mem.eql(u8, tag, "html")) {
            return;
        }

        const match_idx = self.findOpenIndex(tag) orelse return;
        const top_idx = self.stack.items.len - 1;

        // Fast path: matches top of stack.
        if (match_idx == top_idx) {
            const popped_id = self.stack.items[match_idx];
            self.stack.items.len -= 1;
            self.removeActiveFormatting(popped_id);
            return;
        }

        // Adoption-agency-style recovery for misnested formatting tags (e.g. `<b><i></b></i>`).
        if (isFormattingTag(tag)) {
            const target_id = self.stack.items[match_idx];
            // Collect formatting elements above the matched element to reopen.
            var reopen: std.ArrayListUnmanaged(FormattingEntry) = .empty;
            defer reopen.deinit(self.arenaAlloc());

            var i = match_idx + 1;
            while (i < self.stack.items.len) : (i += 1) {
                const open_id = self.stack.items[i];
                const open_node = self.doc.get(open_id);
                if (isFormattingTag(open_node.tag)) {
                    try reopen.append(self.arenaAlloc(), .{
                        .node_id = open_id,
                        .tag = open_node.tag,
                        .attrs = open_node.attrs,
                    });
                }
            }

            // Close through target element.
            self.popToAndIncluding(match_idx);
            self.removeActiveFormatting(target_id);

            // Reopen inner formatting elements on top of the new stack tip.
            for (reopen.items) |entry| {
                self.removeActiveFormatting(entry.node_id);
                const cloned_tag = try self.arenaAlloc().dupe(u8, entry.tag);
                const cloned_attrs = try self.cloneAttrs(entry.attrs);
                const clone_id = try self.createNode(.{
                    .kind = .element,
                    .tag = cloned_tag,
                    .attrs = cloned_attrs,
                });
                self.doc.appendChild(self.current(), clone_id);
                try self.pushStack(clone_id);
                try self.pushActiveFormatting(clone_id, cloned_tag, cloned_attrs);
            }
            return;
        }

        // Non-formatting end tag: unwind stack through the matching open element.
        var j = self.stack.items.len;
        while (j > match_idx) {
            j -= 1;
            self.removeActiveFormatting(self.stack.items[j]);
        }
        self.popToAndIncluding(match_idx);
    }

    fn handleText(self: *Builder, data: []const u8) Error!void {
        if (!self.body_started and !self.in_head and isWhitespaceOnly(data)) {
            return;
        }
        if (self.in_head and !self.currentHasTag("title") and !self.currentHasTag("style") and !self.currentHasTag("script") and !self.currentHasTag("noscript")) {
            if (isWhitespaceOnly(data)) {
                const id = try self.createNode(.{ .kind = .text, .text = data });
                self.doc.appendChild(self.current(), id);
                return;
            }
            try self.ensureBody();
        } else if (!self.body_started and !self.in_head) {
            try self.ensureBody();
        }

        const id = try self.createNode(.{ .kind = .text, .text = data });
        self.doc.appendChild(self.current(), id);
    }
};

/// Parse an HTML5 byte slice into a bounded arena-backed `Document`.
pub fn parse(allocator: std.mem.Allocator, html: []const u8, limits: Limits) Error!Document {
    var doc = Document{
        .arena = std.heap.ArenaAllocator.init(allocator),
    };
    errdefer doc.deinit();

    const aalloc = doc.arena.allocator();
    const root_id: NodeId = 0;
    try doc.nodes.append(aalloc, .{ .kind = .document });
    doc.root = root_id;

    var tok = try tokenizer.Tokenizer.init(aalloc, html, limits.tokenizer);
    var builder = Builder{
        .doc = &doc,
        .limits = limits,
    };

    while (true) {
        const token = try tok.next();
        switch (token) {
            .eof => break,
            .doctype => |data| {
                const id = try builder.createNode(.{ .kind = .doctype, .text = data });
                doc.appendChild(doc.root, id);
            },
            .comment => |data| {
                const id = try builder.createNode(.{ .kind = .comment, .text = data });
                doc.appendChild(builder.current(), id);
            },
            .start_tag => |st| {
                try builder.handleStartTag(st, &tok);
            },
            .end_tag => |name| {
                try builder.handleEndTag(name);
            },
            .text => |data| {
                try builder.handleText(data);
            },
        }
    }

    // Ensure a valid <html><body> skeleton exists even for empty/comment-only input.
    if (doc.html_id == none) {
        try builder.ensureHtml();
    }
    if (doc.body_id == none) {
        try builder.ensureBody();
    }

    return doc;
}
