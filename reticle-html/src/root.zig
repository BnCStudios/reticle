//! HTML and XML to a bounded document tree and back, and what a page refers to.
//!
//! - tokenizer.zig, input.zig, doctype.zig, script_data.zig: text to tokens
//! - entities.zig, entity_tables.zig: character references
//! - document.zig, elements.zig, foreign.zig: nodes and their limits, classes of tags, SVG and MathML
//! - tree.zig, open_parser.zig: entry points: document, fragment, streaming, and scripts that write
//! - tree_*.zig: the tree builder; mode_*.zig: its insertion modes
//! - changes.zig: what the parser did to its document, for a tree that follows it
//! - serialize.zig: document to HTML; xml.zig: XML documents
//! - extract.zig: resources, forms and accessibility facts of a page

const std = @import("std");
const extract = @import("extract.zig");
const foreign = @import("foreign.zig");

pub const entities = @import("entities.zig");
pub const tokenizer = @import("tokenizer.zig");
pub const tree = @import("tree.zig");
pub const serialize = @import("serialize.zig");
pub const xml = @import("xml.zig");

pub const Limits = tree.Limits;
pub const Document = tree.Document;
pub const Namespace = foreign.Namespace;
pub const ShadowRootMode = tree.ShadowRootMode;
pub const StreamParser = tree.StreamParser;
pub const OpenParser = @import("open_parser.zig").OpenParser;
pub const Change = @import("changes.zig").Change;
pub const SerializeOptions = serialize.SerializeOptions;

pub const ParseResult = struct {
    doc: Document,
    page: extract.PageInfo,

    pub fn deinit(self: *ParseResult) void {
        self.page.deinit();
        self.doc.deinit();
    }
};

pub fn parse(allocator: std.mem.Allocator, html: []const u8, limits: Limits) tree.Error!Document {
    return tree.parse(allocator, html, limits);
}

pub fn parseFragment(
    allocator: std.mem.Allocator,
    html: []const u8,
    context: tree.FragmentContext,
    limits: Limits,
) tree.Error!Document {
    return tree.parseFragment(allocator, html, context, limits);
}

pub fn serializeHtml(
    allocator: std.mem.Allocator,
    doc: *const Document,
    node_id: tree.NodeId,
    opts: SerializeOptions,
) serialize.Error![]u8 {
    return serialize.serializeHtml(allocator, doc, node_id, opts);
}

pub fn serializeInnerHtml(
    allocator: std.mem.Allocator,
    doc: *const Document,
    node_id: tree.NodeId,
    opts: SerializeOptions,
) serialize.Error![]u8 {
    return serialize.serializeInnerHtml(allocator, doc, node_id, opts);
}

pub fn parseAndExtract(allocator: std.mem.Allocator, html: []const u8, limits: Limits) !ParseResult {
    var doc = try tree.parse(allocator, html, limits);
    errdefer doc.deinit();
    const page = try extract.extract(allocator, &doc);
    return .{ .doc = doc, .page = page };
}

test {
    _ = entities;
    _ = foreign;
    _ = tokenizer;
    _ = @import("doctype.zig");
    _ = @import("script_data.zig");
    _ = @import("frameset_tests.zig");
    _ = tree;
    _ = serialize;
    _ = extract;
    _ = xml;
    _ = OpenParser;
}
