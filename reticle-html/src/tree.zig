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
const document = @import("document.zig");
const elements = @import("elements.zig");
const tree_builder = @import("tree_builder.zig");

pub const Namespace = foreign.Namespace;
pub const NodeId = document.NodeId;
pub const none = document.none;
pub const Limits = document.Limits;
pub const Error = document.Error;
pub const ShadowRootMode = document.ShadowRootMode;
pub const NodeKind = document.NodeKind;
pub const Node = document.Node;
pub const Document = document.Document;
pub const SelectOptions = @import("tree_selectedcontent.zig").SelectOptions;
pub const isVoidElement = elements.isVoidElement;
pub const isValidShadowHostTag = elements.isValidShadowHostTag;
const Builder = tree_builder.Builder;

pub const FragmentContext = struct {
    tag: []const u8,
    namespace: Namespace = .html,
    /// The mode of the context element's document.
    mode: Document.Mode = .no_quirks,
    /// Optional `encoding` attribute for MathML `<annotation-xml>` integration points.
    encoding: ?[]const u8 = null,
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

pub fn ensureDocumentSkeleton(doc: *Document, builder: *Builder) Error!void {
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
        .mode = context.mode,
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
        } else if (std.mem.eql(u8, ctx_tag, "script")) {
            tok.setContentMode(.script_data, "");
        } else if (std.mem.eql(u8, ctx_tag, "style") or
            std.mem.eql(u8, ctx_tag, "xmp") or
            std.mem.eql(u8, ctx_tag, "iframe") or
            std.mem.eql(u8, ctx_tag, "noembed") or
            std.mem.eql(u8, ctx_tag, "noframes") or
            (limits.scripting and std.mem.eql(u8, ctx_tag, "noscript")))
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
    tok.allow_cdata = context.namespace != .html;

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
