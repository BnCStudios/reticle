const std = @import("std");
const html_mod = @import("html");
const Custom = @import("custom_elements.zig").Custom;
const FileState = @import("changed_files.zig").FileState;
const ScriptState = @import("changed_scripts.zig").ScriptState;
const Facts = @import("documents.zig").Facts;
const shadow = @import("shadow.zig");
const style_sheets = @import("style_sheets.zig");
const text_edit = @import("text_edit.zig");

pub const NodeId = u32;
pub const none: NodeId = std.math.maxInt(NodeId);
/// The window, which is no node, but gets the events that the document passes on.
pub const window: NodeId = none - 1;
/// Each frame has another number for its window, from here on.
pub const first_window: NodeId = window - max_frame_windows;
/// Of one page, one after the other.
const max_frame_windows = 1 << 20;

pub fn isWindow(id: NodeId) bool {
    return id >= first_window and id != none;
}

pub const Limits = struct {
    max_nodes: usize = 65_536,
    max_attrs_per_node: usize = 64,
    max_html_bytes: usize = 8 << 20,
    max_clone_bytes: usize = (html_mod.Limits{}).max_clone_bytes,
    max_clone_attrs: usize = (html_mod.Limits{}).max_clone_attrs,
    /// Of all texts, attributes and values together. The HTML standard on one page has 11 MB.
    max_text_bytes: usize = 128 << 20,
    max_depth: usize = 256,
    /// A page can count on getting all, so only what the nodes are limited by ends a search.
    max_selector_results: usize = 65_536,
    max_not_depth: u8 = 4,
    max_mutation_observers: usize = 1_024,
    max_mutation_records_per_observer: usize = 256 * 1024,
    max_focus_dispatch_depth: u8 = 8,
    /// Whether scripts run, which makes `noscript` hold only text.
    scripting: bool = true,

    pub fn htmlLimits(self: Limits) html_mod.Limits {
        return .{
            .max_nodes = self.max_nodes,
            .max_clone_bytes = self.max_clone_bytes,
            .max_clone_attrs = self.max_clone_attrs,
            .max_depth = self.max_depth,
            .scripting = self.scripting,
            .tokenizer = .{
                .max_input_bytes = self.max_html_bytes,
                .max_attrs_per_tag = self.max_attrs_per_node,
            },
        };
    }
};

pub const DomError = error{
    NodeLimitExceeded,
    AttrLimitExceeded,
    TextLimitExceeded,
    MutationLimitExceeded,
    InvalidNode,
    HierarchyRequestError,
    NotFoundError,
    InvalidSelector,
    InvalidCharacterError,
    SyntaxError,
    NestingLimitExceeded,
    NotSupportedError,
    OutOfMemory,
};

pub const NodeKind = enum {
    document,
    doctype,
    element,
    text,
    comment,
    /// `Node.tag` is its target.
    processing_instruction,
};

pub const ExtendedNodeKind = enum {
    document,
    doctype,
    element,
    text,
    comment,
    processing_instruction,
    document_fragment,
    shadow_root,
};

pub const GetRootNodeOptions = struct {
    composed: bool = false,
};

pub const InsertPosition = enum {
    beforebegin,
    afterbegin,
    beforeend,
    afterend,

    pub fn parse(raw: []const u8) ?InsertPosition {
        if (std.ascii.eqlIgnoreCase(raw, "beforebegin")) return .beforebegin;
        if (std.ascii.eqlIgnoreCase(raw, "afterbegin")) return .afterbegin;
        if (std.ascii.eqlIgnoreCase(raw, "beforeend")) return .beforeend;
        if (std.ascii.eqlIgnoreCase(raw, "afterend")) return .afterend;
        return null;
    }
};

pub const Attr = struct {
    /// As in markup, with the prefix if it has one.
    name: []u8,
    value: []u8,
    /// Null for one in no namespace, as nearly all are.
    namespace: ?*[]u8 = null,

    pub fn init(allocator: std.mem.Allocator, name: []const u8, value: []const u8, namespace: ?[]const u8) !Attr {
        const own_name = try allocator.dupe(u8, name);
        errdefer allocator.free(own_name);
        const own_value = try allocator.dupe(u8, value);
        errdefer allocator.free(own_value);
        const given = namespace orelse return .{ .name = own_name, .value = own_value };
        const own_namespace = try allocator.create([]u8);
        errdefer allocator.destroy(own_namespace);
        own_namespace.* = try allocator.dupe(u8, given);
        return .{ .name = own_name, .value = own_value, .namespace = own_namespace };
    }

    pub fn copy(self: Attr, allocator: std.mem.Allocator) !Attr {
        return init(allocator, self.name, self.value, self.uri());
    }

    pub fn deinit(self: Attr, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        allocator.free(self.value);
        const namespace = self.namespace orelse return;
        allocator.free(namespace.*);
        allocator.destroy(namespace);
    }

    pub fn uri(self: Attr) ?[]const u8 {
        return if (self.namespace) |namespace| namespace.* else null;
    }

    pub fn prefix(self: Attr) ?[]const u8 {
        if (self.namespace == null) return null;
        return self.name[0 .. std.mem.indexOfScalar(u8, self.name, ':') orelse return null];
    }

    pub fn localName(self: Attr) []const u8 {
        return if (self.prefix()) |own| self.name[own.len + 1 ..] else self.name;
    }
};

