//! The live document of a page, its events, focus, forms and observers. One concern per file:
//! - dom.zig, node*.zig, unused_nodes.zig: the `Dom` type and its nodes
//! - documents.zig, frame_documents.zig, xml_*.zig: documents beside that of the page
//! - insertion*.zig, attributes.zig, class_list.zig, dataset.zig, markup.zig: changes to the tree
//! - changed_*.zig: notes on what the host has to look at again: styles, files, scripts
//! - custom_elements.zig: elements that script defines, and their reactions
//! - tree_order.zig: sorting a few nodes of a large tree
//! - query.zig, traversal.zig, shadow.zig, observer.zig: reading and watching the tree
//! - range.zig, selection.zig: points in the tree that follow its changes, and what is selected
//! - events.zig, focus.zig: events and focus; forms.zig, input_value.zig, text_edit.zig: form controls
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
pub const range = @import("range.zig");
pub const selection = @import("selection.zig");
pub const session = @import("session.zig");
pub const shadow = @import("shadow.zig");
pub const dataset = @import("dataset.zig");
pub const custom_elements = @import("custom_elements.zig");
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

pub const Range = range.Range;
pub const RangeError = range.RangeError;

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
