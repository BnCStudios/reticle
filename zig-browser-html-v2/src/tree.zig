//! Bounded WHATWG HTML5 tree builder with real-world error recovery.
//!
//! Implements the HTML5 insertion mode state machine, active formatting
//! elements with Noah's Ark 3-duplicate limit and full Adoption Agency
//! Algorithm (bounded outer <= 8, inner <= 3 loops), complete table insertion
//! modes with foster parenting, inert `<template>` DocumentFragment ownership
//! and nested template mode stacks, and foreign content (`<svg>` / `<math>`)
//! namespace switching, case-adjustment, integration points, and HTML breakout.

const std = @import("std");
const foreign = @import("foreign.zig");
const tokenizer = @import("tokenizer.zig");

pub const Namespace = foreign.Namespace;
pub const NodeId = u32;
pub const none: NodeId = std.math.maxInt(NodeId);

pub const Limits = struct {
    max_nodes: usize = 100_000,
    max_depth: usize = 256,
    max_active_formatting: usize = 64,
    max_shadow_depth: usize = 32,
    tokenizer: tokenizer.Limits = .{},
};

pub const Error = tokenizer.Error || error{
    TooManyNodes,
    MaxDepthExceeded,
    MaxShadowDepthExceeded,
};

pub const ShadowRootMode = enum {
    open,
    closed,
};

pub const FragmentContext = struct {
    tag: []const u8,
    namespace: Namespace = .html,
    /// Optional `encoding` attribute for MathML `<annotation-xml>` integration points.
    encoding: ?[]const u8 = null,
};

