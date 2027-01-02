const std = @import("std");
const html_mod = @import("html");
const forms = @import("forms.zig");
const custom_elements = @import("custom_elements.zig");
const shadow = @import("shadow.zig");
const documents = @import("documents.zig");
const dataset_mod = @import("dataset.zig");
const range_mod = @import("range.zig");
const selection_mod = @import("selection.zig");
const traversal = @import("traversal.zig");
const node_mod = @import("node.zig");
const class_list = @import("class_list.zig");
const markup = @import("markup.zig");
const node_store = @import("node_store.zig");
const node_table = @import("node_table.zig");
const unused_nodes = @import("unused_nodes.zig");
const node_position = @import("node_position.zig");
const insertion = @import("insertion.zig");
const insertion_rules = @import("insertion_rules.zig");
const changed_files = @import("changed_files.zig");
const changed_scripts = @import("changed_scripts.zig");
const changed_styles = @import("changed_styles.zig");
const style_attributes = @import("style_attributes.zig");
const style_sheets = @import("style_sheets.zig");
const attributes = @import("attributes.zig");
const text_content = @import("text_content.zig");
const text_limit = @import("text_limit.zig");
const names = @import("names.zig");
const xml_documents = @import("xml_documents.zig");
const query = @import("query.zig");
const mutation_notify = @import("mutation_notify.zig");
const focus_mod = @import("focus.zig");
const frame_documents = @import("frame_documents.zig");
const text_edit = @import("text_edit.zig");

pub const NodeId = node_mod.NodeId;
pub const Attr = node_mod.Attr;
pub const none = node_mod.none;
pub const window = node_mod.window;
pub const isWindow = node_mod.isWindow;
pub const Limits = node_mod.Limits;
pub const DomError = node_mod.DomError;
pub const NodeKind = node_mod.NodeKind;
pub const ExtendedNodeKind = node_mod.ExtendedNodeKind;
pub const GetRootNodeOptions = node_mod.GetRootNodeOptions;
pub const InsertPosition = node_mod.InsertPosition;
pub const Node = node_mod.Node;
pub const ClassList = class_list.ClassList;
pub const DOMTokenList = class_list.DOMTokenList;
const mapHtmlShadowMode = markup.mapHtmlShadowMode;
const allocNode = node_store.allocNode;
const nodeDepth = node_position.nodeDepth;