/// Texts and slots that few nodes have, and what there is to know of custom elements. The others pay no
/// more than a pointer for all of them.
pub const Rare = struct {
    own: ?*Own = null,

    const Own = struct {
        texts: std.EnumArray(Which, ?[]u8) = .initFill(null),
        /// Of a slot, or of what was given to one, by `shadow.assign`.
        manual: shadow.Manual = .{},
        custom: ?*Custom = null,
    };

    pub const Which = enum {
        /// What the style attribute sets, when that is not what its text says.
        style,
        /// What script gave the property `nonce`, which the attribute does not show.
        nonce,
        /// The value before the first user edit since the last `change` event.
        value_before_edit,
        /// The prefix of an element, which nearly none has.
        prefix,
    };

    pub fn get(self: Rare, which: Which) ?[]const u8 {
        return (self.own orelse return null).texts.get(which);
    }

    pub fn manual(self: Rare) ?*shadow.Manual {
        return &(self.own orelse return null).manual;
    }

    /// Makes room for all there can be.
    pub fn reserve(self: *Rare, allocator: std.mem.Allocator) std.mem.Allocator.Error!void {
        if (self.own != null) return;
        const own = try allocator.create(Own);
        own.* = .{};
        self.own = own;
    }

    pub fn set(self: *Rare, allocator: std.mem.Allocator, which: Which, text: []const u8) std.mem.Allocator.Error!void {
        const copy = try allocator.dupe(u8, text);
        errdefer allocator.free(copy);
        try self.reserve(allocator);
        self.clear(allocator, which);
        self.own.?.texts.set(which, copy);
    }

    pub inline fn custom(self: Rare) ?*Custom {
        return (self.own orelse return null).custom;
    }

    pub fn ensureCustom(self: *Rare, allocator: std.mem.Allocator) std.mem.Allocator.Error!*Custom {
        try self.reserve(allocator);
        const own = self.own.?;
        if (own.custom == null) {
            own.custom = try allocator.create(Custom);
            own.custom.?.* = .{};
        }
        return own.custom.?;
    }

    /// The caller owns what comes back.
    pub fn take(self: *Rare, which: Which) ?[]u8 {
        const own = self.own orelse return null;
        defer own.texts.set(which, null);
        return own.texts.get(which);
    }

    pub fn clear(self: *Rare, allocator: std.mem.Allocator, which: Which) void {
        if (self.take(which)) |text| allocator.free(text);
    }

    pub fn deinit(self: *Rare, allocator: std.mem.Allocator) void {
        const own = self.own orelse return;
        for (&own.texts.values) |text| if (text) |known| allocator.free(known);
        own.manual.nodes.deinit(allocator);
        if (own.custom) |known| known.destroy(allocator);
        allocator.destroy(own);
        self.own = null;
    }
};

pub const FormState = struct {
    value: ?[]u8 = null,
    /// The value is what an earlier type or limit made of the attribute; a new attribute still replaces it.
    value_is_default: bool = false,
    checked: ?bool = null,
    selected_index: ?usize = null,
    disabled: ?bool = null,
    /// Whether the user made the last change. Length limits apply only then.
    user_edited: bool = false,
    text: text_edit.TextState = .{},

    pub fn forgetValue(self: *FormState, allocator: std.mem.Allocator) void {
        if (self.value) |v| allocator.free(v);
        self.value = null;
        self.value_is_default = false;
    }

    pub fn deinit(self: *FormState, allocator: std.mem.Allocator) void {
        self.forgetValue(allocator);
        self.text.deinit(allocator);
    }
};