pub const NodeKind = enum {
    document,
    document_fragment,
    shadow_root,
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
    /// Element namespace (`.html`, `.svg`, or `.mathml` for `.element`).
    namespace: Namespace = .html,
    /// Element tag name (lowercased for HTML; case-adjusted for SVG/MathML).
    tag: []const u8 = "",
    /// Owned attributes slice (for `.element`).
    attrs: []tokenizer.Attribute = &.{},
    /// Decoded text / comment / doctype payload.
    text: []const u8 = "",
    self_closing: bool = false,
    /// Inert `.document_fragment` node owned by an HTML `<template>` element.
    template_content: NodeId = none,
    /// Attached declarative `.shadow_root` node owned by a shadow host element.
    shadow_root: NodeId = none,
    /// Host element owning this `.shadow_root` node.
    shadow_host: NodeId = none,
    /// Shadow root mode (`open` or `closed`) when `kind == .shadow_root`.
    shadow_mode: ?ShadowRootMode = null,
    /// Declarative Shadow DOM `shadowrootdelegatesfocus` flag.
    shadow_delegates_focus: bool = false,
    /// Declarative Shadow DOM `shadowrootclonable` flag.
    shadow_clonable: bool = false,
    /// Declarative Shadow DOM `shadowrootserializable` flag.
    shadow_serializable: bool = false,
    /// Internal parser marker for `<template shadowrootmode="...">` while open.
    is_declarative_shadow: bool = false,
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

    pub fn isElementInNs(self: *const Document, id: NodeId, ns: Namespace, tag: []const u8) bool {
        if (id == none or id >= self.nodes.items.len) return false;
        const n = &self.nodes.items[id];
        return n.kind == .element and n.namespace == ns and std.mem.eql(u8, n.tag, tag);
    }

    pub fn templateContent(self: *const Document, id: NodeId) ?NodeId {
        if (id == none or id >= self.nodes.items.len) return null;
        const tc = self.nodes.items[id].template_content;
        return if (tc == none) null else tc;
    }

    pub fn shadowRoot(self: *const Document, id: NodeId) ?NodeId {
        if (id == none or id >= self.nodes.items.len) return null;
        const sr = self.nodes.items[id].shadow_root;
        return if (sr == none) null else sr;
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
        if (n.kind == .element and n.namespace == .html and
            (std.mem.eql(u8, n.tag, "script") or std.mem.eql(u8, n.tag, "style")))
        {
            return;
        }
        var child = n.first_child;
        while (child != none) {
            try self.collectText(child, allocator, out);
            child = self.nodes.items[child].next_sibling;
        }
    }

    pub fn detachNode(self: *Document, child_id: NodeId) void {
        if (child_id == none or child_id >= self.nodes.items.len) return;
        const child = self.getMut(child_id);
        const parent_id = child.parent;
        if (parent_id == none) return;
        const prev = child.prev_sibling;
        const next = child.next_sibling;
        if (prev != none) {
            self.getMut(prev).next_sibling = next;
        } else {
            self.getMut(parent_id).first_child = next;
        }
        if (next != none) {
            self.getMut(next).prev_sibling = prev;
        } else {
            self.getMut(parent_id).last_child = prev;
        }
        const c = self.getMut(child_id);
        c.parent = none;
        c.prev_sibling = none;
        c.next_sibling = none;
    }

    pub fn appendChild(self: *Document, parent_id: NodeId, child_id: NodeId) void {
        if (parent_id == child_id or parent_id == none or child_id == none) return;
        if (self.nodes.items[child_id].parent != none) {
            self.detachNode(child_id);
        }
        const prev_last = self.nodes.items[parent_id].last_child;
        {
            const child = self.getMut(child_id);
            child.parent = parent_id;
            child.prev_sibling = prev_last;
            child.next_sibling = none;
        }
        if (prev_last != none) {
            self.getMut(prev_last).next_sibling = child_id;
        } else {
            self.getMut(parent_id).first_child = child_id;
        }
        self.getMut(parent_id).last_child = child_id;
    }

    pub fn insertBefore(self: *Document, parent_id: NodeId, new_child_id: NodeId, ref_child_id: NodeId) void {
        if (parent_id == new_child_id or parent_id == none or new_child_id == none) return;
        if (ref_child_id == none or self.nodes.items[ref_child_id].parent != parent_id) {
            self.appendChild(parent_id, new_child_id);
            return;
        }
        if (new_child_id == ref_child_id) return;
        if (self.nodes.items[new_child_id].parent != none) {
            self.detachNode(new_child_id);
        }
        const prev = self.nodes.items[ref_child_id].prev_sibling;
        {
            const child = self.getMut(new_child_id);
            child.parent = parent_id;
            child.prev_sibling = prev;
            child.next_sibling = ref_child_id;
        }
        if (prev != none) {
            self.getMut(prev).next_sibling = new_child_id;
        } else {
            self.getMut(parent_id).first_child = new_child_id;
        }
        self.getMut(ref_child_id).prev_sibling = new_child_id;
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
        "base", "basefont", "bgsound", "link", "meta", "noframes", "noscript", "script", "style", "template", "title",
    };
    for (tags) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

pub fn isBlockClosingP(tag: []const u8) bool {
    const tags = [_][]const u8{
        "address", "article", "aside",  "blockquote", "center",     "details", "dialog",
        "dir",     "div",     "dl",     "fieldset",   "figcaption", "figure",  "footer",
        "form",    "h1",      "h2",     "h3",         "h4",         "h5",      "h6",
        "header",  "hgroup",  "hr",     "main",       "menu",       "nav",     "ol",
        "p",       "pre",     "search", "section",    "summary",    "table",   "ul",
    };
    for (tags) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

/// WHATWG HTML5 formatting element set (section 13.2.4.2).
pub fn isFormattingTag(tag: []const u8) bool {
    const tags = [_][]const u8{
        "a", "b", "big", "code", "em", "font", "i", "nobr", "s", "small", "strike", "strong", "tt", "u",
    };
    for (tags) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

/// WHATWG valid shadow host element names (autonomous custom elements or
/// built-in shadow-hostable HTML elements).
pub fn isValidShadowHostTag(tag: []const u8) bool {
    if (std.mem.indexOfScalar(u8, tag, '-') != null) {
        if (std.mem.eql(u8, tag, "annotation-xml") or
            std.mem.eql(u8, tag, "color-profile") or
            std.mem.eql(u8, tag, "font-face") or
            std.mem.eql(u8, tag, "font-face-src") or
            std.mem.eql(u8, tag, "font-face-uri") or
            std.mem.eql(u8, tag, "font-face-format") or
            std.mem.eql(u8, tag, "font-face-name") or
            std.mem.eql(u8, tag, "missing-glyph"))
        {
            return false;
        }
        return true;
    }
    const allowed = [_][]const u8{
        "article", "aside", "blockquote", "body",   "div",  "footer", "h1", "h2",      "h3",
        "h4",      "h5",    "h6",         "header", "main", "nav",    "p",  "section", "span",
    };
    for (allowed) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

fn isHeadingTag(tag: []const u8) bool {
    return tag.len == 2 and tag[0] == 'h' and tag[1] >= '1' and tag[1] <= '6';
}

fn isTableSection(tag: []const u8) bool {
    return std.mem.eql(u8, tag, "tbody") or
        std.mem.eql(u8, tag, "thead") or
        std.mem.eql(u8, tag, "tfoot");
}

fn isSpecialElement(node: *const Node) bool {
    if (node.kind != .element) return false;
    switch (node.namespace) {
        .html => {
            const tags = [_][]const u8{
                "address", "applet",     "area",     "article",    "aside",     "base",     "basefont",
                "bgsound", "blockquote", "body",     "br",         "button",    "caption",  "center",
                "col",     "colgroup",   "dd",       "details",    "dir",       "div",      "dl",
                "dt",      "embed",      "fieldset", "figcaption", "figure",    "footer",   "form",
                "frame",   "frameset",   "h1",       "h2",         "h3",        "h4",       "h5",
                "h6",      "head",       "header",   "hgroup",     "hr",        "html",     "iframe",
                "img",     "input",      "keygen",   "li",         "link",      "listing",  "main",
                "marquee", "menu",       "meta",     "nav",        "noembed",   "noframes", "noscript",
                "object",  "ol",         "p",        "param",      "plaintext", "pre",      "script",
                "search",  "section",    "select",   "source",     "style",     "summary",  "table",
                "tbody",   "td",         "template", "textarea",   "tfoot",     "th",       "thead",
                "title",   "tr",         "track",    "ul",         "wbr",       "xmp",
            };
            for (tags) |t| {
                if (std.mem.eql(u8, node.tag, t)) return true;
            }
            return false;
        },
        .mathml => return foreign.isMathMlTextIntegrationPoint(.mathml, node.tag) or std.mem.eql(u8, node.tag, "annotation-xml"),
        .svg => return std.mem.eql(u8, node.tag, "foreignObject") or
            std.mem.eql(u8, node.tag, "desc") or
            std.mem.eql(u8, node.tag, "title"),
    }
}

fn isImpliedEndTag(tag: []const u8) bool {
    const tags = [_][]const u8{
        "dd", "dt", "li", "optgroup", "option", "p", "rb", "rp", "rt", "rtc",
    };
    for (tags) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

fn isImpliedEndTagThorough(tag: []const u8) bool {
    if (isImpliedEndTag(tag)) return true;
    const extra = [_][]const u8{
        "caption", "colgroup", "tbody", "td", "tfoot", "th", "thead", "tr",
    };
    for (extra) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

fn isWhitespaceOnly(s: []const u8) bool {
    for (s) |c| {
        if (c != ' ' and c != '\t' and c != '\n' and c != '\r' and c != '\x0c') return false;
    }
    return true;
}

fn attrsEqual(a: []const tokenizer.Attribute, b: []const tokenizer.Attribute) bool {
    if (a.len != b.len) return false;
    for (a) |xa| {
        var found = false;
        for (b) |xb| {
            if (std.mem.eql(u8, xa.name, xb.name) and std.mem.eql(u8, xa.value, xb.value)) {
                found = true;
                break;
            }
        }
        if (!found) return false;
    }
    return true;
}

const InsertionMode = enum {
    initial,
    before_html,
    before_head,
    in_head,
    in_head_noscript,
    after_head,
    in_body,
    text,
    in_table,
    in_table_text,
    in_caption,
    in_column_group,
    in_table_body,
    in_row,
    in_cell,
    in_select,
    in_select_in_table,
    in_template,
    after_body,
    in_frameset,
    after_frameset,
    after_after_body,
    after_after_frameset,
};

const ScopeKind = enum {
    default,
    list_item,
    button,
    table,
    select,
};

const FormattingElementData = struct {
    node_id: NodeId,
    tag: []const u8,
    attrs: []tokenizer.Attribute,
};

const FormattingEntry = union(enum) {
    marker,
    element: FormattingElementData,
};

const InsertLocation = struct {
    parent: NodeId,
    before: NodeId = none,
};

const StepResult = enum {
    done,
    reprocess,
};

const Builder = struct {
    doc: *Document,
    limits: Limits,
    stack: std.ArrayListUnmanaged(NodeId) = .empty,
    active_formatting: std.ArrayListUnmanaged(FormattingEntry) = .empty,
    template_modes: std.ArrayListUnmanaged(InsertionMode) = .empty,
    pending_table_chars: std.ArrayListUnmanaged(u8) = .empty,
    pending_table_has_non_ws: bool = false,
    mode: InsertionMode = .initial,
    original_mode: InsertionMode = .initial,
    foster_parenting: bool = false,
    frameset_ok: bool = true,
    form_id: NodeId = none,
    fragment_context: NodeId = none,
    shadow_depth: usize = 0,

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

    fn popStack(self: *Builder) ?NodeId {
        if (self.stack.items.len == 0) return null;
        return self.stack.pop();
    }

    fn currentIsHtml(self: *Builder, tag: []const u8) bool {
        return self.doc.isElementInNs(self.current(), .html, tag);
    }

    fn findOpenHtmlIndex(self: *Builder, tag: []const u8) ?usize {
        var i = self.stack.items.len;
        while (i > 0) {
            i -= 1;
            if (self.doc.isElementInNs(self.stack.items[i], .html, tag)) return i;
        }
        return null;
    }

    fn stackIndexOf(self: *Builder, id: NodeId) ?usize {
        var i = self.stack.items.len;
        while (i > 0) {
            i -= 1;
            if (self.stack.items[i] == id) return i;
        }
        return null;
    }

    fn isScopeBoundary(node: *const Node, kind: ScopeKind) bool {
        if (node.kind != .element) return false;
        switch (kind) {
            .table => {
                return node.namespace == .html and (std.mem.eql(u8, node.tag, "html") or
                    std.mem.eql(u8, node.tag, "table") or
                    std.mem.eql(u8, node.tag, "template"));
            },
            .select => {
                if (node.namespace != .html) return true;
                return !std.mem.eql(u8, node.tag, "optgroup") and !std.mem.eql(u8, node.tag, "option");
            },
            .default, .list_item, .button => {
                switch (node.namespace) {
                    .html => {
                        if (std.mem.eql(u8, node.tag, "applet") or
                            std.mem.eql(u8, node.tag, "caption") or
                            std.mem.eql(u8, node.tag, "html") or
                            std.mem.eql(u8, node.tag, "table") or
                            std.mem.eql(u8, node.tag, "td") or
                            std.mem.eql(u8, node.tag, "th") or
                            std.mem.eql(u8, node.tag, "marquee") or
                            std.mem.eql(u8, node.tag, "object") or
                            std.mem.eql(u8, node.tag, "template"))
                        {
                            return true;
                        }
                        if (kind == .list_item and (std.mem.eql(u8, node.tag, "ol") or std.mem.eql(u8, node.tag, "ul"))) {
                            return true;
                        }
                        if (kind == .button and std.mem.eql(u8, node.tag, "button")) {
                            return true;
                        }
                        return false;
                    },
                    .mathml => return foreign.isMathMlTextIntegrationPoint(.mathml, node.tag) or std.mem.eql(u8, node.tag, "annotation-xml"),
                    .svg => return std.mem.eql(u8, node.tag, "foreignObject") or
                        std.mem.eql(u8, node.tag, "desc") or
                        std.mem.eql(u8, node.tag, "title"),
                }
            },
        }
    }

    fn hasInScope(self: *Builder, tag: []const u8, kind: ScopeKind) bool {
        var i = self.stack.items.len;
        while (i > 0) {
            i -= 1;
            const node = self.doc.get(self.stack.items[i]);
            if (node.kind == .element and node.namespace == .html and std.mem.eql(u8, node.tag, tag)) {
                return true;
            }
            if (isScopeBoundary(node, kind)) return false;
        }
        return false;
    }

    fn hasNodeInDefaultScope(self: *Builder, target_id: NodeId) bool {
        var i = self.stack.items.len;
        while (i > 0) {
            i -= 1;
            const id = self.stack.items[i];
            if (id == target_id) return true;
            if (isScopeBoundary(self.doc.get(id), .default)) return false;
        }
        return false;
    }

    fn hasHeadingInScope(self: *Builder) bool {
        var i = self.stack.items.len;
        while (i > 0) {
            i -= 1;
            const node = self.doc.get(self.stack.items[i]);
            if (node.kind == .element and node.namespace == .html and isHeadingTag(node.tag)) {
                return true;
            }
            if (isScopeBoundary(node, .default)) return false;
        }
        return false;
    }

    fn popUntilHtml(self: *Builder, tag: []const u8) void {
        while (self.stack.items.len > 0) {
            const popped = self.stack.pop().?;
            if (self.doc.isElementInNs(popped, .html, tag)) return;
        }
    }

    fn generateImpliedEndTags(self: *Builder, except: ?[]const u8) void {
        while (self.stack.items.len > 0) {
            const node = self.doc.get(self.current());
            if (node.kind == .element and node.namespace == .html and isImpliedEndTag(node.tag)) {
                if (except) |ex| {
                    if (std.mem.eql(u8, node.tag, ex)) return;
                }
                _ = self.stack.pop();
            } else {
                return;
            }
        }
    }

    fn generateImpliedEndTagsThoroughly(self: *Builder) void {
        while (self.stack.items.len > 0) {
            const node = self.doc.get(self.current());
            if (node.kind == .element and node.namespace == .html and isImpliedEndTagThorough(node.tag)) {
                _ = self.stack.pop();
            } else {
                return;
            }
        }
    }

    fn closePElement(self: *Builder) void {
        self.generateImpliedEndTags("p");
        self.popUntilHtml("p");
    }

    fn clearStackBackToTableContext(self: *Builder) void {
        while (self.stack.items.len > 0) {
            const node = self.doc.get(self.current());
            if (node.kind == .element and node.namespace == .html and
                (std.mem.eql(u8, node.tag, "table") or
                    std.mem.eql(u8, node.tag, "template") or
                    std.mem.eql(u8, node.tag, "html")))
            {
                return;
            }
            _ = self.stack.pop();
        }
    }

    fn clearStackBackToTableBodyContext(self: *Builder) void {
        while (self.stack.items.len > 0) {
            const node = self.doc.get(self.current());
            if (node.kind == .element and node.namespace == .html and
                (isTableSection(node.tag) or
                    std.mem.eql(u8, node.tag, "template") or
                    std.mem.eql(u8, node.tag, "html")))
            {
                return;
            }
            _ = self.stack.pop();
        }
    }

    fn clearStackBackToTableRowContext(self: *Builder) void {
        while (self.stack.items.len > 0) {
            const node = self.doc.get(self.current());
            if (node.kind == .element and node.namespace == .html and
                (std.mem.eql(u8, node.tag, "tr") or
                    std.mem.eql(u8, node.tag, "template") or
                    std.mem.eql(u8, node.tag, "html")))
            {
                return;
            }
            _ = self.stack.pop();
        }
    }

    fn resetInsertionModeAppropriately(self: *Builder) void {
        if (self.stack.items.len == 0) {
            self.mode = .in_body;
            return;
        }
        var idx = self.stack.items.len;
        while (idx > 0) {
            idx -= 1;
            const last = idx == 0;
            const node_id = if (last and self.fragment_context != none)
                self.fragment_context
            else
                self.stack.items[idx];
            const node = self.doc.get(node_id);
            if (node.kind == .element and node.namespace == .html) {
                if (std.mem.eql(u8, node.tag, "select")) {
                    var anc = idx;
                    while (anc > 0) {
                        anc -= 1;
                        const an = self.doc.get(self.stack.items[anc]);
                        if (an.namespace == .html and std.mem.eql(u8, an.tag, "template")) break;
                        if (an.namespace == .html and std.mem.eql(u8, an.tag, "table")) {
                            self.mode = .in_select_in_table;
                            return;
                        }
                    }
                    self.mode = .in_select;
                    return;
                }
                if ((std.mem.eql(u8, node.tag, "td") or std.mem.eql(u8, node.tag, "th")) and !last) {
                    self.mode = .in_cell;
                    return;
                }
                if (std.mem.eql(u8, node.tag, "tr")) {
                    self.mode = .in_row;
                    return;
                }
                if (isTableSection(node.tag)) {
                    self.mode = .in_table_body;
                    return;
                }
                if (std.mem.eql(u8, node.tag, "caption")) {
                    self.mode = .in_caption;
                    return;
                }
                if (std.mem.eql(u8, node.tag, "colgroup")) {
                    self.mode = .in_column_group;
                    return;
                }
                if (std.mem.eql(u8, node.tag, "table")) {
                    self.mode = .in_table;
                    return;
                }
                if (std.mem.eql(u8, node.tag, "template")) {
                    if (self.template_modes.items.len > 0) {
                        self.mode = self.template_modes.items[self.template_modes.items.len - 1];
                    } else {
                        self.mode = .in_template;
                    }
                    return;
                }
                if (std.mem.eql(u8, node.tag, "head") and !last) {
                    self.mode = .in_head;
                    return;
                }
                if (std.mem.eql(u8, node.tag, "body")) {
                    self.mode = .in_body;
                    return;
                }
                if (std.mem.eql(u8, node.tag, "frameset")) {
                    self.mode = .in_frameset;
                    return;
                }
                if (std.mem.eql(u8, node.tag, "html")) {
                    self.mode = if (self.doc.head_id == none) .before_head else .after_head;
                    return;
                }
            }
            if (last) {
                self.mode = .in_body;
                return;
            }
        }
    }

    fn appropriateInsertionLocation(self: *Builder, override_target: ?NodeId) InsertLocation {
        const target = override_target orelse self.current();
        if (target == self.doc.root) {
            return .{ .parent = self.doc.root };
        }
        const target_node = self.doc.get(target);
        if (self.foster_parenting and target_node.kind == .element and target_node.namespace == .html and
            (std.mem.eql(u8, target_node.tag, "table") or
                isTableSection(target_node.tag) or
                std.mem.eql(u8, target_node.tag, "tr")))
        {
            const last_template_idx = self.findOpenHtmlIndex("template");
            const last_table_idx = self.findOpenHtmlIndex("table");
            if (last_template_idx != null and (last_table_idx == null or last_template_idx.? > last_table_idx.?)) {
                const tmpl_id = self.stack.items[last_template_idx.?];
                const parent = self.doc.templateContent(tmpl_id) orelse tmpl_id;
                return .{ .parent = parent };
            }
            if (last_table_idx == null) {
                const first = if (self.stack.items.len > 0) self.stack.items[0] else self.doc.root;
                return .{ .parent = first };
            }
            const table_id = self.stack.items[last_table_idx.?];
            const table_parent = self.doc.get(table_id).parent;
            if (table_parent != none) {
                return .{ .parent = table_parent, .before = table_id };
            }
            if (last_table_idx.? > 0) {
                const prev_id = self.stack.items[last_table_idx.? - 1];
                const parent = self.doc.templateContent(prev_id) orelse prev_id;
                return .{ .parent = parent };
            }
            return .{ .parent = self.doc.root };
        }

        if (target_node.kind == .element and target_node.namespace == .html and
            target_node.template_content != none)
        {
            return .{ .parent = target_node.template_content };
        }
        return .{ .parent = target };
    }

    fn insertNodeAt(self: *Builder, loc: InsertLocation, child_id: NodeId) void {
        if (loc.before != none) {
            self.doc.insertBefore(loc.parent, child_id, loc.before);
        } else {
            self.doc.appendChild(loc.parent, child_id);
        }
    }

    fn insertTextAt(self: *Builder, loc: InsertLocation, data: []const u8) Error!void {
        if (data.len == 0) return;
        if (loc.parent == self.doc.root) return;
        const prev_id = if (loc.before != none)
            self.doc.get(loc.before).prev_sibling
        else
            self.doc.get(loc.parent).last_child;

        if (prev_id != none) {
            const prev_node = self.doc.getMut(prev_id);
            if (prev_node.kind == .text) {
                const merged = try self.arenaAlloc().alloc(u8, prev_node.text.len + data.len);
                @memcpy(merged[0..prev_node.text.len], prev_node.text);
                @memcpy(merged[prev_node.text.len..], data);
                prev_node.text = merged;
                return;
            }
        }

        const owned = try self.arenaAlloc().dupe(u8, data);
        const id = try self.createNode(.{ .kind = .text, .text = owned });
        self.insertNodeAt(loc, id);
    }

    fn insertCommentAt(self: *Builder, loc: InsertLocation, data: []const u8) Error!void {
        const id = try self.createNode(.{ .kind = .comment, .text = data });
        self.insertNodeAt(loc, id);
    }

    fn parseShadowRootModeAttr(attrs: []const tokenizer.Attribute) ?ShadowRootMode {
        for (attrs) |a| {
            if (std.mem.eql(u8, a.name, "shadowrootmode")) {
                if (std.ascii.eqlIgnoreCase(a.value, "open")) return .open;
                if (std.ascii.eqlIgnoreCase(a.value, "closed")) return .closed;
                return null;
            }
        }
        return null;
    }

    fn hasAttrInSlice(attrs: []const tokenizer.Attribute, name: []const u8) bool {
        for (attrs) |a| {
            if (std.mem.eql(u8, a.name, name)) return true;
        }
        return false;
    }

    fn closeTemplateElement(self: *Builder) void {
        while (self.stack.items.len > 0) {
            const popped = self.stack.pop().?;
            if (self.doc.isElementInNs(popped, .html, "template")) {
                const tmpl = self.doc.getMut(popped);
                if (tmpl.is_declarative_shadow) {
                    tmpl.is_declarative_shadow = false;
                    tmpl.template_content = none;
                    if (self.shadow_depth > 0) self.shadow_depth -= 1;
                    self.doc.detachNode(popped);
                }
                return;
            }
        }
    }

    fn insertHtmlElement(self: *Builder, tag: []const u8, attrs: []tokenizer.Attribute, self_closing: bool) Error!NodeId {
        const loc = self.appropriateInsertionLocation(null);
        var template_frag: NodeId = none;
        var is_dsd = false;
        if (std.mem.eql(u8, tag, "template")) {
            if (parseShadowRootModeAttr(attrs)) |sr_mode| {
                const host_id = loc.parent;
                const host_valid = host_id != none and host_id < self.doc.nodes.items.len and blk: {
                    const host = self.doc.get(host_id);
                    break :blk host.kind == .element and
                        host.namespace == .html and
                        host.shadow_root == none and
                        isValidShadowHostTag(host.tag);
                };
                if (host_valid) {
                    if (self.shadow_depth >= self.limits.max_shadow_depth) {
                        return error.MaxShadowDepthExceeded;
                    }
                    const sr_id = try self.createNode(.{
                        .kind = .shadow_root,
                        .shadow_host = host_id,
                        .shadow_mode = sr_mode,
                        .shadow_delegates_focus = hasAttrInSlice(attrs, "shadowrootdelegatesfocus"),
                        .shadow_clonable = hasAttrInSlice(attrs, "shadowrootclonable"),
                        .shadow_serializable = hasAttrInSlice(attrs, "shadowrootserializable"),
                    });
                    self.doc.getMut(host_id).shadow_root = sr_id;
                    template_frag = sr_id;
                    is_dsd = true;
                    self.shadow_depth += 1;
                } else {
                    template_frag = try self.createNode(.{ .kind = .document_fragment });
                }
            } else {
                template_frag = try self.createNode(.{ .kind = .document_fragment });
            }
        }
        const id = try self.createNode(.{
            .kind = .element,
            .namespace = .html,
            .tag = tag,
            .attrs = attrs,
            .self_closing = self_closing,
            .template_content = template_frag,
            .is_declarative_shadow = is_dsd,
        });
        self.insertNodeAt(loc, id);
        try self.pushStack(id);
        return id;
    }

    fn insertHtmlVoidElement(self: *Builder, tag: []const u8, attrs: []tokenizer.Attribute, self_closing: bool) Error!NodeId {
        const loc = self.appropriateInsertionLocation(null);
        const id = try self.createNode(.{
            .kind = .element,
            .namespace = .html,
            .tag = tag,
            .attrs = attrs,
            .self_closing = self_closing,
        });
        self.insertNodeAt(loc, id);
        return id;
    }

    fn insertImplicitHtml(self: *Builder, tag_lit: []const u8) Error!NodeId {
        const dup = try self.arenaAlloc().dupe(u8, tag_lit);
        return try self.insertHtmlElement(dup, &.{}, false);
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

    fn mergeMissingAttrs(self: *Builder, target_id: NodeId, new_attrs: []const tokenizer.Attribute) Error!void {
        if (new_attrs.len == 0) return;
        const existing = self.doc.get(target_id).attrs;
        var extra_count: usize = 0;
        for (new_attrs) |na| {
            if (!self.doc.hasAttr(target_id, na.name)) extra_count += 1;
        }
        if (extra_count == 0) return;
        const merged = try self.arenaAlloc().alloc(tokenizer.Attribute, existing.len + extra_count);
        @memcpy(merged[0..existing.len], existing);
        var idx = existing.len;
        for (new_attrs) |na| {
            if (!self.doc.hasAttr(target_id, na.name)) {
                merged[idx] = na;
                idx += 1;
            }
        }
        self.doc.getMut(target_id).attrs = merged;
    }

    // ---- Active Formatting Elements & Adoption Agency Algorithm ----

    fn pushActiveFormattingMarker(self: *Builder) Error!void {
        try self.active_formatting.append(self.arenaAlloc(), .marker);
    }

    fn pushActiveFormattingElement(self: *Builder, node_id: NodeId, tag: []const u8, attrs: []tokenizer.Attribute) Error!void {
        var match_count: usize = 0;
        var earliest_match: ?usize = null;
        var i = self.active_formatting.items.len;
        while (i > 0) {
            i -= 1;
            switch (self.active_formatting.items[i]) {
                .marker => break,
                .element => |el| {
                    if (std.mem.eql(u8, el.tag, tag) and attrsEqual(el.attrs, attrs)) {
                        match_count += 1;
                        earliest_match = i;
                    }
                },
            }
        }
        if (match_count >= 3) {
            if (earliest_match) |rm_idx| {
                _ = self.active_formatting.orderedRemove(rm_idx);
            }
        }

        if (self.active_formatting.items.len >= self.limits.max_active_formatting) {
            var evict_idx: usize = 0;
            for (self.active_formatting.items, 0..) |entry, idx| {
                if (entry == .element) {
                    evict_idx = idx;
                    break;
                }
            }
            _ = self.active_formatting.orderedRemove(evict_idx);
        }

        try self.active_formatting.append(self.arenaAlloc(), .{
            .element = .{
                .node_id = node_id,
                .tag = tag,
                .attrs = attrs,
            },
        });
    }

    fn clearActiveFormattingToLastMarker(self: *Builder) void {
        while (self.active_formatting.items.len > 0) {
            const entry = self.active_formatting.pop().?;
            if (entry == .marker) return;
        }
    }

    fn findActiveFormattingTag(self: *Builder, tag: []const u8) ?usize {
        var i = self.active_formatting.items.len;
        while (i > 0) {
            i -= 1;
            switch (self.active_formatting.items[i]) {
                .marker => return null,
                .element => |el| {
                    if (std.mem.eql(u8, el.tag, tag)) return i;
                },
            }
        }
        return null;
    }

    fn findActiveFormattingNode(self: *Builder, node_id: NodeId) ?usize {
        var i = self.active_formatting.items.len;
        while (i > 0) {
            i -= 1;
            switch (self.active_formatting.items[i]) {
                .marker => {},
                .element => |el| {
                    if (el.node_id == node_id) return i;
                },
            }
        }
        return null;
    }

    fn reconstructActiveFormattingElements(self: *Builder) Error!void {
        if (self.active_formatting.items.len == 0) return;
        var entry_idx = self.active_formatting.items.len - 1;
        switch (self.active_formatting.items[entry_idx]) {
            .marker => return,
            .element => |el| {
                if (self.stackIndexOf(el.node_id) != null) return;
            },
        }

        while (entry_idx > 0) {
            const prev = self.active_formatting.items[entry_idx - 1];
            switch (prev) {
                .marker => break,
                .element => |el| {
                    if (self.stackIndexOf(el.node_id) != null) break;
                },
            }
            entry_idx -= 1;
        }

        while (entry_idx < self.active_formatting.items.len) : (entry_idx += 1) {
            switch (self.active_formatting.items[entry_idx]) {
                .marker => {},
                .element => |*el| {
                    const cloned_tag = try self.arenaAlloc().dupe(u8, el.tag);
                    const cloned_attrs = try self.cloneAttrs(el.attrs);
                    const new_id = try self.insertHtmlElement(cloned_tag, cloned_attrs, false);
                    el.node_id = new_id;
                    el.tag = cloned_tag;
                    el.attrs = cloned_attrs;
                },
            }
        }
    }

    fn runAdoptionAgency(self: *Builder, subject: []const u8) Error!void {
        if (self.currentIsHtml(subject) and self.findActiveFormattingNode(self.current()) == null) {
            _ = self.popStack();
            return;
        }

        var outer_loop: usize = 0;
        while (outer_loop < 8) : (outer_loop += 1) {
            const fe_af_idx = self.findActiveFormattingTag(subject) orelse {
                self.anyOtherEndTagInBody(subject);
                return;
            };
            const fe_data = self.active_formatting.items[fe_af_idx].element;
            const fe_id = fe_data.node_id;

            const fe_stack_idx = self.stackIndexOf(fe_id) orelse {
                _ = self.active_formatting.orderedRemove(fe_af_idx);
                return;
            };

            if (!self.hasNodeInDefaultScope(fe_id)) return;

            var fb_stack_idx: ?usize = null;
            var scan = fe_stack_idx + 1;
            while (scan < self.stack.items.len) : (scan += 1) {
                if (isSpecialElement(self.doc.get(self.stack.items[scan]))) {
                    fb_stack_idx = scan;
                    break;
                }
            }

            if (fb_stack_idx == null) {
                while (self.stack.items.len > fe_stack_idx) {
                    _ = self.stack.pop();
                }
                _ = self.active_formatting.orderedRemove(fe_af_idx);
                return;
            }

            const fb_idx = fb_stack_idx.?;
            const furthest_block = self.stack.items[fb_idx];
            const common_ancestor = if (fe_stack_idx > 0) self.stack.items[fe_stack_idx - 1] else self.doc.root;
            var bookmark: usize = fe_af_idx;

            var node_stack_idx = fb_idx;
            var last_node = furthest_block;
            var inner_loop: usize = 0;

            while (true) {
                inner_loop += 1;
                if (node_stack_idx == 0) break;
                node_stack_idx -= 1;
                var node_id = self.stack.items[node_stack_idx];
                if (node_id == fe_id) break;

                var node_af_idx = self.findActiveFormattingNode(node_id);
                if (inner_loop > 3) {
                    if (node_af_idx) |rm_idx| {
                        _ = self.active_formatting.orderedRemove(rm_idx);
                        if (rm_idx < bookmark) bookmark -= 1;
                        node_af_idx = null;
                    }
                }
                if (node_af_idx == null) {
                    _ = self.stack.orderedRemove(node_stack_idx);
                    continue;
                }

                const old_af = self.active_formatting.items[node_af_idx.?].element;
                const cloned_tag = try self.arenaAlloc().dupe(u8, old_af.tag);
                const cloned_attrs = try self.cloneAttrs(old_af.attrs);
                const new_el_id = try self.createNode(.{
                    .kind = .element,
                    .namespace = .html,
                    .tag = cloned_tag,
                    .attrs = cloned_attrs,
                });
                self.active_formatting.items[node_af_idx.?] = .{
                    .element = .{
                        .node_id = new_el_id,
                        .tag = cloned_tag,
                        .attrs = cloned_attrs,
                    },
                };
                self.stack.items[node_stack_idx] = new_el_id;
                node_id = new_el_id;

                if (last_node == furthest_block) {
                    bookmark = node_af_idx.? + 1;
                }

                self.doc.appendChild(node_id, last_node);
                last_node = node_id;
            }

            const ca_loc = self.appropriateInsertionLocation(common_ancestor);
            self.insertNodeAt(ca_loc, last_node);

            const new_fe_tag = try self.arenaAlloc().dupe(u8, fe_data.tag);
            const new_fe_attrs = try self.cloneAttrs(fe_data.attrs);
            const new_fe_id = try self.createNode(.{
                .kind = .element,
                .namespace = .html,
                .tag = new_fe_tag,
                .attrs = new_fe_attrs,
            });

            while (self.doc.get(furthest_block).first_child != none) {
                const ch = self.doc.get(furthest_block).first_child;
                self.doc.appendChild(new_fe_id, ch);
            }
            self.doc.appendChild(furthest_block, new_fe_id);

            if (self.findActiveFormattingNode(fe_id)) |cur_fe_af_idx| {
                _ = self.active_formatting.orderedRemove(cur_fe_af_idx);
                if (cur_fe_af_idx < bookmark) bookmark -= 1;
            }
            if (bookmark > self.active_formatting.items.len) {
                bookmark = self.active_formatting.items.len;
            }
            try self.active_formatting.insert(self.arenaAlloc(), bookmark, .{
                .element = .{
                    .node_id = new_fe_id,
                    .tag = new_fe_tag,
                    .attrs = new_fe_attrs,
                },
            });

            if (self.stackIndexOf(fe_id)) |cur_fe_s_idx| {
                _ = self.stack.orderedRemove(cur_fe_s_idx);
            }
            if (self.stackIndexOf(furthest_block)) |cur_fb_s_idx| {
                if (self.stack.items.len >= self.limits.max_depth) return error.MaxDepthExceeded;
                try self.stack.insert(self.arenaAlloc(), cur_fb_s_idx + 1, new_fe_id);
            }
        }
    }

    fn anyOtherEndTagInBody(self: *Builder, tag: []const u8) void {
        var idx = self.stack.items.len;
        while (idx > 0) {
            idx -= 1;
            const node_id = self.stack.items[idx];
            const node = self.doc.get(node_id);
            if (node.kind == .element and node.namespace == .html and std.mem.eql(u8, node.tag, tag)) {
                self.generateImpliedEndTags(tag);
                while (self.stack.items.len > 0) {
                    const popped = self.stack.pop().?;
                    if (popped == node_id) return;
                }
                return;
            }
            if (isSpecialElement(node)) return;
        }
    }

    // ---- Foreign Content Helpers ----

    fn adjustedCurrentNode(self: *Builder) ?NodeId {
        if (self.stack.items.len == 0) return null;
        if (self.fragment_context != none and self.stack.items.len == 1) {
            return self.fragment_context;
        }
        return self.stack.items[self.stack.items.len - 1];
    }

    fn shouldUseForeignContentRules(self: *Builder, tok: tokenizer.Token) bool {
        const cur_id = self.adjustedCurrentNode() orelse return false;
        const cur = self.doc.get(cur_id);
        if (cur.kind != .element or cur.namespace == .html) return false;
        if (tok == .eof) return false;

        if (cur.namespace == .mathml and foreign.isMathMlTextIntegrationPoint(.mathml, cur.tag)) {
            switch (tok) {
                .start_tag => |st| {
                    if (!std.mem.eql(u8, st.name, "mglyph") and !std.mem.eql(u8, st.name, "malignmark")) {
                        return false;
                    }
                },
                .text => return false,
                else => {},
            }
        }

        if (cur.namespace == .mathml and std.mem.eql(u8, cur.tag, "annotation-xml")) {
            if (tok == .start_tag and std.mem.eql(u8, tok.start_tag.name, "svg")) {
                return false;
            }
        }

        const encoding = if (cur.namespace == .mathml) self.doc.getAttr(cur_id, "encoding") else null;
        if (foreign.isHtmlIntegrationPoint(cur.namespace, cur.tag, encoding)) {
            switch (tok) {
                .start_tag, .text => return false,
                else => {},
            }
        }

        return true;
    }

    fn adjustForeignAttrs(self: *Builder, ns: Namespace, attrs: []tokenizer.Attribute) Error![]tokenizer.Attribute {
        if (attrs.len == 0) return attrs;
        const out = try self.arenaAlloc().alloc(tokenizer.Attribute, attrs.len);
        for (attrs, 0..) |a, i| {
            var name = a.name;
            if (ns == .svg) {
                name = foreign.adjustSvgAttrName(name);
            } else if (ns == .mathml) {
                name = foreign.adjustMathMlAttrName(name);
            }
            out[i] = .{
                .name = try self.arenaAlloc().dupe(u8, name),
                .value = a.value,
            };
        }
        return out;
    }

    fn processForeignToken(self: *Builder, tok: tokenizer.Token) Error!StepResult {
        switch (tok) {
            .text => |data| {
                if (!isWhitespaceOnly(data)) self.frameset_ok = false;
                try self.insertTextAt(self.appropriateInsertionLocation(null), data);
                return .done;
            },
            .comment => |data| {
                try self.insertCommentAt(self.appropriateInsertionLocation(null), data);
                return .done;
            },
            .doctype => return .done,
            .start_tag => |st| {
                var is_breakout = foreign.isHtmlBreakoutTag(st.name);
                if (!is_breakout and std.mem.eql(u8, st.name, "font")) {
                    for (st.attrs) |a| {
                        if (std.mem.eql(u8, a.name, "color") or
                            std.mem.eql(u8, a.name, "face") or
                            std.mem.eql(u8, a.name, "size"))
                        {
                            is_breakout = true;
                            break;
                        }
                    }
                }
                if (is_breakout and !(self.fragment_context != none and self.stack.items.len == 1)) {
                    while (self.stack.items.len > 0) {
                        const top_id = self.current();
                        const top = self.doc.get(top_id);
                        if (top.namespace == .html) break;
                        const enc = if (top.namespace == .mathml) self.doc.getAttr(top_id, "encoding") else null;
                        if (foreign.isHtmlIntegrationPoint(top.namespace, top.tag, enc)) break;
                        if (top.namespace == .mathml and foreign.isMathMlTextIntegrationPoint(.mathml, top.tag)) break;
                        _ = self.stack.pop();
                    }
                    return .reprocess;
                }

                const cur_ns = self.doc.get(self.adjustedCurrentNode() orelse self.current()).namespace;
                const adj_name = if (cur_ns == .svg) foreign.adjustSvgTagName(st.name) else st.name;
                const owned_name = try self.arenaAlloc().dupe(u8, adj_name);
                const adj_attrs = try self.adjustForeignAttrs(cur_ns, st.attrs);
                const loc = self.appropriateInsertionLocation(null);
                const id = try self.createNode(.{
                    .kind = .element,
                    .namespace = cur_ns,
                    .tag = owned_name,
                    .attrs = adj_attrs,
                    .self_closing = st.self_closing,
                });
                self.insertNodeAt(loc, id);
                if (!st.self_closing) {
                    try self.pushStack(id);
                }
                return .done;
            },
            .end_tag => |name| {
                if (self.stack.items.len == 0) return .done;
                const top = self.doc.get(self.current());
                if (top.namespace == .svg and std.mem.eql(u8, top.tag, "script") and std.mem.eql(u8, name, "script")) {
                    _ = self.stack.pop();
                    return .done;
                }
                var idx = self.stack.items.len;
                while (idx > 0) {
                    idx -= 1;
                    const node = self.doc.get(self.stack.items[idx]);
                    if (node.namespace == .html) {
                        return try self.processInMode(self.mode, tok, null);
                    }
                    if (std.ascii.eqlIgnoreCase(node.tag, name)) {
                        self.stack.items.len = idx;
                        return .done;
                    }
                }
                return .done;
            },
            .eof => return .done,
        }
    }

    // ---- Main Dispatcher ----

    fn processToken(self: *Builder, tok: tokenizer.Token, lex: *tokenizer.Tokenizer) Error!void {
        var reprocess_count: usize = 0;
        while (reprocess_count < 16) : (reprocess_count += 1) {
            const step = if (self.shouldUseForeignContentRules(tok))
                try self.processForeignToken(tok)
            else
                try self.processInMode(self.mode, tok, lex);
            if (step == .done) return;
        }
    }

    fn processInMode(self: *Builder, mode: InsertionMode, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        return switch (mode) {
            .initial => try self.modeInitial(tok),
            .before_html => try self.modeBeforeHtml(tok),
            .before_head => try self.modeBeforeHead(tok),
            .in_head => try self.modeInHead(tok, lex),
            .in_head_noscript => try self.modeInHeadNoscript(tok, lex),
            .after_head => try self.modeAfterHead(tok, lex),
            .in_body => try self.modeInBody(tok, lex),
            .text => try self.modeText(tok),
            .in_table => try self.modeInTable(tok, lex),
            .in_table_text => try self.modeInTableText(tok),
            .in_caption => try self.modeInCaption(tok, lex),
            .in_column_group => try self.modeInColumnGroup(tok, lex),
            .in_table_body => try self.modeInTableBody(tok, lex),
            .in_row => try self.modeInRow(tok, lex),
            .in_cell => try self.modeInCell(tok, lex),
            .in_select => try self.modeInSelect(tok, lex),
            .in_select_in_table => try self.modeInSelectInTable(tok, lex),
            .in_template => try self.modeInTemplate(tok, lex),
            .after_body => try self.modeAfterBody(tok, lex),
            .in_frameset => try self.modeInFrameset(tok),
            .after_frameset => try self.modeAfterFrameset(tok),
            .after_after_body => try self.modeAfterAfterBody(tok, lex),
            .after_after_frameset => try self.modeAfterAfterFrameset(tok),
        };
    }

    fn modeInitial(self: *Builder, tok: tokenizer.Token) Error!StepResult {
        switch (tok) {
            .text => |data| {
                if (isWhitespaceOnly(data)) return .done;
                self.mode = .before_html;
                return .reprocess;
            },
            .comment => |data| {
                try self.insertCommentAt(.{ .parent = self.doc.root }, data);
                return .done;
            },
            .doctype => |data| {
                const id = try self.createNode(.{ .kind = .doctype, .text = data });
                self.doc.appendChild(self.doc.root, id);
                self.mode = .before_html;
                return .done;
            },
            else => {
                self.mode = .before_html;
                return .reprocess;
            },
        }
    }

    fn modeBeforeHtml(self: *Builder, tok: tokenizer.Token) Error!StepResult {
        switch (tok) {
            .doctype => return .done,
            .comment => |data| {
                try self.insertCommentAt(.{ .parent = self.doc.root }, data);
                return .done;
            },
            .text => |data| {
                if (isWhitespaceOnly(data)) return .done;
            },
            .start_tag => |st| {
                if (std.mem.eql(u8, st.name, "html")) {
                    const id = try self.createNode(.{
                        .kind = .element,
                        .namespace = .html,
                        .tag = st.name,
                        .attrs = st.attrs,
                        .self_closing = st.self_closing,
                    });
                    self.doc.appendChild(self.doc.root, id);
                    self.doc.html_id = id;
                    try self.pushStack(id);
                    self.mode = .before_head;
                    return .done;
                }
            },
            .end_tag => |name| {
                if (!std.mem.eql(u8, name, "head") and
                    !std.mem.eql(u8, name, "body") and
                    !std.mem.eql(u8, name, "html") and
                    !std.mem.eql(u8, name, "br"))
                {
                    return .done;
                }
            },
            .eof => {},
        }
        const html_tag = try self.arenaAlloc().dupe(u8, "html");
        const id = try self.createNode(.{ .kind = .element, .namespace = .html, .tag = html_tag });
        self.doc.appendChild(self.doc.root, id);
        self.doc.html_id = id;
        try self.pushStack(id);
        self.mode = .before_head;
        return .reprocess;
    }

    fn modeBeforeHead(self: *Builder, tok: tokenizer.Token) Error!StepResult {
        switch (tok) {
            .text => |data| {
                if (isWhitespaceOnly(data)) return .done;
            },
            .comment => |data| {
                try self.insertCommentAt(self.appropriateInsertionLocation(null), data);
                return .done;
            },
            .doctype => return .done,
            .start_tag => |st| {
                if (std.mem.eql(u8, st.name, "html")) {
                    try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                    return .done;
                }
                if (std.mem.eql(u8, st.name, "head")) {
                    const id = try self.insertHtmlElement(st.name, st.attrs, st.self_closing);
                    self.doc.head_id = id;
                    self.mode = .in_head;
                    return .done;
                }
            },
            .end_tag => |name| {
                if (!std.mem.eql(u8, name, "head") and
                    !std.mem.eql(u8, name, "body") and
                    !std.mem.eql(u8, name, "html") and
                    !std.mem.eql(u8, name, "br"))
                {
                    return .done;
                }
            },
            .eof => {},
        }
        const id = try self.insertImplicitHtml("head");
        self.doc.head_id = id;
        self.mode = .in_head;
        return .reprocess;
    }

    fn modeInHead(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        switch (tok) {
            .text => |data| {
                if (isWhitespaceOnly(data)) {
                    try self.insertTextAt(self.appropriateInsertionLocation(null), data);
                    return .done;
                }
            },
            .comment => |data| {
                try self.insertCommentAt(self.appropriateInsertionLocation(null), data);
                return .done;
            },
            .doctype => return .done,
            .start_tag => |st| {
                const tag = st.name;
                if (std.mem.eql(u8, tag, "html")) {
                    if (self.doc.html_id != none) try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                    return .done;
                }
                if (std.mem.eql(u8, tag, "base") or std.mem.eql(u8, tag, "basefont") or
                    std.mem.eql(u8, tag, "bgsound") or std.mem.eql(u8, tag, "link") or
                    std.mem.eql(u8, tag, "meta"))
                {
                    _ = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                    return .done;
                }
                if (std.mem.eql(u8, tag, "title")) {
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    if (lex) |l| l.setContentMode(.rcdata, tag);
                    self.original_mode = self.mode;
                    self.mode = .text;
                    return .done;
                }
                if (std.mem.eql(u8, tag, "noframes") or std.mem.eql(u8, tag, "style")) {
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    if (lex) |l| l.setContentMode(.rawtext, tag);
                    self.original_mode = self.mode;
                    self.mode = .text;
                    return .done;
                }
                if (std.mem.eql(u8, tag, "noscript")) {
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    self.mode = .in_head_noscript;
                    return .done;
                }
                if (std.mem.eql(u8, tag, "script")) {
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    if (lex) |l| l.setContentMode(.rawtext, tag);
                    self.original_mode = self.mode;
                    self.mode = .text;
                    return .done;
                }
                if (std.mem.eql(u8, tag, "template")) {
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    try self.pushActiveFormattingMarker();
                    self.frameset_ok = false;
                    self.mode = .in_template;
                    try self.template_modes.append(self.arenaAlloc(), .in_template);
                    return .done;
                }
                if (std.mem.eql(u8, tag, "head")) return .done;
            },
            .end_tag => |name| {
                if (std.mem.eql(u8, name, "head")) {
                    _ = self.popStack();
                    self.mode = .after_head;
                    return .done;
                }
                if (std.mem.eql(u8, name, "template")) {
                    if (self.findOpenHtmlIndex("template") == null) return .done;
                    self.generateImpliedEndTagsThoroughly();
                    self.closeTemplateElement();
                    self.clearActiveFormattingToLastMarker();
                    if (self.template_modes.items.len > 0) _ = self.template_modes.pop();
                    self.resetInsertionModeAppropriately();
                    return .done;
                }
                if (!std.mem.eql(u8, name, "body") and !std.mem.eql(u8, name, "html") and !std.mem.eql(u8, name, "br")) {
                    return .done;
                }
            },
            .eof => {},
        }
        _ = self.popStack();
        self.mode = .after_head;
        return .reprocess;
    }

    fn modeInHeadNoscript(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        switch (tok) {
            .doctype => return .done,
            .start_tag => |st| {
                if (std.mem.eql(u8, st.name, "html")) {
                    if (self.doc.html_id != none) try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                    return .done;
                }
                if (std.mem.eql(u8, st.name, "basefont") or std.mem.eql(u8, st.name, "bgsound") or
                    std.mem.eql(u8, st.name, "link") or std.mem.eql(u8, st.name, "meta") or
                    std.mem.eql(u8, st.name, "noframes") or std.mem.eql(u8, st.name, "style"))
                {
                    return try self.modeInHead(tok, lex);
                }
                if (std.mem.eql(u8, st.name, "head") or std.mem.eql(u8, st.name, "noscript")) return .done;
            },
            .end_tag => |name| {
                if (std.mem.eql(u8, name, "noscript")) {
                    _ = self.popStack();
                    self.mode = .in_head;
                    return .done;
                }
                if (!std.mem.eql(u8, name, "br")) return .done;
            },
            .text => |data| {
                if (isWhitespaceOnly(data)) return try self.modeInHead(tok, lex);
            },
            .comment => return try self.modeInHead(tok, lex),
            .eof => {},
        }
        _ = self.popStack();
        self.mode = .in_head;
        return .reprocess;
    }

    fn modeAfterHead(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        switch (tok) {
            .text => |data| {
                if (isWhitespaceOnly(data)) {
                    try self.insertTextAt(self.appropriateInsertionLocation(null), data);
                    return .done;
                }
            },
            .comment => |data| {
                try self.insertCommentAt(self.appropriateInsertionLocation(null), data);
                return .done;
            },
            .doctype => return .done,
            .start_tag => |st| {
                const tag = st.name;
                if (std.mem.eql(u8, tag, "html")) {
                    if (self.doc.html_id != none) try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                    return .done;
                }
                if (std.mem.eql(u8, tag, "body")) {
                    const id = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    self.doc.body_id = id;
                    self.frameset_ok = false;
                    self.mode = .in_body;
                    return .done;
                }
                if (std.mem.eql(u8, tag, "frameset")) {
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    self.mode = .in_frameset;
                    return .done;
                }
                if (std.mem.eql(u8, tag, "base") or std.mem.eql(u8, tag, "basefont") or
                    std.mem.eql(u8, tag, "bgsound") or std.mem.eql(u8, tag, "link") or
                    std.mem.eql(u8, tag, "meta") or std.mem.eql(u8, tag, "noframes") or
                    std.mem.eql(u8, tag, "script") or std.mem.eql(u8, tag, "style") or
                    std.mem.eql(u8, tag, "template") or std.mem.eql(u8, tag, "title"))
                {
                    if (self.doc.head_id != none) {
                        try self.pushStack(self.doc.head_id);
                        const res = try self.modeInHead(tok, lex);
                        if (self.stackIndexOf(self.doc.head_id)) |hidx| {
                            _ = self.stack.orderedRemove(hidx);
                        }
                        return res;
                    }
                }
                if (std.mem.eql(u8, tag, "head")) return .done;
            },
            .end_tag => |name| {
                if (std.mem.eql(u8, name, "template")) {
                    return try self.modeInHead(tok, lex);
                }
                if (!std.mem.eql(u8, name, "body") and !std.mem.eql(u8, name, "html") and !std.mem.eql(u8, name, "br")) {
                    return .done;
                }
            },
            .eof => {},
        }
        const id = try self.insertImplicitHtml("body");
        self.doc.body_id = id;
        self.mode = .in_body;
        return .reprocess;
    }

    fn modeText(self: *Builder, tok: tokenizer.Token) Error!StepResult {
        switch (tok) {
            .text => |data| {
                try self.insertTextAt(self.appropriateInsertionLocation(null), data);
                return .done;
            },
            .end_tag => {
                _ = self.popStack();
                self.mode = self.original_mode;
                return .done;
            },
            .eof => {
                _ = self.popStack();
                self.mode = self.original_mode;
                return .reprocess;
            },
            else => {
                _ = self.popStack();
                self.mode = self.original_mode;
                return .reprocess;
            },
        }
    }

    fn modeInBody(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        switch (tok) {
            .text => |data| {
                try self.reconstructActiveFormattingElements();
                try self.insertTextAt(self.appropriateInsertionLocation(null), data);
                if (!isWhitespaceOnly(data)) self.frameset_ok = false;
                return .done;
            },
            .comment => |data| {
                try self.insertCommentAt(self.appropriateInsertionLocation(null), data);
                return .done;
            },
            .doctype => return .done,
            .eof => {
                if (self.template_modes.items.len > 0) {
                    return try self.modeInTemplate(tok, lex);
                }
                return .done;
            },
            .start_tag => |st| {
                const tag = st.name;

                if (std.mem.eql(u8, tag, "html")) {
                    if (self.findOpenHtmlIndex("template") == null and self.doc.html_id != none) {
                        try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                    }
                    return .done;
                }
                if (std.mem.eql(u8, tag, "base") or std.mem.eql(u8, tag, "basefont") or
                    std.mem.eql(u8, tag, "bgsound") or std.mem.eql(u8, tag, "link") or
                    std.mem.eql(u8, tag, "meta") or std.mem.eql(u8, tag, "noframes") or
                    std.mem.eql(u8, tag, "script") or std.mem.eql(u8, tag, "style") or
                    std.mem.eql(u8, tag, "template") or std.mem.eql(u8, tag, "title"))
                {
                    return try self.modeInHead(tok, lex);
                }
                if (std.mem.eql(u8, tag, "body")) {
                    if (self.findOpenHtmlIndex("template") == null and self.doc.body_id != none) {
                        self.frameset_ok = false;
                        try self.mergeMissingAttrs(self.doc.body_id, st.attrs);
                    }
                    return .done;
                }

                if (std.mem.eql(u8, tag, "address") or std.mem.eql(u8, tag, "article") or
                    std.mem.eql(u8, tag, "aside") or std.mem.eql(u8, tag, "blockquote") or
                    std.mem.eql(u8, tag, "center") or std.mem.eql(u8, tag, "details") or
                    std.mem.eql(u8, tag, "dialog") or std.mem.eql(u8, tag, "dir") or
                    std.mem.eql(u8, tag, "div") or std.mem.eql(u8, tag, "dl") or
                    std.mem.eql(u8, tag, "fieldset") or std.mem.eql(u8, tag, "figcaption") or
                    std.mem.eql(u8, tag, "figure") or std.mem.eql(u8, tag, "footer") or
                    std.mem.eql(u8, tag, "header") or std.mem.eql(u8, tag, "hgroup") or
                    std.mem.eql(u8, tag, "main") or std.mem.eql(u8, tag, "menu") or
                    std.mem.eql(u8, tag, "nav") or std.mem.eql(u8, tag, "ol") or
                    std.mem.eql(u8, tag, "p") or std.mem.eql(u8, tag, "search") or
                    std.mem.eql(u8, tag, "section") or std.mem.eql(u8, tag, "summary") or
                    std.mem.eql(u8, tag, "ul"))
                {
                    if (self.hasInScope("p", .button)) self.closePElement();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    return .done;
                }

                if (isHeadingTag(tag)) {
                    if (self.hasInScope("p", .button)) self.closePElement();
                    const cur = self.doc.get(self.current());
                    if (cur.kind == .element and cur.namespace == .html and isHeadingTag(cur.tag)) {
                        _ = self.popStack();
                    }
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    return .done;
                }

                if (std.mem.eql(u8, tag, "pre") or std.mem.eql(u8, tag, "listing")) {
                    if (self.hasInScope("p", .button)) self.closePElement();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    self.frameset_ok = false;
                    return .done;
                }

                if (std.mem.eql(u8, tag, "form")) {
                    const has_template = self.findOpenHtmlIndex("template") != null;
                    if (self.form_id != none and !has_template) return .done;
                    if (self.hasInScope("p", .button)) self.closePElement();
                    const id = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    if (!has_template) self.form_id = id;
                    return .done;
                }

                if (std.mem.eql(u8, tag, "li")) {
                    self.frameset_ok = false;
                    var idx = self.stack.items.len;
                    while (idx > 0) {
                        idx -= 1;
                        const node = self.doc.get(self.stack.items[idx]);
                        if (node.namespace == .html and std.mem.eql(u8, node.tag, "li")) {
                            self.generateImpliedEndTags("li");
                            self.popUntilHtml("li");
                            break;
                        }
                        if (isSpecialElement(node) and
                            !(node.namespace == .html and (std.mem.eql(u8, node.tag, "address") or
                                std.mem.eql(u8, node.tag, "div") or
                                std.mem.eql(u8, node.tag, "p"))))
                        {
                            break;
                        }
                    }
                    if (self.hasInScope("p", .button)) self.closePElement();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    return .done;
                }

                if (std.mem.eql(u8, tag, "dd") or std.mem.eql(u8, tag, "dt")) {
                    self.frameset_ok = false;
                    var idx = self.stack.items.len;
                    while (idx > 0) {
                        idx -= 1;
                        const node = self.doc.get(self.stack.items[idx]);
                        if (node.namespace == .html and (std.mem.eql(u8, node.tag, "dd") or std.mem.eql(u8, node.tag, "dt"))) {
                            self.generateImpliedEndTags(node.tag);
                            self.popUntilHtml(node.tag);
                            break;
                        }
                        if (isSpecialElement(node) and
                            !(node.namespace == .html and (std.mem.eql(u8, node.tag, "address") or
                                std.mem.eql(u8, node.tag, "div") or
                                std.mem.eql(u8, node.tag, "p"))))
                        {
                            break;
                        }
                    }
                    if (self.hasInScope("p", .button)) self.closePElement();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    return .done;
                }

                if (std.mem.eql(u8, tag, "button")) {
                    if (self.hasInScope("button", .default)) {
                        self.generateImpliedEndTags(null);
                        self.popUntilHtml("button");
                    }
                    try self.reconstructActiveFormattingElements();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    self.frameset_ok = false;
                    return .done;
                }

                if (std.mem.eql(u8, tag, "a")) {
                    if (self.findActiveFormattingTag("a")) |a_idx| {
                        const old_a = self.active_formatting.items[a_idx].element.node_id;
                        try self.runAdoptionAgency("a");
                        if (self.findActiveFormattingNode(old_a)) |rem_idx| {
                            _ = self.active_formatting.orderedRemove(rem_idx);
                        }
                        if (self.stackIndexOf(old_a)) |s_idx| {
                            _ = self.stack.orderedRemove(s_idx);
                        }
                    }
                    try self.reconstructActiveFormattingElements();
                    const id = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    try self.pushActiveFormattingElement(id, tag, st.attrs);
                    return .done;
                }

                if (std.mem.eql(u8, tag, "nobr")) {
                    try self.reconstructActiveFormattingElements();
                    if (self.hasInScope("nobr", .default)) {
                        try self.runAdoptionAgency("nobr");
                        try self.reconstructActiveFormattingElements();
                    }
                    const id = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    try self.pushActiveFormattingElement(id, tag, st.attrs);
                    return .done;
                }

                if (isFormattingTag(tag)) {
                    try self.reconstructActiveFormattingElements();
                    const id = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    try self.pushActiveFormattingElement(id, tag, st.attrs);
                    return .done;
                }

                if (std.mem.eql(u8, tag, "applet") or std.mem.eql(u8, tag, "marquee") or std.mem.eql(u8, tag, "object")) {
                    try self.reconstructActiveFormattingElements();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    try self.pushActiveFormattingMarker();
                    self.frameset_ok = false;
                    return .done;
                }

                if (std.mem.eql(u8, tag, "table")) {
                    if (self.hasInScope("p", .button)) self.closePElement();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    self.frameset_ok = false;
                    self.mode = .in_table;
                    return .done;
                }

                if (std.mem.eql(u8, tag, "area") or std.mem.eql(u8, tag, "br") or
                    std.mem.eql(u8, tag, "embed") or std.mem.eql(u8, tag, "img") or
                    std.mem.eql(u8, tag, "keygen") or std.mem.eql(u8, tag, "wbr"))
                {
                    try self.reconstructActiveFormattingElements();
                    _ = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                    self.frameset_ok = false;
                    return .done;
                }

                if (std.mem.eql(u8, tag, "input")) {
                    try self.reconstructActiveFormattingElements();
                    const id = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                    const is_hidden = if (self.doc.getAttr(id, "type")) |t| std.ascii.eqlIgnoreCase(t, "hidden") else false;
                    if (!is_hidden) self.frameset_ok = false;
                    return .done;
                }

                if (std.mem.eql(u8, tag, "param") or std.mem.eql(u8, tag, "source") or std.mem.eql(u8, tag, "track")) {
                    _ = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                    return .done;
                }

                if (std.mem.eql(u8, tag, "hr")) {
                    if (self.hasInScope("p", .button)) self.closePElement();
                    _ = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                    self.frameset_ok = false;
                    return .done;
                }

                if (std.mem.eql(u8, tag, "textarea")) {
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    if (lex) |l| l.setContentMode(.rcdata, tag);
                    self.original_mode = self.mode;
                    self.frameset_ok = false;
                    self.mode = .text;
                    return .done;
                }

                if (std.mem.eql(u8, tag, "plaintext")) {
                    if (self.hasInScope("p", .button)) self.closePElement();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    if (lex) |l| l.setContentMode(.plaintext, tag);
                    self.frameset_ok = false;
                    return .done;
                }

                if (std.mem.eql(u8, tag, "xmp") or std.mem.eql(u8, tag, "iframe") or
                    std.mem.eql(u8, tag, "noembed") or std.mem.eql(u8, tag, "noscript"))
                {
                    if (std.mem.eql(u8, tag, "xmp")) {
                        if (self.hasInScope("p", .button)) self.closePElement();
                        try self.reconstructActiveFormattingElements();
                    }
                    self.frameset_ok = false;
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    if (lex) |l| {
                        if (tokenizer.isRawtextTag(tag)) l.setContentMode(.rawtext, tag);
                    }
                    self.original_mode = self.mode;
                    self.mode = .text;
                    return .done;
                }

                if (std.mem.eql(u8, tag, "select")) {
                    try self.reconstructActiveFormattingElements();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    self.frameset_ok = false;
                    if (self.mode == .in_table or self.mode == .in_caption or
                        self.mode == .in_table_body or self.mode == .in_row or self.mode == .in_cell)
                    {
                        self.mode = .in_select_in_table;
                    } else {
                        self.mode = .in_select;
                    }
                    return .done;
                }

                if (std.mem.eql(u8, tag, "optgroup") or std.mem.eql(u8, tag, "option")) {
                    if (self.currentIsHtml("option")) _ = self.popStack();
                    try self.reconstructActiveFormattingElements();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    return .done;
                }

                if (std.mem.eql(u8, tag, "rb") or std.mem.eql(u8, tag, "rtc")) {
                    if (self.hasInScope("ruby", .default)) self.generateImpliedEndTags(null);
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    return .done;
                }

                if (std.mem.eql(u8, tag, "rp") or std.mem.eql(u8, tag, "rt")) {
                    if (self.hasInScope("ruby", .default)) self.generateImpliedEndTags("rtc");
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    return .done;
                }

                if (std.mem.eql(u8, tag, "math")) {
                    try self.reconstructActiveFormattingElements();
                    const adj_attrs = try self.adjustForeignAttrs(.mathml, st.attrs);
                    const loc = self.appropriateInsertionLocation(null);
                    const id = try self.createNode(.{
                        .kind = .element,
                        .namespace = .mathml,
                        .tag = tag,
                        .attrs = adj_attrs,
                        .self_closing = st.self_closing,
                    });
                    self.insertNodeAt(loc, id);
                    if (!st.self_closing) try self.pushStack(id);
                    return .done;
                }

                if (std.mem.eql(u8, tag, "svg")) {
                    try self.reconstructActiveFormattingElements();
                    const adj_attrs = try self.adjustForeignAttrs(.svg, st.attrs);
                    const loc = self.appropriateInsertionLocation(null);
                    const id = try self.createNode(.{
                        .kind = .element,
                        .namespace = .svg,
                        .tag = tag,
                        .attrs = adj_attrs,
                        .self_closing = st.self_closing,
                    });
                    self.insertNodeAt(loc, id);
                    if (!st.self_closing) try self.pushStack(id);
                    return .done;
                }

                if (std.mem.eql(u8, tag, "caption") or std.mem.eql(u8, tag, "col") or
                    std.mem.eql(u8, tag, "colgroup") or std.mem.eql(u8, tag, "frame") or
                    std.mem.eql(u8, tag, "head") or isTableSection(tag) or
                    std.mem.eql(u8, tag, "td") or std.mem.eql(u8, tag, "th") or
                    std.mem.eql(u8, tag, "tr"))
                {
                    return .done;
                }

                try self.reconstructActiveFormattingElements();
                if (isVoidElement(tag)) {
                    _ = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                } else {
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                }
                return .done;
            },
            .end_tag => |name| {
                if (std.mem.eql(u8, name, "template")) {
                    return try self.modeInHead(tok, lex);
                }
                if (std.mem.eql(u8, name, "body")) {
                    if (!self.hasInScope("body", .default)) return .done;
                    self.mode = .after_body;
                    return .done;
                }
                if (std.mem.eql(u8, name, "html")) {
                    if (!self.hasInScope("body", .default)) return .done;
                    self.mode = .after_body;
                    return .reprocess;
                }
                if (std.mem.eql(u8, name, "address") or std.mem.eql(u8, name, "article") or
                    std.mem.eql(u8, name, "aside") or std.mem.eql(u8, name, "blockquote") or
                    std.mem.eql(u8, name, "button") or std.mem.eql(u8, name, "center") or
                    std.mem.eql(u8, name, "details") or std.mem.eql(u8, name, "dialog") or
                    std.mem.eql(u8, name, "dir") or std.mem.eql(u8, name, "div") or
                    std.mem.eql(u8, name, "dl") or std.mem.eql(u8, name, "fieldset") or
                    std.mem.eql(u8, name, "figcaption") or std.mem.eql(u8, name, "figure") or
                    std.mem.eql(u8, name, "footer") or std.mem.eql(u8, name, "header") or
                    std.mem.eql(u8, name, "hgroup") or std.mem.eql(u8, name, "listing") or
                    std.mem.eql(u8, name, "main") or std.mem.eql(u8, name, "menu") or
                    std.mem.eql(u8, name, "nav") or std.mem.eql(u8, name, "ol") or
                    std.mem.eql(u8, name, "pre") or std.mem.eql(u8, name, "search") or
                    std.mem.eql(u8, name, "section") or std.mem.eql(u8, name, "summary") or
                    std.mem.eql(u8, name, "ul"))
                {
                    if (!self.hasInScope(name, .default)) return .done;
                    self.generateImpliedEndTags(null);
                    self.popUntilHtml(name);
                    return .done;
                }
                if (std.mem.eql(u8, name, "form")) {
                    const has_template = self.findOpenHtmlIndex("template") != null;
                    if (!has_template) {
                        const node_id = self.form_id;
                        self.form_id = none;
                        if (node_id == none or !self.hasNodeInDefaultScope(node_id)) return .done;
                        self.generateImpliedEndTags(null);
                        if (self.stackIndexOf(node_id)) |idx| _ = self.stack.orderedRemove(idx);
                    } else {
                        if (!self.hasInScope("form", .default)) return .done;
                        self.generateImpliedEndTags(null);
                        self.popUntilHtml("form");
                    }
                    return .done;
                }
                if (std.mem.eql(u8, name, "p")) {
                    if (!self.hasInScope("p", .button)) {
                        _ = try self.insertImplicitHtml("p");
                    }
                    self.closePElement();
                    return .done;
                }
                if (std.mem.eql(u8, name, "li")) {
                    if (!self.hasInScope("li", .list_item)) return .done;
                    self.generateImpliedEndTags("li");
                    self.popUntilHtml("li");
                    return .done;
                }
                if (std.mem.eql(u8, name, "dd") or std.mem.eql(u8, name, "dt")) {
                    if (!self.hasInScope(name, .default)) return .done;
                    self.generateImpliedEndTags(name);
                    self.popUntilHtml(name);
                    return .done;
                }
                if (isHeadingTag(name)) {
                    if (!self.hasHeadingInScope()) return .done;
                    self.generateImpliedEndTags(null);
                    while (self.stack.items.len > 0) {
                        const popped = self.stack.pop().?;
                        const pn = self.doc.get(popped);
                        if (pn.namespace == .html and isHeadingTag(pn.tag)) break;
                    }
                    return .done;
                }
                if (isFormattingTag(name)) {
                    try self.runAdoptionAgency(name);
                    return .done;
                }
                if (std.mem.eql(u8, name, "applet") or std.mem.eql(u8, name, "marquee") or std.mem.eql(u8, name, "object")) {
                    if (!self.hasInScope(name, .default)) return .done;
                    self.generateImpliedEndTags(null);
                    self.popUntilHtml(name);
                    self.clearActiveFormattingToLastMarker();
                    return .done;
                }
                if (std.mem.eql(u8, name, "br")) {
                    try self.reconstructActiveFormattingElements();
                    const br_tag = try self.arenaAlloc().dupe(u8, "br");
                    _ = try self.insertHtmlVoidElement(br_tag, &.{}, false);
                    self.frameset_ok = false;
                    return .done;
                }
                self.anyOtherEndTagInBody(name);
                return .done;
            },
        }
    }

    // ---- Table Insertion Modes ----

    fn modeInTable(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        switch (tok) {
            .text => {
                const cur = self.doc.get(self.current());
                if (cur.namespace == .html and
                    (std.mem.eql(u8, cur.tag, "table") or isTableSection(cur.tag) or std.mem.eql(u8, cur.tag, "tr")))
                {
                    self.pending_table_chars.items.len = 0;
                    self.pending_table_has_non_ws = false;
                    self.original_mode = self.mode;
                    self.mode = .in_table_text;
                    return .reprocess;
                }
            },
            .comment => |data| {
                try self.insertCommentAt(self.appropriateInsertionLocation(null), data);
                return .done;
            },
            .doctype => return .done,
            .start_tag => |st| {
                const tag = st.name;
                if (std.mem.eql(u8, tag, "caption")) {
                    self.clearStackBackToTableContext();
                    try self.pushActiveFormattingMarker();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    self.mode = .in_caption;
                    return .done;
                }
                if (std.mem.eql(u8, tag, "colgroup")) {
                    self.clearStackBackToTableContext();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    self.mode = .in_column_group;
                    return .done;
                }
                if (std.mem.eql(u8, tag, "col")) {
                    self.clearStackBackToTableContext();
                    _ = try self.insertImplicitHtml("colgroup");
                    self.mode = .in_column_group;
                    return .reprocess;
                }
                if (isTableSection(tag)) {
                    self.clearStackBackToTableContext();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    self.mode = .in_table_body;
                    return .done;
                }
                if (std.mem.eql(u8, tag, "td") or std.mem.eql(u8, tag, "th") or std.mem.eql(u8, tag, "tr")) {
                    self.clearStackBackToTableContext();
                    _ = try self.insertImplicitHtml("tbody");
                    self.mode = .in_table_body;
                    return .reprocess;
                }
                if (std.mem.eql(u8, tag, "table")) {
                    if (!self.hasInScope("table", .table)) return .done;
                    self.popUntilHtml("table");
                    self.resetInsertionModeAppropriately();
                    return .reprocess;
                }
                if (std.mem.eql(u8, tag, "style") or std.mem.eql(u8, tag, "script") or std.mem.eql(u8, tag, "template")) {
                    return try self.modeInHead(tok, lex);
                }
                if (std.mem.eql(u8, tag, "input")) {
                    var is_hidden = false;
                    for (st.attrs) |a| {
                        if (std.mem.eql(u8, a.name, "type") and std.ascii.eqlIgnoreCase(a.value, "hidden")) {
                            is_hidden = true;
                            break;
                        }
                    }
                    if (is_hidden) {
                        _ = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                        return .done;
                    }
                }
                if (std.mem.eql(u8, tag, "form")) {
                    if (self.findOpenHtmlIndex("template") != null or self.form_id != none) return .done;
                    const id = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                    self.form_id = id;
                    return .done;
                }
            },
            .end_tag => |name| {
                if (std.mem.eql(u8, name, "table")) {
                    if (!self.hasInScope("table", .table)) return .done;
                    self.popUntilHtml("table");
                    self.resetInsertionModeAppropriately();
                    return .done;
                }
                if (std.mem.eql(u8, name, "body") or std.mem.eql(u8, name, "caption") or
                    std.mem.eql(u8, name, "col") or std.mem.eql(u8, name, "colgroup") or
                    std.mem.eql(u8, name, "html") or isTableSection(name) or
                    std.mem.eql(u8, name, "td") or std.mem.eql(u8, name, "th") or
                    std.mem.eql(u8, name, "tr"))
                {
                    return .done;
                }
                if (std.mem.eql(u8, name, "template")) {
                    return try self.modeInHead(tok, lex);
                }
            },
            .eof => return try self.modeInBody(tok, lex),
        }

        const prev_foster = self.foster_parenting;
        self.foster_parenting = true;
        defer self.foster_parenting = prev_foster;
        return try self.modeInBody(tok, lex);
    }

    fn modeInTableText(self: *Builder, tok: tokenizer.Token) Error!StepResult {
        if (tok == .text) {
            const data = tok.text;
            if (!isWhitespaceOnly(data)) self.pending_table_has_non_ws = true;
            try self.pending_table_chars.appendSlice(self.arenaAlloc(), data);
            return .done;
        }

        if (self.pending_table_chars.items.len > 0) {
            const chars = try self.arenaAlloc().dupe(u8, self.pending_table_chars.items);
            self.pending_table_chars.items.len = 0;
            const has_non_ws = self.pending_table_has_non_ws;
            self.pending_table_has_non_ws = false;

            if (has_non_ws) {
                const prev_foster = self.foster_parenting;
                self.foster_parenting = true;
                defer self.foster_parenting = prev_foster;
                try self.reconstructActiveFormattingElements();
                try self.insertTextAt(self.appropriateInsertionLocation(null), chars);
                self.frameset_ok = false;
            } else {
                try self.insertTextAt(self.appropriateInsertionLocation(null), chars);
            }
        }
        self.mode = self.original_mode;
        return .reprocess;
    }

    fn modeInCaption(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        switch (tok) {
            .end_tag => |name| {
                if (std.mem.eql(u8, name, "caption")) {
                    if (!self.hasInScope("caption", .table)) return .done;
                    self.generateImpliedEndTags(null);
                    self.popUntilHtml("caption");
                    self.clearActiveFormattingToLastMarker();
                    self.mode = .in_table;
                    return .done;
                }
                if (std.mem.eql(u8, name, "table")) {
                    if (!self.hasInScope("caption", .table)) return .done;
                    self.generateImpliedEndTags(null);
                    self.popUntilHtml("caption");
                    self.clearActiveFormattingToLastMarker();
                    self.mode = .in_table;
                    return .reprocess;
                }
                if (std.mem.eql(u8, name, "body") or std.mem.eql(u8, name, "col") or
                    std.mem.eql(u8, name, "colgroup") or std.mem.eql(u8, name, "html") or
                    isTableSection(name) or std.mem.eql(u8, name, "td") or
                    std.mem.eql(u8, name, "th") or std.mem.eql(u8, name, "tr"))
                {
                    return .done;
                }
            },
            .start_tag => |st| {
                const tag = st.name;
                if (std.mem.eql(u8, tag, "caption") or std.mem.eql(u8, tag, "col") or
                    std.mem.eql(u8, tag, "colgroup") or isTableSection(tag) or
                    std.mem.eql(u8, tag, "td") or std.mem.eql(u8, tag, "th") or
                    std.mem.eql(u8, tag, "tr"))
                {
                    if (!self.hasInScope("caption", .table)) return .done;
                    self.generateImpliedEndTags(null);
                    self.popUntilHtml("caption");
                    self.clearActiveFormattingToLastMarker();
                    self.mode = .in_table;
                    return .reprocess;
                }
            },
            else => {},
        }
        return try self.modeInBody(tok, lex);
    }

    fn modeInColumnGroup(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        switch (tok) {
            .text => |data| {
                if (isWhitespaceOnly(data)) {
                    try self.insertTextAt(self.appropriateInsertionLocation(null), data);
                    return .done;
                }
            },
            .comment => |data| {
                try self.insertCommentAt(self.appropriateInsertionLocation(null), data);
                return .done;
            },
            .doctype => return .done,
            .start_tag => |st| {
                if (std.mem.eql(u8, st.name, "html")) {
                    if (self.doc.html_id != none) try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                    return .done;
                }
                if (std.mem.eql(u8, st.name, "col")) {
                    _ = try self.insertHtmlVoidElement(st.name, st.attrs, st.self_closing);
                    return .done;
                }
                if (std.mem.eql(u8, st.name, "template")) {
                    return try self.modeInHead(tok, lex);
                }
            },
            .end_tag => |name| {
                if (std.mem.eql(u8, name, "colgroup")) {
                    if (!self.currentIsHtml("colgroup")) return .done;
                    _ = self.popStack();
                    self.mode = .in_table;
                    return .done;
                }
                if (std.mem.eql(u8, name, "col")) return .done;
                if (std.mem.eql(u8, name, "template")) {
                    return try self.modeInHead(tok, lex);
                }
            },
            .eof => return try self.modeInBody(tok, lex),
        }
        if (!self.currentIsHtml("colgroup")) return .done;
        _ = self.popStack();
        self.mode = .in_table;
        return .reprocess;
    }

    fn modeInTableBody(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        switch (tok) {
            .start_tag => |st| {
                const tag = st.name;
                if (std.mem.eql(u8, tag, "tr")) {
                    self.clearStackBackToTableBodyContext();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    self.mode = .in_row;
                    return .done;
                }
                if (std.mem.eql(u8, tag, "th") or std.mem.eql(u8, tag, "td")) {
                    self.clearStackBackToTableBodyContext();
                    _ = try self.insertImplicitHtml("tr");
                    self.mode = .in_row;
                    return .reprocess;
                }
                if (std.mem.eql(u8, tag, "caption") or std.mem.eql(u8, tag, "col") or
                    std.mem.eql(u8, tag, "colgroup") or isTableSection(tag))
                {
                    if (!self.hasInScope("tbody", .table) and
                        !self.hasInScope("thead", .table) and
                        !self.hasInScope("tfoot", .table))
                    {
                        return .done;
                    }
                    self.clearStackBackToTableBodyContext();
                    _ = self.popStack();
                    self.mode = .in_table;
                    return .reprocess;
                }
            },
            .end_tag => |name| {
                if (isTableSection(name)) {
                    if (!self.hasInScope(name, .table)) return .done;
                    self.clearStackBackToTableBodyContext();
                    _ = self.popStack();
                    self.mode = .in_table;
                    return .done;
                }
                if (std.mem.eql(u8, name, "table")) {
                    if (!self.hasInScope("tbody", .table) and
                        !self.hasInScope("thead", .table) and
                        !self.hasInScope("tfoot", .table))
                    {
                        return .done;
                    }
                    self.clearStackBackToTableBodyContext();
                    _ = self.popStack();
                    self.mode = .in_table;
                    return .reprocess;
                }
                if (std.mem.eql(u8, name, "body") or std.mem.eql(u8, name, "caption") or
                    std.mem.eql(u8, name, "col") or std.mem.eql(u8, name, "colgroup") or
                    std.mem.eql(u8, name, "html") or std.mem.eql(u8, name, "td") or
                    std.mem.eql(u8, name, "th") or std.mem.eql(u8, name, "tr"))
                {
                    return .done;
                }
            },
            else => {},
        }
        return try self.modeInTable(tok, lex);
    }

    fn modeInRow(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        switch (tok) {
            .start_tag => |st| {
                const tag = st.name;
                if (std.mem.eql(u8, tag, "th") or std.mem.eql(u8, tag, "td")) {
                    self.clearStackBackToTableRowContext();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    self.mode = .in_cell;
                    try self.pushActiveFormattingMarker();
                    return .done;
                }
                if (std.mem.eql(u8, tag, "caption") or std.mem.eql(u8, tag, "col") or
                    std.mem.eql(u8, tag, "colgroup") or isTableSection(tag) or std.mem.eql(u8, tag, "tr"))
                {
                    if (!self.hasInScope("tr", .table)) return .done;
                    self.clearStackBackToTableRowContext();
                    _ = self.popStack();
                    self.mode = .in_table_body;
                    return .reprocess;
                }
            },
            .end_tag => |name| {
                if (std.mem.eql(u8, name, "tr")) {
                    if (!self.hasInScope("tr", .table)) return .done;
                    self.clearStackBackToTableRowContext();
                    _ = self.popStack();
                    self.mode = .in_table_body;
                    return .done;
                }
                if (std.mem.eql(u8, name, "table")) {
                    if (!self.hasInScope("tr", .table)) return .done;
                    self.clearStackBackToTableRowContext();
                    _ = self.popStack();
                    self.mode = .in_table_body;
                    return .reprocess;
                }
                if (isTableSection(name)) {
                    if (!self.hasInScope(name, .table) or !self.hasInScope("tr", .table)) return .done;
                    self.clearStackBackToTableRowContext();
                    _ = self.popStack();
                    self.mode = .in_table_body;
                    return .reprocess;
                }
                if (std.mem.eql(u8, name, "body") or std.mem.eql(u8, name, "caption") or
                    std.mem.eql(u8, name, "col") or std.mem.eql(u8, name, "colgroup") or
                    std.mem.eql(u8, name, "html") or std.mem.eql(u8, name, "td") or
                    std.mem.eql(u8, name, "th"))
                {
                    return .done;
                }
            },
            else => {},
        }
        return try self.modeInTable(tok, lex);
    }

    fn closeCell(self: *Builder) void {
        self.generateImpliedEndTags(null);
        while (self.stack.items.len > 0) {
            const popped = self.stack.pop().?;
            const pn = self.doc.get(popped);
            if (pn.namespace == .html and (std.mem.eql(u8, pn.tag, "td") or std.mem.eql(u8, pn.tag, "th"))) {
                break;
            }
        }
        self.clearActiveFormattingToLastMarker();
        self.mode = .in_row;
    }

    fn modeInCell(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        switch (tok) {
            .end_tag => |name| {
                if (std.mem.eql(u8, name, "td") or std.mem.eql(u8, name, "th")) {
                    if (!self.hasInScope(name, .table)) return .done;
                    self.generateImpliedEndTags(null);
                    self.popUntilHtml(name);
                    self.clearActiveFormattingToLastMarker();
                    self.mode = .in_row;
                    return .done;
                }
                if (std.mem.eql(u8, name, "body") or std.mem.eql(u8, name, "caption") or
                    std.mem.eql(u8, name, "col") or std.mem.eql(u8, name, "colgroup") or
                    std.mem.eql(u8, name, "html"))
                {
                    return .done;
                }
                if (std.mem.eql(u8, name, "table") or isTableSection(name) or std.mem.eql(u8, name, "tr")) {
                    if (!self.hasInScope(name, .table)) return .done;
                    self.closeCell();
                    return .reprocess;
                }
            },
            .start_tag => |st| {
                const tag = st.name;
                if (std.mem.eql(u8, tag, "caption") or std.mem.eql(u8, tag, "col") or
                    std.mem.eql(u8, tag, "colgroup") or isTableSection(tag) or
                    std.mem.eql(u8, tag, "td") or std.mem.eql(u8, tag, "th") or
                    std.mem.eql(u8, tag, "tr"))
                {
                    if (!self.hasInScope("td", .table) and !self.hasInScope("th", .table)) return .done;
                    self.closeCell();
                    return .reprocess;
                }
            },
            else => {},
        }
        return try self.modeInBody(tok, lex);
    }

    // ---- Select & Template Insertion Modes ----

    fn modeInSelect(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        switch (tok) {
            .text => |data| {
                try self.insertTextAt(self.appropriateInsertionLocation(null), data);
                return .done;
            },
            .comment => |data| {
                try self.insertCommentAt(self.appropriateInsertionLocation(null), data);
                return .done;
            },
            .doctype => return .done,
            .start_tag => |st| {
                const tag = st.name;
                if (std.mem.eql(u8, tag, "html")) {
                    if (self.doc.html_id != none) try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                    return .done;
                }
                if (std.mem.eql(u8, tag, "option")) {
                    if (self.currentIsHtml("option")) _ = self.popStack();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    return .done;
                }
                if (std.mem.eql(u8, tag, "optgroup")) {
                    if (self.currentIsHtml("option")) _ = self.popStack();
                    if (self.currentIsHtml("optgroup")) _ = self.popStack();
                    _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                    return .done;
                }
                if (std.mem.eql(u8, tag, "hr")) {
                    if (self.currentIsHtml("option")) _ = self.popStack();
                    if (self.currentIsHtml("optgroup")) _ = self.popStack();
                    _ = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                    return .done;
                }
                if (std.mem.eql(u8, tag, "select")) {
                    if (!self.hasInScope("select", .select)) return .done;
                    self.popUntilHtml("select");
                    self.resetInsertionModeAppropriately();
                    return .done;
                }
                if (std.mem.eql(u8, tag, "input") or std.mem.eql(u8, tag, "keygen") or std.mem.eql(u8, tag, "textarea")) {
                    if (!self.hasInScope("select", .select)) return .done;
                    self.popUntilHtml("select");
                    self.resetInsertionModeAppropriately();
                    return .reprocess;
                }
                if (std.mem.eql(u8, tag, "script") or std.mem.eql(u8, tag, "template")) {
                    return try self.modeInHead(tok, lex);
                }
                return .done;
            },
            .end_tag => |name| {
                if (std.mem.eql(u8, name, "optgroup")) {
                    if (self.currentIsHtml("option") and self.stack.items.len >= 2 and
                        self.doc.isElementInNs(self.stack.items[self.stack.items.len - 2], .html, "optgroup"))
                    {
                        _ = self.popStack();
                    }
                    if (self.currentIsHtml("optgroup")) _ = self.popStack();
                    return .done;
                }
                if (std.mem.eql(u8, name, "option")) {
                    if (self.currentIsHtml("option")) _ = self.popStack();
                    return .done;
                }
                if (std.mem.eql(u8, name, "select")) {
                    if (!self.hasInScope("select", .select)) return .done;
                    self.popUntilHtml("select");
                    self.resetInsertionModeAppropriately();
                    return .done;
                }
                if (std.mem.eql(u8, name, "template")) {
                    return try self.modeInHead(tok, lex);
                }
                return .done;
            },
            .eof => return try self.modeInBody(tok, lex),
        }
    }

    fn modeInSelectInTable(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        switch (tok) {
            .start_tag => |st| {
                if (std.mem.eql(u8, st.name, "caption") or std.mem.eql(u8, st.name, "table") or
                    isTableSection(st.name) or std.mem.eql(u8, st.name, "tr") or
                    std.mem.eql(u8, st.name, "td") or std.mem.eql(u8, st.name, "th"))
                {
                    self.popUntilHtml("select");
                    self.resetInsertionModeAppropriately();
                    return .reprocess;
                }
            },
            .end_tag => |name| {
                if (std.mem.eql(u8, name, "caption") or std.mem.eql(u8, name, "table") or
                    isTableSection(name) or std.mem.eql(u8, name, "tr") or
                    std.mem.eql(u8, name, "td") or std.mem.eql(u8, name, "th"))
                {
                    if (!self.hasInScope(name, .table)) return .done;
                    self.popUntilHtml("select");
                    self.resetInsertionModeAppropriately();
                    return .reprocess;
                }
            },
            else => {},
        }
        return try self.modeInSelect(tok, lex);
    }

    fn modeInTemplate(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        switch (tok) {
            .text, .comment, .doctype => return try self.modeInBody(tok, lex),
            .start_tag => |st| {
                const tag = st.name;
                if (std.mem.eql(u8, tag, "base") or std.mem.eql(u8, tag, "basefont") or
                    std.mem.eql(u8, tag, "bgsound") or std.mem.eql(u8, tag, "link") or
                    std.mem.eql(u8, tag, "meta") or std.mem.eql(u8, tag, "noframes") or
                    std.mem.eql(u8, tag, "script") or std.mem.eql(u8, tag, "style") or
                    std.mem.eql(u8, tag, "template") or std.mem.eql(u8, tag, "title"))
                {
                    return try self.modeInHead(tok, lex);
                }
                const next_mode: InsertionMode = if (std.mem.eql(u8, tag, "caption") or
                    std.mem.eql(u8, tag, "colgroup") or isTableSection(tag))
                    .in_table
                else if (std.mem.eql(u8, tag, "col"))
                    .in_column_group
                else if (std.mem.eql(u8, tag, "tr"))
                    .in_table_body
                else if (std.mem.eql(u8, tag, "td") or std.mem.eql(u8, tag, "th"))
                    .in_row
                else
                    .in_body;

                if (self.template_modes.items.len > 0) _ = self.template_modes.pop();
                try self.template_modes.append(self.arenaAlloc(), next_mode);
                self.mode = next_mode;
                return .reprocess;
            },
            .end_tag => |name| {
                if (std.mem.eql(u8, name, "template")) {
                    return try self.modeInHead(tok, lex);
                }
                return .done;
            },
            .eof => {
                if (self.findOpenHtmlIndex("template") == null) return .done;
                self.closeTemplateElement();
                self.clearActiveFormattingToLastMarker();
                if (self.template_modes.items.len > 0) _ = self.template_modes.pop();
                self.resetInsertionModeAppropriately();
                return .reprocess;
            },
        }
    }

    // ---- After Body / Frameset Modes ----

    fn modeAfterBody(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        switch (tok) {
            .text => |data| {
                if (isWhitespaceOnly(data)) return try self.modeInBody(tok, lex);
            },
            .comment => |data| {
                const target = if (self.doc.html_id != none) self.doc.html_id else self.doc.root;
                try self.insertCommentAt(.{ .parent = target }, data);
                return .done;
            },
            .doctype => return .done,
            .start_tag => |st| {
                if (std.mem.eql(u8, st.name, "html")) {
                    if (self.doc.html_id != none) try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                    return .done;
                }
            },
            .end_tag => |name| {
                if (std.mem.eql(u8, name, "html")) {
                    self.mode = .after_after_body;
                    return .done;
                }
            },
            .eof => return .done,
        }
        self.mode = .in_body;
        return .reprocess;
    }

    fn modeInFrameset(self: *Builder, tok: tokenizer.Token) Error!StepResult {
        switch (tok) {
            .text => |data| {
                if (isWhitespaceOnly(data)) {
                    try self.insertTextAt(self.appropriateInsertionLocation(null), data);
                }
                return .done;
            },
            .comment => |data| {
                try self.insertCommentAt(self.appropriateInsertionLocation(null), data);
                return .done;
            },
            .doctype, .eof => return .done,
            .start_tag => |st| {
                if (std.mem.eql(u8, st.name, "html")) {
                    if (self.doc.html_id != none) try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                    return .done;
                }
                if (std.mem.eql(u8, st.name, "frameset")) {
                    _ = try self.insertHtmlElement(st.name, st.attrs, st.self_closing);
                    return .done;
                }
                if (std.mem.eql(u8, st.name, "frame")) {
                    _ = try self.insertHtmlVoidElement(st.name, st.attrs, st.self_closing);
                    return .done;
                }
                return .done;
            },
            .end_tag => |name| {
                if (std.mem.eql(u8, name, "frameset")) {
                    if (self.currentIsHtml("html")) return .done;
                    _ = self.popStack();
                    if (!self.currentIsHtml("frameset")) self.mode = .after_frameset;
                }
                return .done;
            },
        }
    }

    fn modeAfterFrameset(self: *Builder, tok: tokenizer.Token) Error!StepResult {
        switch (tok) {
            .text => |data| {
                if (isWhitespaceOnly(data)) {
                    try self.insertTextAt(self.appropriateInsertionLocation(null), data);
                }
                return .done;
            },
            .comment => |data| {
                try self.insertCommentAt(self.appropriateInsertionLocation(null), data);
                return .done;
            },
            .end_tag => |name| {
                if (std.mem.eql(u8, name, "html")) self.mode = .after_after_frameset;
                return .done;
            },
            else => return .done,
        }
    }

    fn modeAfterAfterBody(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        switch (tok) {
            .comment => |data| {
                try self.insertCommentAt(.{ .parent = self.doc.root }, data);
                return .done;
            },
            .doctype => return .done,
            .text => |data| {
                if (isWhitespaceOnly(data)) return try self.modeInBody(tok, lex);
            },
            .start_tag => |st| {
                if (std.mem.eql(u8, st.name, "html")) {
                    if (self.doc.html_id != none) try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                    return .done;
                }
            },
            .eof => return .done,
            else => {},
        }
        self.mode = .in_body;
        return .reprocess;
    }

    fn modeAfterAfterFrameset(self: *Builder, tok: tokenizer.Token) Error!StepResult {
        switch (tok) {
            .comment => |data| {
                try self.insertCommentAt(.{ .parent = self.doc.root }, data);
                return .done;
            },
            else => return .done,
        }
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
        if (token == .eof) {
            try builder.processToken(.eof, &tok);
            break;
        }
        try builder.processToken(token, &tok);
    }

    // Ensure a valid <html><body> skeleton exists even for empty/comment-only input.
    if (doc.html_id == none) {
        const html_tag = try aalloc.dupe(u8, "html");
        const id = try builder.createNode(.{ .kind = .element, .namespace = .html, .tag = html_tag });
        doc.appendChild(doc.root, id);
        doc.html_id = id;
    }
    if (doc.head_id == none) {
        const head_tag = try aalloc.dupe(u8, "head");
        const id = try builder.createNode(.{ .kind = .element, .namespace = .html, .tag = head_tag });
        doc.appendChild(doc.html_id, id);
        doc.head_id = id;
    }
    if (doc.body_id == none) {
        const body_tag = try aalloc.dupe(u8, "body");
        const id = try builder.createNode(.{ .kind = .element, .namespace = .html, .tag = body_tag });
        doc.appendChild(doc.html_id, id);
        doc.body_id = id;
    }

    return doc;
}

fn ensureDocumentSkeleton(doc: *Document, builder: *Builder) Error!void {
    const aalloc = doc.arena.allocator();
    if (doc.html_id == none) {
        const html_tag = try aalloc.dupe(u8, "html");
        const id = try builder.createNode(.{ .kind = .element, .namespace = .html, .tag = html_tag });
        doc.appendChild(doc.root, id);
        doc.html_id = id;
    }
    if (doc.head_id == none) {
        const head_tag = try aalloc.dupe(u8, "head");
        const id = try builder.createNode(.{ .kind = .element, .namespace = .html, .tag = head_tag });
        doc.appendChild(doc.html_id, id);
        doc.head_id = id;
    }
    if (doc.body_id == none) {
        const body_tag = try aalloc.dupe(u8, "body");
        const id = try builder.createNode(.{ .kind = .element, .namespace = .html, .tag = body_tag });
        doc.appendChild(doc.html_id, id);
        doc.body_id = id;
    }
}

/// WHATWG HTML5 section 13.4 fragment parsing algorithm (`innerHTML`,
/// `outerHTML`, `insertAdjacentHTML`).
///
/// Returns a `Document` whose `root` node has `kind == .document_fragment`
/// containing the parsed fragment children in tree order.
pub fn parseFragment(
    allocator: std.mem.Allocator,
    html: []const u8,
    context: FragmentContext,
    limits: Limits,
) Error!Document {
    var doc = Document{
        .arena = std.heap.ArenaAllocator.init(allocator),
    };
    errdefer doc.deinit();

    const aalloc = doc.arena.allocator();
    const frag_root_id: NodeId = 0;
    try doc.nodes.append(aalloc, .{ .kind = .document_fragment });
    doc.root = frag_root_id;

    var tok = try tokenizer.Tokenizer.init(aalloc, html, limits.tokenizer);
    var builder = Builder{
        .doc = &doc,
        .limits = limits,
    };

    // Normalize context tag name.
    const lower_ctx = try aalloc.alloc(u8, context.tag.len);
    for (context.tag, 0..) |c, i| lower_ctx[i] = std.ascii.toLower(c);
    const ctx_tag = if (context.namespace == .svg)
        try aalloc.dupe(u8, foreign.adjustSvgTagName(lower_ctx))
    else
        lower_ctx;

    var ctx_attrs: []tokenizer.Attribute = &.{};
    if (context.encoding) |enc| {
        const attrs_buf = try aalloc.alloc(tokenizer.Attribute, 1);
        attrs_buf[0] = .{
            .name = try aalloc.dupe(u8, "encoding"),
            .value = try aalloc.dupe(u8, enc),
        };
        ctx_attrs = attrs_buf;
    }

    // Create synthetic context node (detached from doc.root).
    const ctx_node_id = try builder.createNode(.{
        .kind = .element,
        .namespace = context.namespace,
        .tag = ctx_tag,
        .attrs = ctx_attrs,
    });
    builder.fragment_context = ctx_node_id;

    // Set initial tokenizer state per WHATWG 13.4 step 4 (no matching end tag).
    if (context.namespace == .html) {
        if (std.mem.eql(u8, ctx_tag, "title") or std.mem.eql(u8, ctx_tag, "textarea")) {
            tok.setContentMode(.rcdata, "");
        } else if (std.mem.eql(u8, ctx_tag, "style") or
            std.mem.eql(u8, ctx_tag, "xmp") or
            std.mem.eql(u8, ctx_tag, "iframe") or
            std.mem.eql(u8, ctx_tag, "noembed") or
            std.mem.eql(u8, ctx_tag, "noframes") or
            std.mem.eql(u8, ctx_tag, "script") or
            std.mem.eql(u8, ctx_tag, "noscript"))
        {
            tok.setContentMode(.rawtext, "");
        } else if (std.mem.eql(u8, ctx_tag, "plaintext")) {
            tok.setContentMode(.plaintext, "");
        }
    }

    // Create synthetic <html> root element and push onto open element stack.
    const root_html_tag = try aalloc.dupe(u8, "html");
    const root_html_id = try builder.createNode(.{
        .kind = .element,
        .namespace = .html,
        .tag = root_html_tag,
    });
    try builder.pushStack(root_html_id);

    if (context.namespace == .html and std.mem.eql(u8, ctx_tag, "template")) {
        try builder.template_modes.append(aalloc, .in_template);
    }

    builder.resetInsertionModeAppropriately();

    while (true) {
        const token = try tok.next();
        if (token == .eof) {
            try builder.processToken(.eof, &tok);
            break;
        }
        try builder.processToken(token, &tok);
    }

    // Reparent root_html's children into doc.root (document_fragment) in tree order.
    var child = doc.get(root_html_id).first_child;
    while (child != none) {
        const next_sib = doc.get(child).next_sibling;
        doc.detachNode(child);
        doc.appendChild(frag_root_id, child);
        child = next_sib;
    }

    return doc;
}

/// Incremental streaming HTML5 parser.
///
/// Accepts arbitrary byte chunks via `feed()` and produces a DOM tree
/// identical to single-shot `parse()` regardless of chunk boundaries.
pub const StreamParser = struct {
    backing_allocator: std.mem.Allocator,
    doc: Document,
    builder: Builder,
    tok: tokenizer.Tokenizer,
    pending: std.ArrayListUnmanaged(u8) = .empty,
    total_bytes: usize = 0,
    finished: bool = false,

    pub fn init(allocator: std.mem.Allocator, limits: Limits) Error!StreamParser {
        var doc = Document{
            .arena = std.heap.ArenaAllocator.init(allocator),
        };
        errdefer doc.deinit();

        const aalloc = doc.arena.allocator();
        try doc.nodes.append(aalloc, .{ .kind = .document });
        doc.root = 0;

        const tok = try tokenizer.Tokenizer.init(aalloc, "", limits.tokenizer);
        return .{
            .backing_allocator = allocator,
            .doc = doc,
            .builder = .{
                .doc = undefined,
                .limits = limits,
            },
            .tok = tok,
        };
    }

    pub fn deinit(self: *StreamParser) void {
        self.pending.deinit(self.backing_allocator);
        if (!self.finished) {
            self.doc.deinit();
            self.finished = true;
        }
    }

    pub fn feed(self: *StreamParser, chunk: []const u8) Error!void {
        if (self.finished) return;
        if (chunk.len == 0) return;
        if (chunk.len > self.builder.limits.tokenizer.max_input_bytes - self.total_bytes) {
            return error.InputTooLarge;
        }
        self.total_bytes += chunk.len;
        try self.pending.appendSlice(self.backing_allocator, chunk);

        self.builder.doc = &self.doc;
        self.tok.allocator = self.doc.arena.allocator();
        self.tok.input = self.pending.items;
        self.tok.pos = 0;

        while (try self.tok.nextStreaming(false)) |token| {
            try self.builder.processToken(token, &self.tok);
        }

        if (self.tok.pos > 0) {
            const rem = self.pending.items.len - self.tok.pos;
            if (rem > 0) {
                std.mem.copyForwards(u8, self.pending.items[0..rem], self.pending.items[self.tok.pos..]);
            }
            self.pending.items.len = rem;
            self.tok.pos = 0;
        }
    }

    pub fn finish(self: *StreamParser) Error!Document {
        std.debug.assert(!self.finished);
        self.builder.doc = &self.doc;
        self.tok.allocator = self.doc.arena.allocator();
        self.tok.input = self.pending.items;
        self.tok.pos = 0;

        while (try self.tok.nextStreaming(true)) |token| {
            if (token == .eof) {
                try self.builder.processToken(.eof, &self.tok);
                break;
            }
            try self.builder.processToken(token, &self.tok);
        }

        try ensureDocumentSkeleton(&self.doc, &self.builder);
        self.pending.deinit(self.backing_allocator);
        self.pending = .empty;
        self.finished = true;
        return self.doc;
    }
};