pub const Dom = struct {
    allocator: std.mem.Allocator,
    limits: Limits,
    /// Those of all documents that nodes can move between.
    nodes: *node_table.NodeTable,
    /// Whether `nodes` goes with this one.
    has_nodes: bool = true,
    /// Whether its window is gone.
    is_closed: bool = false,
    /// The embedder's own, about this window.
    host: ?*anyopaque = null,
    /// What events at its window are for.
    window_id: NodeId = window,
    /// How much more than their length texts of XML have stood for, ever since.
    expanded_bytes: usize = 0,
    root: NodeId = none,
    html_id: NodeId = none,
    head_id: NodeId = none,
    body_id: NodeId = none,
    /// The children of the document or of `html` changed since `refreshLandmarks`.
    landmarks_changed: bool = false,
    /// What the document of the page was made from; `documents.typeOf` reads it.
    page_type: documents.Type = .html,
    generation: u64 = 1,
    /// How often `generation` changed because of nothing but an attribute.
    attribute_changes: u64 = 0,
    active_element: NodeId = none,
    /// Where Tab continues while nothing has focus (HTML "sequential focus navigation starting
    /// point"): the last focused element, pressed place, or fragment target.
    focus_start: NodeId = none,
    focus_dispatch_depth: u8 = 0,
    /// The labels that are passing a click on to their controls, the latest first.
    passing_labels: ?*const forms.PassingLabel = null,
    first_changed_style: NodeId = none,
    last_changed_style: NodeId = none,
    first_changed_script: NodeId = none,
    last_changed_script: NodeId = none,
    first_changed_file: NodeId = none,
    last_changed_file: NodeId = none,
    /// Whether a `<meta>` was inserted or got an attribute since the host last cleared this.
    meta_changed: bool = true,
    selection: selection_mod.Selection = .{},
    /// The text field that the selection of the document is in, also after it lost the focus.
    selection_field: NodeId = none,
    /// The number or search field that the pointer is over, which shows its buttons.
    hover_field: NodeId = none,
    /// The invalid control whose message the user sees, until it loses the focus or its text is edited.
    reported_control: NodeId = none,
    /// Counts changes of selections and scrolling in text fields, which need no new layout.
    text_state_generation: u64 = 0,
    /// `select` and `selectionchange` events that are still to be fired.
    text_events: std.ArrayList(text_edit.PendingEvent) = .empty,
    /// The custom elements that script defined in the window.
    defined: custom_elements.Registry = .{},
    /// While listeners and default actions of a mouse or key event run.
    handling_input: bool = false,

    fn init(allocator: std.mem.Allocator, limits: Limits) DomError!Dom {
        const nodes = try allocator.create(node_table.NodeTable);
        nodes.* = .{};
        return .{ .allocator = allocator, .limits = limits, .nodes = nodes };
    }

    pub fn initEmpty(allocator: std.mem.Allocator, limits: Limits) DomError!Dom {
        var self: Dom = try .init(allocator, limits);
        errdefer self.deinit();
        self.root = try allocNode(&self, .{ .kind = .document });
        self.nodes.page = self.root;
        return self;
    }

    pub fn loadHtml(allocator: std.mem.Allocator, html: []const u8, limits: Limits) !Dom {
        var parsed = try html_mod.parse(allocator, html, limits.htmlLimits());
        defer parsed.deinit();
        return try fromParsed(allocator, &parsed, limits);
    }

    pub fn fromParsed(allocator: std.mem.Allocator, parsed: *const html_mod.Document, limits: Limits) !Dom {
        var self: Dom = try .init(allocator, limits);
        errdefer self.deinit();
        self.nodes.page = parsed.root;
        try takeParsed(&self, parsed);
        return self;
    }

    /// Takes the nodes of `parsed`, whose document becomes that of `self`, in their order. After an
    /// error some can be there, which nothing leads to.
    pub fn takeParsed(self: *Dom, parsed: *const html_mod.Document) !void {
        const allocator = self.allocator;
        const first = self.nodes.made;
        const count = parsed.nodes.items.len;
        if (count > self.limits.max_nodes -| self.nodes.count) return error.NodeLimitExceeded;
        var texts: usize = 0;
        for (parsed.nodes.items) |*src| {
            texts +|= src.tag.len +| src.text.len;
            // Include the namespace strings owned by live nodes, as in text_limit.bytesOf.
            if (src.namespace != .html) texts +|= if (src.namespace == .svg) names.svg.len else names.mathml.len;
            for (src.attrs) |attr| {
                texts +|= attr.name.len +| attr.value.len;
                if (src.namespace != .html) texts +|= text_limit.lengthOf(names.ofForeignAttribute(attr.name));
            }
        }
        if (first == 0) {
            if (texts > self.limits.max_text_bytes) return error.TextLimitExceeded;
            self.nodes.texts.added = texts;
        } else try text_limit.reserve(self, texts);
        const of = struct {
            fn of(base: NodeId, id: NodeId) NodeId {
                return if (id == none) none else base + id;
            }
        }.of;
        const document = if (first + parsed.root == self.nodes.page) none else first + parsed.root;
        for (parsed.nodes.items) |src| {
            var n = Node{
                .kind = switch (src.kind) {
                    .document, .document_fragment, .shadow_root => .document,
                    .doctype => .doctype,
                    .element => .element,
                    .text => .text,
                    .comment => .comment,
                    .processing_instruction => .processing_instruction,
                },
                .is_document_fragment = src.kind == .document_fragment,
                .is_shadow_root = src.kind == .shadow_root,
                .shadow_declarative = src.kind == .shadow_root,
                .shadow_mode = mapHtmlShadowMode(src.shadow_mode),
                .shadow_host = of(first, src.shadow_host),
                .shadow_root = of(first, src.shadow_root),
                .shadow_delegates_focus = src.shadow_delegates_focus,
                .shadow_clonable = src.shadow_clonable,
                .shadow_serializable = src.shadow_serializable,
                .parent = of(first, src.parent),
                .first_child = of(first, src.first_child),
                .last_child = of(first, src.last_child),
                .prev_sibling = of(first, src.prev_sibling),
                .next_sibling = of(first, src.next_sibling),
                .document = document,
            };
            errdefer n.deinit(allocator);

            if (src.tag.len > 0) {
                n.tag = try allocator.dupe(u8, src.tag);
            }
            if (src.text.len > 0) {
                n.text = try allocator.dupe(u8, src.text);
            }
            if (src.namespace != .html) {
                n.namespace = try allocator.dupe(u8, if (src.namespace == .svg) names.svg else names.mathml);
            }
            if (src.attrs.len > self.limits.max_attrs_per_node) return error.AttrLimitExceeded;
            for (src.attrs) |sa| {
                self.nodes.used_names.note(sa.name, sa.value);
                const namespace = if (src.namespace == .html) null else names.ofForeignAttribute(sa.name);
                const own = try node_mod.Attr.init(allocator, sa.name, sa.value, namespace);
                errdefer own.deinit(allocator);
                try n.attrs.append(allocator, own);
            }
            changed_scripts.noteParsed(&n);
            try custom_elements.noteParsed(self, &n);
            _ = try self.nodes.add(allocator, n);
        }
        self.root = first + parsed.root;
        self.nodes.at(self.root).document_mode = parsed.mode;
        self.html_id = of(first, parsed.html_id);
        self.head_id = of(first, parsed.head_id);
        self.body_id = of(first, parsed.body_id);
        try documents.takeParsedContents(self, parsed, first);
    }

    pub const loadXml = xml_documents.load;
    pub const parseXmlFragment = xml_documents.parseFragment;

    pub fn deinit(self: *Dom) void {
        self.selection.drop(self);
        self.text_events.deinit(self.allocator);
        self.defined.deinit(self.allocator);
        if (!self.has_nodes) return;
        self.nodes.deinit(self.allocator);
        self.allocator.destroy(self.nodes);
    }

    pub fn markDirty(self: *Dom) void {
        self.generation +%= 1;
        self.nodes.generation +%= 1;
    }

    pub fn get(self: *const Dom, id: NodeId) ?*const Node {
        return self.nodes.get(id);
    }

    pub fn getMut(self: *Dom, id: NodeId) ?*Node {
        return self.nodes.get(id);
    }

    pub fn isDocumentFragment(self: *const Dom, id: NodeId) bool {
        const n = self.get(id) orelse return false;
        return n.isDocumentFragment();
    }

    pub fn classList(self: *Dom, id: NodeId) ClassList {
        return .{ .dom = self, .node_id = id };
    }

    pub fn dataset(self: *Dom, id: NodeId) dataset_mod.Dataset {
        return .{ .doc = self, .node_id = id };
    }

    /// At the start of the document, until `Range.release`.
    pub fn createRange(self: *Dom) std.mem.Allocator.Error!*range_mod.Range {
        return range_mod.Range.create(self, self.root);
    }

    pub fn createTreeWalker(
        self: *const Dom,
        root_id: NodeId,
        what_to_show: u32,
        filter: ?traversal.NodeFilterFn,
        filter_ctx: ?*anyopaque,
    ) traversal.TreeWalker {
        return traversal.TreeWalker.init(self, root_id, what_to_show, filter, filter_ctx);
    }

    pub fn createNodeIterator(
        self: *const Dom,
        root_id: NodeId,
        what_to_show: u32,
        filter: ?traversal.NodeFilterFn,
        filter_ctx: ?*anyopaque,
    ) traversal.NodeIterator {
        return traversal.NodeIterator.init(self, root_id, what_to_show, filter, filter_ctx);
    }

    pub fn attachShadow(self: *Dom, host_id: NodeId, mode: shadow.ShadowMode) DomError!NodeId {
        return self.attachShadowWith(host_id, .{ .mode = mode });
    }

    /// The shadow root that script asks for. One that markup made is emptied and keeps what the markup
    /// said of it, whatever else is in `options`. That works once.
    pub fn attachShadowWith(self: *Dom, host_id: NodeId, options: shadow.Options) DomError!NodeId {
        const host = self.get(host_id) orelse return error.InvalidNode;
        const existing = host.shadow_root;
        if (existing == none) return self.addShadowRoot(host_id, options, false);
        const root = self.get(existing) orelse return error.InvalidNode;
        if (!root.shadow_declarative or root.shadow_mode != options.mode) return error.NotSupportedError;
        while (self.get(existing).?.first_child != none) {
            _ = try self.removeChild(existing, self.get(existing).?.first_child);
        }
        self.getMut(existing).?.shadow_declarative = false;
        return existing;
    }

    /// The shadow root that a template in markup says. Its host must have none yet.
    pub fn attachDeclarativeShadow(self: *Dom, host_id: NodeId, options: shadow.Options) DomError!NodeId {
        const host = self.get(host_id) orelse return error.InvalidNode;
        if (host.shadow_root != none) return error.NotSupportedError;
        return self.addShadowRoot(host_id, options, true);
    }

    fn addShadowRoot(self: *Dom, host_id: NodeId, options: shadow.Options, is_declarative: bool) DomError!NodeId {
        const host = self.get(host_id).?;
        if (host.kind != .element or !names.isHtml(host)) return error.NotSupportedError;
        if (!shadow.isValidShadowHostTag(host.tag)) return error.NotSupportedError;
        if (nodeDepth(self, host_id) >= self.limits.max_depth) return error.NestingLimitExceeded;

        const sr_id = try allocNode(self, .{
            .kind = .document,
            .is_shadow_root = true,
            .shadow_mode = options.mode,
            .shadow_host = host_id,
            .shadow_declarative = is_declarative,
            .shadow_delegates_focus = options.delegates_focus,
            .shadow_slot_assignment = options.slot_assignment,
            .shadow_clonable = options.clonable,
            .shadow_serializable = options.serializable,
        });
        documents.setDocument(self, self.nodes.at(sr_id), documents.documentOf(self, host_id));
        self.getMut(host_id).?.shadow_root = sr_id;
        self.markDirty();
        return sr_id;
    }

    pub fn shadowRoot(self: *const Dom, host_id: NodeId) ?NodeId {
        const host = self.get(host_id) orelse return null;
        if (host.shadow_root == none) return null;
        const sr = self.get(host.shadow_root) orelse return null;
        if (!sr.isShadowRoot() or sr.shadow_mode != .open) return null;
        return host.shadow_root;
    }

    pub fn internalShadowRoot(self: *const Dom, host_id: NodeId) ?NodeId {
        const host = self.get(host_id) orelse return null;
        if (host.shadow_root == none) return null;
        const sr = self.get(host.shadow_root) orelse return null;
        if (!sr.isShadowRoot()) return null;
        return host.shadow_root;
    }

    pub fn shadowHost(self: *const Dom, sr_id: NodeId) ?NodeId {
        const sr = self.get(sr_id) orelse return null;
        if (!sr.isShadowRoot() or sr.shadow_host == none) return null;
        return sr.shadow_host;
    }

    pub fn shadowMode(self: *const Dom, sr_id: NodeId) ?shadow.ShadowMode {
        const sr = self.get(sr_id) orelse return null;
        if (!sr.isShadowRoot()) return null;
        return sr.shadow_mode;
    }

    pub fn shadowDelegatesFocus(self: *const Dom, sr_id: NodeId) bool {
        const sr = self.get(sr_id) orelse return false;
        if (!sr.isShadowRoot()) return false;
        return sr.shadow_delegates_focus;
    }

    pub fn shadowClonable(self: *const Dom, sr_id: NodeId) bool {
        const sr = self.get(sr_id) orelse return false;
        if (!sr.isShadowRoot()) return false;
        return sr.shadow_clonable;
    }

    pub fn shadowSerializable(self: *const Dom, sr_id: NodeId) bool {
        const sr = self.get(sr_id) orelse return false;
        if (!sr.isShadowRoot()) return false;
        return sr.shadow_serializable;
    }

    pub fn isShadowRoot(self: *const Dom, id: NodeId) bool {
        const n = self.get(id) orelse return false;
        return n.isShadowRoot();
    }

    pub fn assignedSlot(self: *const Dom, node_id: NodeId) ?NodeId {
        return shadow.assignedSlot(self, node_id, true);
    }

    pub fn assignedNodes(
        self: *const Dom,
        allocator: std.mem.Allocator,
        slot_id: NodeId,
        opts: shadow.AssignedNodesOptions,
    ) ![]NodeId {
        return shadow.assignedNodes(allocator, self, slot_id, opts);
    }

    pub fn assignedElements(
        self: *const Dom,
        allocator: std.mem.Allocator,
        slot_id: NodeId,
        opts: shadow.AssignedNodesOptions,
    ) ![]NodeId {
        return shadow.assignedElements(allocator, self, slot_id, opts);
    }

    pub const createElement = node_store.createElement;
    pub const createElementNs = names.createElementNs;
    pub const createDoctype = names.createDoctype;
    pub const createTextNode = node_store.createTextNode;
    pub const createComment = node_store.createComment;
    pub const createCdataSection = node_store.createCdataSection;
    pub const createProcessingInstruction = node_store.createProcessingInstruction;
    pub const createDocumentFragment = node_store.createDocumentFragment;
    pub const cloneNode = node_store.cloneNode;
    pub const cloneInto = node_store.cloneInto;

    pub const createDocument = documents.createDocument;
    pub const documentOf = documents.documentOf;
    pub const factsOf = documents.factsOf;
    pub const typeOf = documents.typeOf;
    pub const isDocument = documents.isDocument;
    pub const isInDocument = documents.isInDocument;
    pub const isInert = documents.isInert;
    pub const openFrame = frame_documents.openFrame;
    pub const otherView = frame_documents.otherView;
    pub const closeFrame = frame_documents.closeFrame;
    pub const viewOf = frame_documents.viewOf;
    pub const adopt = documents.adopt;

    pub const needsFreeing = unused_nodes.needsFreeing;
    pub const isWorthFreeing = unused_nodes.isWorthFreeing;
    pub const holdNodes = unused_nodes.holdNodes;
    pub const keepTree = unused_nodes.keepTree;
    pub const keepNodesIn = unused_nodes.keepNodesIn;
    pub const freeUnkept = unused_nodes.freeUnkept;

    pub const obstacle = insertion_rules.obstacle;
    pub const obstacleOf = insertion_rules.obstacleOf;

    pub const findLandmarks = node_position.findLandmarks;
    pub const refreshLandmarks = node_position.refreshLandmarks;
    pub const isConnected = node_position.isConnected;
    pub const isAncestor = node_position.isAncestor;
    pub const rootOfTree = node_position.rootOfTree;
    pub const getRootNode = node_position.getRootNode;

    pub const appendChild = insertion.appendChild;
    pub const insertBefore = insertion.insertBefore;
    pub const replaceChild = insertion.replaceChild;
    pub const replaceContents = insertion.replaceContents;
    pub const removeChild = insertion.removeChild;
    pub const insertAdjacentElement = insertion.insertAdjacentElement;

    pub const firstChangedStyle = changed_styles.firstChangedStyle;
    pub const dropChangedStyle = changed_styles.dropChangedStyle;
    pub const takeChangedScript = changed_scripts.takeChangedScript;
    pub const takeChangedFile = changed_files.takeChangedFile;

    pub const hasSheet = style_sheets.hasSheet;
    pub const sheetText = style_sheets.sheetText;
    pub const sheetVersion = style_sheets.sheetVersion;
    pub const sheetMedia = style_sheets.sheetMedia;
    pub const sheetTitle = style_sheets.sheetTitle;
    pub const isAlternateSheet = style_sheets.isAlternateSheet;
    pub const isSheetDisabled = style_sheets.isSheetDisabled;
    pub const setLinkedSheet = style_sheets.setLinkedSheet;
    pub const setSheetText = style_sheets.setSheetText;
    pub const setSheetMedia = style_sheets.setSheetMedia;
    pub const setSheetDisabled = style_sheets.setSheetDisabled;

    pub const styleText = style_attributes.styleText;
    pub const setStyleText = style_attributes.setStyleText;
    pub const allowStyleAttribute = style_attributes.allowStyleAttribute;

    pub const getAttribute = attributes.getAttribute;
    pub const hasAttribute = attributes.hasAttribute;
    pub const setAttribute = attributes.setAttribute;
    pub const getNonce = attributes.getNonce;
    pub const setNonce = attributes.setNonce;
    pub const removeAttribute = attributes.removeAttribute;
    pub const setAttributeNs = attributes.setAttributeNs;
    pub const setAttributeAt = attributes.setAttributeAt;
    pub const removeAttributeAt = attributes.removeAttributeAt;

    pub const classListContains = class_list.classListContains;
    pub const classListLength = class_list.classListLength;
    pub const classListItem = class_list.classListItem;
    pub const classListAdd = class_list.classListAdd;
    pub const classListRemove = class_list.classListRemove;
    pub const classListToggle = class_list.classListToggle;
    pub const classListToggleForce = class_list.classListToggleForce;
    pub const classListReplace = class_list.classListReplace;

    pub const getTextContent = text_content.getTextContent;
    pub const getChildText = text_content.getChildText;
    pub const setTextContent = text_content.setTextContent;
    pub const appendText = text_content.appendText;
    pub const replaceData = text_content.replaceData;
    pub const splitText = text_content.splitText;
    pub const joinTexts = text_content.joinTexts;

    pub const fragmentContext = markup.fragmentContext;
    pub const insertAdjacentHTML = markup.insertAdjacentHTML;
    pub const getInnerHTML = markup.getInnerHTML;
    pub const setInnerHTML = markup.setInnerHTML;

    pub const getElementById = query.getElementById;
    pub const getElementByIdIn = query.getElementByIdIn;
    pub const findElementById = query.findElementById;
    pub const getElementsByTagName = query.getElementsByTagName;
    pub const getElementsByClassName = query.getElementsByClassName;
    pub const firstSelectorMatch = query.firstMatch;
    pub const findBySelector = query.find;
    pub const matches = query.matches;
    pub const isValidSelector = query.isValidSelector;
    pub const closest = query.closest;
    pub const querySelector = query.querySelector;
    pub const querySelectorAll = query.querySelectorAll;
    pub const querySelectorIn = query.querySelectorIn;
    pub const querySelectorAllIn = query.querySelectorAllIn;

    pub const attachObserver = mutation_notify.attachObserver;
    pub const hasPendingMutationRecords = mutation_notify.hasPendingMutationRecords;
    pub const deliverMutationRecords = mutation_notify.deliverMutationRecords;
    pub const takeLateError = mutation_notify.takeLateError;
    pub const watchIterator = mutation_notify.watchIterator;
    pub const dropIterator = mutation_notify.dropIterator;

    pub const tabIndex = focus_mod.tabIndex;
    pub const isElementDisabled = focus_mod.isElementDisabled;
    pub const isFocusable = focus_mod.isFocusable;
    pub const isTabbable = focus_mod.isTabbable;
    pub const activeElement = focus_mod.activeElement;
    pub const focus = focus_mod.focus;
    pub const blur = focus_mod.blur;
    pub const commitTextEdit = focus_mod.commitTextEdit;
    pub const Visibility = focus_mod.Visibility;
    pub const focusWithEvents = focus_mod.focusWithEvents;
    pub const focusVisibleWithEvents = focus_mod.focusVisibleWithEvents;
    pub const blurWithEvents = focus_mod.blurWithEvents;
    pub const focusableOrder = focus_mod.focusableOrder;
    pub const TabbableAround = focus_mod.TabbableAround;
    pub const tabbableAround = focus_mod.tabbableAround;
    pub const focusNext = focus_mod.focusNext;
    pub const focusPrev = focus_mod.focusPrev;
};
