//! XML 1.0 (fifth edition) with namespaces, as browsers read it: markup that is not well-formed
//! stops the parser, and what was read until then stays. Nothing is ever fetched, and what entities
//! and default attributes add to a document is bounded.
//!
//! - xml/tree.zig: the tree that comes out, and the errors
//! - xml/chars.zig: which characters there are, and which of them make names
//! - xml/parser.zig: the document: prolog, elements, text, comments, processing instructions
//! - xml/tags.zig: start tags, their attributes and namespaces
//! - xml/doctype.zig: the DOCTYPE and its internal subset
//! - xml/references.zig: character references, entities and attribute values
//! - xml/error_page.zig: what a page shows of its errors

const std = @import("std");
const error_page = @import("xml/error_page.zig");
const parser = @import("xml/parser.zig");
const tree = @import("xml/tree.zig");

pub const Attribute = tree.Attribute;
pub const Bound = tree.Bound;
pub const Document = tree.Document;
pub const Error = tree.Error;
pub const Failure = tree.Failure;
pub const Limits = tree.Limits;
pub const Node = tree.Node;
pub const NodeId = tree.NodeId;
pub const NodeKind = tree.NodeKind;
pub const none = tree.none;
pub const namespaces = tree.namespaces;
pub const chars = @import("xml/chars.zig");

pub const parse = parser.parse;
pub const parseFragment = parser.parseFragment;

/// Puts what is wrong into a document that is not well-formed, where the user sees it.
pub const insertFailure = error_page.insert;

test {
    _ = chars;
    _ = @import("xml/tests.zig");
}
