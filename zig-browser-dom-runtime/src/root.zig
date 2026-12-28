//! Module map:
//! - dom.zig: the `Dom` type: its fields, loading, lookup by id and shadow roots
//! - node.zig: `Node`, limits, errors and small types
//! - node_store.zig: creating, cloning and rolling back nodes
//! - node_table.zig: where the nodes are, by number
//! - unused_nodes.zig: freeing the nodes that nothing leads to
//! - used_names.zig: which texts were an `id` or a `name`
//! - documents.zig: the documents of a page and the contents of templates
//! - frame_documents.zig: the documents of frames
//! - node_position.zig: ancestors, roots, depth and nesting limits
//! - names.zig: names and namespaces of elements and attributes
//! - insertion.zig: inserting, replacing and removing nodes
//! - insertion_rules.zig: what a node cannot be put into
//! - changed_styles.zig: notes on `<style>` elements and style attributes that changed
//! - style_attributes.zig: what style attributes set; style_sheets.zig: the sheets of `<style>` and `<link>`
//! - changed_files.zig: elements that may have to load a file
//! - changed_scripts.zig: `<script>` elements that may have to run
//! - attributes.zig: attributes
//! - class_list.zig: `classList`
//! - text_content.zig: text of nodes
//! - markup.zig: innerHTML and other HTML in and out
//! - xml_documents.zig: documents from XML; xml_markup.zig: nodes as XML;
//!   xml_stylesheet.zig: style sheets that processing instructions name
//! - query.zig: lookup by id, tag, class and selector
//! - focus.zig: focus, tab order and visibility for focus
//! - mutation_notify.zig: which observers hear of a change
//! - observer.zig: `MutationObserver` and its records
//! - shadow.zig: shadow hosts and slots
//! - dataset.zig: `dataset`
//! - range.zig: `Range`
//! - traversal.zig: `TreeWalker` and `NodeIterator`
//! - events.zig: events and their dispatch
//! - forms.zig: form state and submission; input_value.zig: what each type of `input` allows
//! - decimal.zig: exact numbers and the steps of number fields
//! - text_edit.zig: selection, edits and undo of text fields; text_units.zig: UTF-16 offsets
//! - session.zig: navigation, history, timers and subresources of a page
//! - *_tests.zig: tests of the concern in the name; tests.zig lists them

pub const dom = @import("dom.zig");
pub const events = @import("events.zig");
pub const forms = @import("forms.zig");
pub const text_edit = @import("text_edit.zig");
pub const input_value = @import("input_value.zig");
pub const decimal = @import("decimal.zig");
pub const text_units = @import("text_units.zig");
const observer = @import("observer.zig");
pub const session = @import("session.zig");
pub const shadow = @import("shadow.zig");
pub const dataset = @import("dataset.zig");
pub const documents = @import("documents.zig");
pub const frame_documents = @import("frame_documents.zig");
pub const names = @import("names.zig");
pub const xml_documents = @import("xml_documents.zig");
pub const xml_markup = @import("xml_markup.zig");
pub const xml_stylesheet = @import("xml_stylesheet.zig");
pub const attributes = @import("attributes.zig");
pub const scripts = @import("changed_scripts.zig");
pub const files = @import("changed_files.zig");
pub const Obstacle = @import("insertion_rules.zig").Obstacle;
pub const looksAround = @import("query.zig").looksAround;
const traversal = @import("traversal.zig");

pub const Limits = dom.Limits;
pub const DomError = dom.DomError;
pub const NodeId = dom.NodeId;
pub const none = dom.none;
pub const window = dom.window;
pub const isWindow = dom.isWindow;
pub const NodeKind = dom.NodeKind;
pub const ExtendedNodeKind = dom.ExtendedNodeKind;
pub const InsertPosition = dom.InsertPosition;
pub const Node = dom.Node;
pub const NodeTable = @import("node_table.zig").NodeTable;
pub const Dom = dom.Dom;
pub const isInHiddenSubtree = @import("focus.zig").isInHiddenSubtree;
pub const DOMTokenList = dom.DOMTokenList;

pub const ShadowMode = shadow.ShadowMode;

pub const WhatToShow = traversal.WhatToShow;
pub const FilterResult = traversal.FilterResult;
pub const NodeIterator = traversal.NodeIterator;
pub const TreeWalker = traversal.TreeWalker;

pub const Event = events.Event;
pub const EventOrigin = events.EventOrigin;
pub const EventPayload = events.EventPayload;
pub const Modifiers = events.Modifiers;
pub const PointerData = events.PointerData;
pub const ClipboardData = events.ClipboardData;
pub const CustomEvent = events.CustomEvent;
pub const AbortSignal = events.AbortSignal;
pub const AbortController = events.AbortController;
pub const ListenerOptions = events.ListenerOptions;
pub const EventError = events.EventError;
pub const EventDispatcher = events.EventDispatcher;
pub const max_detail_bytes = events.max_detail_bytes;
pub const max_dispatch_depth = events.max_dispatch_depth;
pub const max_event_path = events.max_event_path;

pub const MutationType = observer.MutationType;
pub const MutationRecord = observer.MutationRecord;
pub const MutationObserver = observer.MutationObserver;
pub const MutationObserverInit = observer.MutationObserverInit;

pub const MockFetcher = session.MockFetcher;
pub const PageSession = session.PageSession;
