//! Pure-Zig 0.17.1 real-web HTML5 tokenizer, entity decoder, bounded tree
//! builder, fragment parser, Declarative Shadow DOM, streaming parser,
//! HTML5 serializer, foreign content tables, and resource/form/accessibility
//! extractor.
//!
//! Module map:
//! - tokenizer.zig: text to tokens, and the raw text and attribute states
//! - entities.zig: decoding of character references
//! - entity_tables.zig: the named entity tables
//! - document.zig: nodes, the document and its limits
//! - elements.zig: which tags belong to which class (void, formatting, special ...)
//! - foreign.zig: SVG and MathML names, and integration points
//! - tree.zig: entry points: document, fragment and streaming parse
//! - open_parser.zig: parsing a document into which its scripts write
//! - changes.zig: what the parser did to its document, for a tree that follows it
//! - tree_builder.zig: builder state, mode reset and the choice of the insertion mode
//! - tree_stack.zig: stack of open elements, scopes and implied end tags
//! - tree_insert.zig: where and how nodes are inserted, foster parenting, templates and shadow roots
//! - tree_formatting.zig: active formatting elements and the adoption agency
//! - tree_foreign.zig: tokens inside SVG and MathML
//! - mode_head.zig: modes from the start to after the head, and raw text
//! - mode_body.zig: the in-body mode
//! - mode_table.zig: table, caption, column, row and cell modes
//! - mode_select.zig: select and template modes
//! - mode_after_body.zig: after-body and frameset modes
//! - serialize.zig: document to HTML
//! - xml.zig: XML documents, see there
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
    _ = tree;
    _ = serialize;
    _ = extract;
    _ = xml;
    _ = OpenParser;
}