pub const Node = struct {
    kind: NodeKind,
    parent: NodeId = none,
    first_child: NodeId = none,
    last_child: NodeId = none,
    prev_sibling: NodeId = none,
    next_sibling: NodeId = none,
    /// The local name of an element.
    tag: []u8 = &.{},
    /// The namespace of an element, empty for HTML; `names.zig` reads it.
    namespace: []u8 = &.{},
    has_no_namespace: bool = false,
    /// The document it belongs to, `none` for that of the page; `documents.zig` reads it.
    document: NodeId = none,
    /// That document is not one of HTML, so names keep their case.
    in_xml: bool = false,
    /// On a document, the mode chosen by its parser, even if the DOCTYPE later changes.
    document_mode: html_mod.Document.Mode = .no_quirks,
    /// Of a document. That of the page has them only when it has templates.
    facts: ?*Facts = null,
    attrs: std.ArrayList(Attr) = .empty,
    text: []u8 = &.{},
    /// Whether a text is a CDATA section.
    is_cdata: bool = false,
    form_state: FormState = .{},
    hover: bool = false,
    focus: bool = false,
    is_document_fragment: bool = false,
    is_shadow_root: bool = false,
    shadow_mode: shadow.ShadowMode = .open,
    /// The element that a shadow root, or the content of a template, belongs to.
    shadow_host: NodeId = none,
    shadow_root: NodeId = none,
    /// The fragment with what is in a `<template>`.
    content: NodeId = none,
    /// Whether markup made the shadow root and script has not taken it over with `attachShadow`.
    shadow_declarative: bool = false,
    shadow_slot_assignment: shadow.SlotAssignment = .named,
    shadow_delegates_focus: bool = false,
    shadow_clonable: bool = false,
    shadow_serializable: bool = false,
    style_changed: packed struct {
        /// The element is in the list that `Dom.firstChangedStyle` starts.
        listed: bool = false,
        /// It is a `<style>` whose text or place changed.
        sheet: bool = false,
        /// Its style attribute changed.
        attribute: bool = false,
    } = .{},
    next_changed_style: NodeId = none,
    /// Something leads to it, as far as the search for unused nodes has come.
    kept: bool = false,
    /// What `style_sheets.zig` knows of the style sheet of the element.
    sheet: ?*style_sheets.Sheet = null,
    /// Counts the style sheets that the element had.
    sheet_version: u32 = 0,
    script: ScriptState = .{},
    file: FileState = .{},
    rare: Rare = .{},

    pub fn isDocumentFragment(self: *const Node) bool {
        return self.kind == .document and self.is_document_fragment;
    }

    /// Whether `text` is what script changes with `CharacterData`.
    pub fn isCharacterData(self: *const Node) bool {
        return switch (self.kind) {
            .text, .comment, .processing_instruction => true,
            .document, .doctype, .element => false,
        };
    }

    /// Whether inserting this node inserts its children instead.
    pub fn givesItsChildren(self: *const Node) bool {
        return self.isDocumentFragment() or self.isShadowRoot();
    }

    pub fn isShadowRoot(self: *const Node) bool {
        return self.kind == .document and self.is_shadow_root;
    }

    pub fn extendedKind(self: *const Node) ExtendedNodeKind {
        if (self.isShadowRoot()) return .shadow_root;
        if (self.isDocumentFragment()) return .document_fragment;
        return switch (self.kind) {
            .document => .document,
            .doctype => .doctype,
            .element => .element,
            .text => .text,
            .comment => .comment,
            .processing_instruction => .processing_instruction,
        };
    }

    /// W3C DOM Node.nodeType numeric constant.
    pub fn nodeType(self: *const Node) u16 {
        if (self.isDocumentFragment() or self.isShadowRoot()) return 11;
        return switch (self.kind) {
            .element => 1,
            .text => if (self.is_cdata) 4 else 3,
            .processing_instruction => 7,
            .comment => 8,
            .document => 9,
            .doctype => 10,
        };
    }

    /// The prefix of an element, empty for none.
    pub fn prefix(self: *const Node) []const u8 {
        return self.rare.get(.prefix) orelse "";
    }

    pub fn deinit(self: *Node, allocator: std.mem.Allocator) void {
        if (self.tag.len > 0) allocator.free(self.tag);
        if (self.namespace.len > 0) allocator.free(self.namespace);
        if (self.text.len > 0) allocator.free(self.text);
        self.rare.deinit(allocator);
        if (self.sheet) |sheet| sheet.destroy(allocator);
        for (self.attrs.items) |a| {
            a.deinit(allocator);
        }
        self.attrs.deinit(allocator);
        if (self.facts) |facts| facts.destroy(allocator);
        self.form_state.deinit(allocator);
    }
};
