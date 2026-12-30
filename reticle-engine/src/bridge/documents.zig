//! Documents without a window: where `DOMParser`, `document.implementation` and `new Document()` get
//! them, and what every document says of its own tree and address. `documents.zig` of the DOM has
//! their shape.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const net_mod = @import("net");
const bridge_mod = @import("../bridge.zig");
const content = @import("content.zig");
const dom_markup = @import("../dom_markup.zig");
const loads_mod = @import("../engine/loads.zig");
const members = @import("members.zig");
const node_lists = @import("node_lists.zig");
const node_state = @import("node_state.zig");
const nodes = @import("nodes.zig");
const tree_reading = @import("tree_reading.zig");
const xml = @import("xml.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const Dom = dom_runtime_mod.Dom;
const JsObject = js_mod.value.JsObject;
const NodeId = dom_runtime_mod.NodeId;
const Type = dom_runtime_mod.documents.Type;
const Value = js_mod.Value;
const getter = members.getter;
const method = members.method;
const names = dom_runtime_mod.names;
const none = dom_runtime_mod.none;

pub const implementation: []const members.Member = &.{
    method("createHTMLDocument", 0, createHtmlDocument),
    method("createDocument", 2, createDocument),
};

pub const parser: []const members.Member = &.{method("parseFromString", 2, parseFromString)};

pub const statics: []const members.Member = &.{.{ .name = "parseHTMLUnsafe", .length = 1, .call = parseHtmlUnsafe, .is_static = true }};

pub const template: []const members.Member = &.{getter("content", contentOf)};

/// What script got from a document that others have too.
pub const Kept = struct {
    implementation: ?*JsObject = null,
    lists: std.EnumArray(node_lists.OfDocument, ?*JsObject) = .initFill(null),
};

const Implementations = js_mod.internal.Slot(struct { document: *JsObject }, "DOMImplementation");
const Parsers = js_mod.internal.Slot(struct { page: NodeId }, "DOMParser");

pub fn isImplementation(val: Value) bool {
    return Implementations.of(val) != null;
}

pub fn isParser(val: Value) bool {
    return Parsers.of(val) != null;
}

/// `obj` is the object of a document.
pub fn keptOf(bridge: *Bridge, obj: *JsObject) !*Kept {
    const state = try node_state.stateOf(bridge, obj);
    if (state.of_document) |kept| return kept;
    const kept = try bridge.js.inner.heap.alloc().create(Kept);
    kept.* = .{};
    state.of_document = kept;
    return kept;
}

pub fn implementationOf(it: *Call) !Value {
    const kept = try keptOf(it.bridge, it.object());
    if (kept.implementation == null) {
        const proto = try it.bridge.interfacePrototype(.DOMImplementation);
        kept.implementation = (try Implementations.create(it.vm, proto, .{ .document = it.object() })).object;
    }
    return .{ .object = kept.implementation.? };
}

/// The document whose `implementation` this is.
pub fn documentOfImplementation(it: *const Call) NodeId {
    return node_state.Slot.of(.{ .object = Implementations.of(it.this).?.document }).?.node;
}

/// Whether the document has a window, as those of the page and its frames do.
pub fn isPage(it: *const Call) bool {
    return it.id == it.dom().root and !it.dom().is_closed;
}

pub fn isXml(dom: *const Dom, document: NodeId) bool {
    return dom.typeOf(document) != .html;
}

/// `new Document()`.
pub fn construct(bridge: *Bridge) !NodeId {
    return try bridge.dom.createDocument(.{ .type = .xml, .is_plain = true });
}

pub fn constructParser(bridge: *Bridge, proto: *JsObject) !Value {
    return try Parsers.create(&bridge.js.inner, proto, .{ .page = bridge.dom.root });
}

fn appendElement(dom: *Dom, parent: NodeId, tag: []const u8) !NodeId {
    const id = try dom.createElement(tag);
    try dom.appendChild(parent, id);
    return id;
}

fn createHtmlDocument(it: *Call) !Value {
    const title = if (it.arg(0) == .undefined) null else try it.text(0);
    const dom = it.dom();
    const document = try dom.createDocument(.{});
    try dom.appendChild(document, try dom.createDoctype("html"));
    const html = try appendElement(dom, document, "html");
    const head = try appendElement(dom, html, "head");
    if (title) |text| {
        const element = try appendElement(dom, head, "title");
        try it.vm.chargeBytes(text.len);
        try dom.appendChild(element, try dom.createTextNode(text));
    }
    _ = try appendElement(dom, html, "body");
    return try it.wrap(document);
}

fn createDocument(it: *Call) !Value {
    const namespace = try it.nullableText(0);
    const name = try it.textOrEmpty(1);
    const dom = it.dom();
    const doctype = if (it.arg(2).isNullish()) none else it.optionalNode(2) orelse return it.wrongType(2, "DocumentType");
    if (doctype != none and dom.get(doctype).?.kind != .doctype) return it.wrongType(2, "DocumentType");
    if (name.len > 0) try checkName(it, namespace, name);
    const kind: Type = if (std.mem.eql(u8, namespace, names.html)) .xhtml else if (std.mem.eql(u8, namespace, names.svg)) .svg else .xml;
    const document = try dom.createDocument(.{ .type = kind });
    if (doctype != none) {
        try nodes.detach(it, doctype);
        try dom.appendChild(document, doctype);
    }
    if (name.len > 0) try dom.appendChild(document, try dom.createElementNs(namespace, name));
    return try it.wrap(document);
}

/// Whether an element can have the name in the namespace, which is empty for none.
pub fn checkName(it: *Call, namespace: []const u8, name: []const u8) !void {
    const local = if (std.mem.indexOfScalar(u8, name, ':')) |colon| name[colon + 1 ..] else name;
    if (!names.isValidElementName(local) or local.len + 1 == name.len) {
        return it.fail("InvalidCharacterError", "The qualified name provided ('{s}') contains the invalid character.", .{name});
    }
    if (!names.mayBeIn(if (namespace.len == 0) null else namespace, name)) {
        return it.fail("NamespaceError", "The namespace URI provided ('{s}') is not valid for the qualified name provided ('{s}').", .{ namespace, name });
    }
}

fn parseFromString(it: *Call) !Value {
    const text = try it.text(0);
    const wanted = try it.text(1);
    for (std.enums.values(Type)) |known| {
        if (!std.mem.eql(u8, wanted, known.mime())) continue;
        if (known != .html) return try xml.parseDocument(it, text, known, it.bridge.current_url.*);
        return try parse(it, text, it.bridge.current_url.*, false);
    }
    return it.fail("TypeError", "The provided value '{s}' is not a valid enum value of type SupportedType.", .{wanted});
}

fn parseHtmlUnsafe(it: *Call) !Value {
    return try parse(it, try it.text(0), "", true);
}

/// `text` as an HTML document without a window.
pub fn parse(it: *Call, text: []const u8, address: []const u8, shadow_roots: bool) !Value {
    try it.vm.chargeElements(content.parse_cost *| text.len);
    const document = try it.dom().createDocument(.{ .url = address });
    try dom_markup.parseInto(it.dom(), document, text, shadow_roots);
    return try it.wrap(document);
}

/// A copy of the document of `this`, which has the address but not the window of the page.
pub fn copy(it: *Call, deep: bool) !NodeId {
    const allocator = it.bridge.allocator;
    const base = try baseOf(it.bridge, it.id);
    defer allocator.free(base);
    const made = try nodes.copy(it, it.id, deep, it.id);
    const facts = it.dom().factsOf(made).?;
    if (isPage(it)) facts.url = try allocator.dupe(u8, it.bridge.current_url.*);
    const old = facts.base;
    facts.base = try allocator.dupe(u8, base);
    allocator.free(old);
    return made;
}

fn contentOf(it: *Call) !Value {
    return try it.wrap(it.node().content);
}

// The address.

pub fn urlOf(bridge: *Bridge, document: NodeId) []const u8 {
    const facts = bridge.dom.factsOf(document) orelse return bridge.current_url.*;
    return if (facts.url.len > 0) facts.url else "about:blank";
}

/// What the first `<base>` with an address says.
pub fn baseHref(bridge: *Bridge, document: NodeId) !?[]const u8 {
    const dom = bridge.dom;
    // The page is as `engine/loads.zig` has it.
    const top = if (document == dom.root) dom.head_id else document;
    if (dom.get(top) == null) return null;
    var steps: usize = 0;
    var cur = dom.get(top).?.first_child;
    const found = while (cur != none) : (cur = node_lists.nextInTree(dom, top, cur)) {
        steps += 1;
        const n = dom.get(cur).?;
        if (n.kind != .element or !names.isHtml(n) or !std.mem.eql(u8, n.tag, "base")) continue;
        if (dom.getAttribute(cur, "href")) |href| break href;
    } else null;
    try bridge.js.inner.chargeElements(steps);
    return found;
}

/// Where addresses start in a document without a `<base>`.
pub fn startOf(bridge: *Bridge, document: NodeId) []const u8 {
    if (document == bridge.dom.root) if (bridge.main().base_url) |own| return own;
    if (bridge.dom.factsOf(document)) |facts| if (facts.base.len > 0) return facts.base;
    return urlOf(bridge, document);
}

/// Where the relative addresses of a document start. The caller frees it.
pub fn baseOf(bridge: *Bridge, document: NodeId) ![]u8 {
    const start = startOf(bridge, document);
    if (try baseHref(bridge, document)) |href| {
        if (try resolve(bridge, start, href, .utf8)) |found| {
            if (!std.mem.startsWith(u8, found, "data:") and !std.mem.startsWith(u8, found, "javascript:")) return found;
            bridge.allocator.free(found);
        }
    }
    return try bridge.allocator.dupe(u8, start);
}

/// `encoding` is that of the document whose script gives the address.
pub fn resolve(bridge: *Bridge, base: []const u8, raw: []const u8, encoding: net_mod.charset.Encoding) !?[]u8 {
    bridge.js.inner.noteElements(loads_mod.addressCost(base, raw));
    const text = std.mem.trim(u8, raw, " \t\r\n\x0c");
    if (!std.mem.startsWith(u8, base, "about:")) {
        bridge.js.inner.noteElements(loads_mod.encodingCost(text, encoding));
        return try loads_mod.resolveIn(bridge.allocator, base, text, encoding);
    }
    // Nothing is relative to it.
    const parsed = net_mod.url.Url.parse(text) catch return null;
    var buf: [net_mod.url.max_url_bytes]u8 = undefined;
    return try bridge.allocator.dupe(u8, parsed.formatHrefWithFragment(&buf) catch return null);
}

/// The address that a text of a node stands for in its document, or null when it is none. The
/// caller frees it.
pub fn resolveAt(bridge: *Bridge, node: NodeId, raw: []const u8) !?[]u8 {
    const document = bridge.dom.documentOf(node);
    if (document == bridge.dom.root) {
        const ask = bridge.host.resolve_url orelse return try bridge.allocator.dupe(u8, raw);
        return try ask(bridge.host.ctx, raw);
    }
    const base = try baseOf(bridge, document);
    defer bridge.allocator.free(base);
    return try resolve(bridge, base, raw, .utf8);
}

pub fn url(it: *Call) !Value {
    return try it.string(urlOf(it.bridge, it.id));
}

/// `Node.baseURI`.
pub fn baseUri(it: *Call) !Value {
    const base = try baseOf(it.bridge, it.dom().documentOf(it.id));
    defer it.bridge.allocator.free(base);
    return try it.string(base);
}

// The tree.

/// The `html` element of a document, or `none`.
pub fn htmlOf(dom: *const Dom, document: NodeId) NodeId {
    const id = tree_reading.elementAmong(dom, dom.get(document).?.first_child, .next);
    const n = dom.get(id) orelse return none;
    return if (names.isHtml(n) and std.mem.eql(u8, names.localName(n), "html")) id else none;
}

fn childOfHtml(bridge: *Bridge, document: NodeId, tags: []const []const u8) !NodeId {
    const dom = bridge.dom;
    var steps: usize = 0;
    var cur = (dom.get(htmlOf(dom, document)) orelse return none).first_child;
    while (dom.get(cur)) |n| : (cur = n.next_sibling) {
        steps += 1;
        if (n.kind != .element or !names.isHtml(n)) continue;
        for (tags) |tag| if (std.mem.eql(u8, names.localName(n), tag)) {
            try bridge.js.inner.chargeElements(steps);
            return cur;
        };
    }
    try bridge.js.inner.chargeElements(steps);
    return none;
}

pub fn headOf(bridge: *Bridge, document: NodeId) !NodeId {
    return if (document == bridge.dom.root) bridge.dom.head_id else try childOfHtml(bridge, document, &.{"head"});
}

pub fn bodyOf(bridge: *Bridge, document: NodeId) !NodeId {
    return if (document == bridge.dom.root) bridge.dom.body_id else try childOfHtml(bridge, document, &.{ "body", "frameset" });
}

fn isSvg(dom: *const Dom, id: NodeId, name: []const u8) bool {
    const n = dom.get(id) orelse return false;
    return n.kind == .element and std.mem.eql(u8, n.namespace, names.svg) and std.mem.eql(u8, names.localName(n), name);
}

/// The element that has the title of the document, or `none`.
fn titleElement(dom: *const Dom, document: NodeId) NodeId {
    const top = tree_reading.elementAmong(dom, (dom.get(document) orelse return none).first_child, .next);
    if (isSvg(dom, top, "svg")) {
        var child = dom.get(top).?.first_child;
        while (dom.get(child)) |n| : (child = n.next_sibling) if (isSvg(dom, child, "title")) return child;
        return none;
    }
    var cur = top;
    while (cur != none) : (cur = node_lists.nextInTree(dom, document, cur)) {
        const n = dom.get(cur).?;
        if (n.kind == .element and names.isHtml(n) and std.mem.eql(u8, n.tag, "title")) return cur;
    }
    return none;
}

/// `document.title`, which the caller frees.
pub fn titleOf(allocator: std.mem.Allocator, dom: *const Dom, document: NodeId) ![]u8 {
    const text = try dom.getChildText(allocator, titleElement(dom, document));
    var len: usize = 0;
    var words = std.mem.tokenizeAny(u8, text, " \t\n\r\x0c");
    while (words.next()) |word| {
        if (len > 0) {
            text[len] = ' ';
            len += 1;
        }
        std.mem.copyForwards(u8, text[len..], word);
        len += word.len;
    }
    return allocator.realloc(text, len) catch |err| {
        allocator.free(text);
        return err;
    };
}

pub fn setTitle(bridge: *Bridge, document: NodeId, text: []const u8) !void {
    const dom = bridge.dom;
    const top = tree_reading.elementAmong(dom, dom.get(document).?.first_child, .next);
    const is_svg = isSvg(dom, top, "svg");
    // Any other document keeps the title that it has.
    if (!is_svg and !names.isHtml(dom.get(top) orelse return)) return;
    var id = titleElement(dom, document);
    if (id == none) {
        if (is_svg) {
            id = try dom.createElementNs(names.svg, "title");
            try dom.insertBefore(top, id, dom.get(top).?.first_child);
        } else {
            const head = try headOf(bridge, document);
            if (head == none) return;
            id = try dom.createElement("title");
            try dom.appendChild(head, id);
        }
    }
    try dom.setTextContent(id, text);
}
