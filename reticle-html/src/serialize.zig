//! Spec-compliant WHATWG HTML5 section 13.3 serializer.
//!
//! Supports `serializeHtml` (outerHTML / full document) and
//! `serializeInnerHtml` (element children, `<template>` content, and optional
//! serializable Declarative Shadow DOM roots) with strict output-byte and
//! tree-depth budgets.

const std = @import("std");
const tree = @import("tree.zig");

pub const Error = error{
    OutOfMemory,
    OutputTooLarge,
    MaxDepthExceeded,
};

pub const SerializeOptions = struct {
    max_output_bytes: usize = 16 * 1024 * 1024,
    max_depth: usize = 512,
    /// When true, emits `<template shadowrootmode="..." ...>` for attached
    /// shadow roots marked `shadowrootserializable`.
    serializable_shadow_roots: bool = false,
    /// Shadow roots that are emitted as such templates in any case.
    shadow_roots: []const tree.NodeId = &.{},
    /// Whether scripts can run in the document, as then `<noscript>` has only text.
    scripting: bool = true,
};

/// WHATWG HTML5 section 13.3 void elements (no closing tag, no serialized children).
pub fn isSerializerVoidElement(tag: []const u8) bool {
    const tags = [_][]const u8{
        "area",  "base",  "basefont", "bgsound", "br",    "col",
        "embed", "frame", "hr",       "img",     "input", "keygen",
        "link",  "meta",  "param",    "source",  "track", "wbr",
    };
    for (tags) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

/// WHATWG HTML5 section 13.3 literal-text parent elements whose text children
/// are serialized verbatim without HTML character escaping.
pub fn isLiteralTextParent(tag: []const u8) bool {
    return std.mem.eql(u8, tag, "style") or
        std.mem.eql(u8, tag, "script") or
        std.mem.eql(u8, tag, "xmp") or
        std.mem.eql(u8, tag, "iframe") or
        std.mem.eql(u8, tag, "noembed") or
        std.mem.eql(u8, tag, "noframes") or
        std.mem.eql(u8, tag, "plaintext") or
        std.mem.eql(u8, tag, "noscript");
}

const Writer = struct {
    allocator: std.mem.Allocator,
    buf: std.ArrayListUnmanaged(u8) = .empty,
    max_bytes: usize,

    fn deinit(self: *Writer) void {
        self.buf.deinit(self.allocator);
    }

    fn appendSlice(self: *Writer, s: []const u8) Error!void {
        if (s.len > self.max_bytes - self.buf.items.len) return error.OutputTooLarge;
        try self.buf.appendSlice(self.allocator, s);
    }

    fn appendByte(self: *Writer, c: u8) Error!void {
        if (self.buf.items.len >= self.max_bytes) return error.OutputTooLarge;
        try self.buf.append(self.allocator, c);
    }

    /// WHATWG HTML5 section 13.3 "escaping a string".
    fn appendEscaped(self: *Writer, s: []const u8, attr_mode: bool) Error!void {
        var i: usize = 0;
        while (i < s.len) {
            const c = s[i];
            if (c == '&') {
                try self.appendSlice("&amp;");
                i += 1;
            } else if (c == 0xC2 and i + 1 < s.len and s[i + 1] == 0xA0) {
                try self.appendSlice("&nbsp;");
                i += 2;
            } else if (attr_mode and c == '"') {
                try self.appendSlice("&quot;");
                i += 1;
            } else if (!attr_mode and c == '<') {
                try self.appendSlice("&lt;");
                i += 1;
            } else if (!attr_mode and c == '>') {
                try self.appendSlice("&gt;");
                i += 1;
            } else {
                try self.appendByte(c);
                i += 1;
            }
        }
    }
};

/// Serialize `node_id` itself (full document for `.document`, children for
/// `.document_fragment`/`.shadow_root`, outerHTML for `.element`).
pub fn serializeHtml(
    allocator: std.mem.Allocator,
    doc: *const tree.Document,
    node_id: tree.NodeId,
    opts: SerializeOptions,
) Error![]u8 {
    var w = Writer{
        .allocator = allocator,
        .max_bytes = opts.max_output_bytes,
    };
    errdefer w.deinit();

    if (node_id != tree.none and node_id < doc.nodes.items.len) {
        try serializeNode(&w, doc, node_id, false, 0, opts);
    }
    return try w.buf.toOwnedSlice(allocator);
}

/// Serialize the children of `node_id` (innerHTML). For HTML `<template>`
/// elements, serializes the inert `template_content` fragment.
pub fn serializeInnerHtml(
    allocator: std.mem.Allocator,
    doc: *const tree.Document,
    node_id: tree.NodeId,
    opts: SerializeOptions,
) Error![]u8 {
    var w = Writer{
        .allocator = allocator,
        .max_bytes = opts.max_output_bytes,
    };
    errdefer w.deinit();

    if (node_id != tree.none and node_id < doc.nodes.items.len) {
        try serializeChildren(&w, doc, node_id, 0, opts);
    }
    return try w.buf.toOwnedSlice(allocator);
}

fn serializeChildren(
    w: *Writer,
    doc: *const tree.Document,
    parent_id: tree.NodeId,
    depth: usize,
    opts: SerializeOptions,
) Error!void {
    if (depth > opts.max_depth) return error.MaxDepthExceeded;
    const parent = doc.get(parent_id);

    // For HTML <template>, innerHTML serializes its template_content fragment.
    if (parent.kind == .element and parent.namespace == .html and parent.template_content != tree.none) {
        try serializeChildren(w, doc, parent.template_content, depth + 1, opts);
        return;
    }

    // Optional Declarative Shadow DOM serialization (WHATWG getHTML / serializable shadow roots).
    if (parent.kind == .element and parent.shadow_root != tree.none) {
        const sr = doc.get(parent.shadow_root);
        const is_asked_for = (opts.serializable_shadow_roots and sr.shadow_serializable) or
            std.mem.indexOfScalar(tree.NodeId, opts.shadow_roots, parent.shadow_root) != null;
        if (sr.kind == .shadow_root and is_asked_for) {
            try serializeShadowRootTemplate(w, doc, parent.shadow_root, depth + 1, opts);
        }
    }

    const literal_text = parent.kind == .element and
        parent.namespace == .html and
        isLiteralTextParent(parent.tag) and
        (opts.scripting or !std.mem.eql(u8, parent.tag, "noscript"));

    var child = parent.first_child;
    while (child != tree.none) {
        try serializeNode(w, doc, child, literal_text, depth + 1, opts);
        child = doc.get(child).next_sibling;
    }
}

fn serializeShadowRootTemplate(
    w: *Writer,
    doc: *const tree.Document,
    sr_id: tree.NodeId,
    depth: usize,
    opts: SerializeOptions,
) Error!void {
    if (depth > opts.max_depth) return error.MaxDepthExceeded;
    const sr = doc.get(sr_id);
    const mode_str = switch (sr.shadow_mode orelse .open) {
        .open => "open",
        .closed => "closed",
    };
    try w.appendSlice("<template shadowrootmode=\"");
    try w.appendSlice(mode_str);
    try w.appendByte('"');
    if (sr.shadow_delegates_focus) try w.appendSlice(" shadowrootdelegatesfocus=\"\"");
    if (sr.shadow_serializable) try w.appendSlice(" shadowrootserializable=\"\"");
    if (sr.shadow_clonable) try w.appendSlice(" shadowrootclonable=\"\"");
    try w.appendByte('>');
    var child = sr.first_child;
    while (child != tree.none) {
        try serializeNode(w, doc, child, false, depth + 1, opts);
        child = doc.get(child).next_sibling;
    }
    try w.appendSlice("</template>");
}

fn serializeNode(
    w: *Writer,
    doc: *const tree.Document,
    node_id: tree.NodeId,
    literal_text: bool,
    depth: usize,
    opts: SerializeOptions,
) Error!void {
    if (depth > opts.max_depth) return error.MaxDepthExceeded;
    const node = doc.get(node_id);
    switch (node.kind) {
        .document, .document_fragment, .shadow_root => {
            var child = node.first_child;
            while (child != tree.none) {
                try serializeNode(w, doc, child, false, depth + 1, opts);
                child = doc.get(child).next_sibling;
            }
        },
        .doctype => {
            try w.appendSlice("<!DOCTYPE ");
            // HTML fragment serialization emits only the name, even when
            // the document carries public and system identifiers.
            try w.appendSlice(if (doc.doctype) |d| d.name orelse "" else node.text);
            try w.appendByte('>');
        },
        .comment => {
            try w.appendSlice("<!--");
            try w.appendSlice(node.text);
            try w.appendSlice("-->");
        },
        .processing_instruction => {
            try w.appendSlice("<?");
            try w.appendSlice(node.tag);
            try w.appendByte(' ');
            try w.appendSlice(node.text);
            try w.appendSlice("?>");
        },
        .text => {
            if (literal_text) {
                try w.appendSlice(node.text);
            } else {
                try w.appendEscaped(node.text, false);
            }
        },
        .element => {
            try w.appendByte('<');
            try w.appendSlice(node.tag);
            for (node.attrs) |attr| {
                try w.appendByte(' ');
                try w.appendSlice(attr.name);
                try w.appendSlice("=\"");
                try w.appendEscaped(attr.value, true);
                try w.appendByte('"');
            }
            try w.appendByte('>');

            if (node.namespace == .html and isSerializerVoidElement(node.tag)) {
                return;
            }

            try serializeChildren(w, doc, node_id, depth, opts);
            try w.appendSlice("</");
            try w.appendSlice(node.tag);
            try w.appendByte('>');
        },
    }
}
