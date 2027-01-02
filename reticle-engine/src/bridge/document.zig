//! `document`, its doctype and `document.implementation`. What only the page has is in
//! `document_facts.zig`, and where other documents come from in `documents.zig`.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const html_mod = @import("html");
const js_mod = @import("js");
const charset = @import("net").charset;
const bridge_mod = @import("../bridge.zig");
const attribute_nodes = @import("attribute_nodes.zig");
const custom_elements = @import("custom_elements.zig");
const documents = @import("documents.zig");
const font_set = @import("font_set.zig");
const host_fn_mod = @import("host_fn.zig");
const interface_names = @import("interface_names.zig");
const members = @import("members.zig");
const nodes = @import("nodes.zig");
const tree_reading = @import("tree_reading.zig");

const NodeId = dom_runtime_mod.NodeId;
const DomEvent = dom_runtime_mod.Event;
const Node = dom_runtime_mod.Node;
const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const accessor = members.accessor;
const boolean = members.boolean;
const getter = members.getter;
const method = members.method;
const names = dom_runtime_mod.names;
const none = dom_runtime_mod.none;

pub const document: []const members.Member = &.{
    getter("implementation", documents.implementationOf),
    getter("URL", documents.url),
    getter("documentURI", documents.url),
    getter("compatMode", compatMode),
    getter("characterSet", characterSet),
    getter("charset", characterSet),
    getter("inputEncoding", characterSet),
    getter("contentType", contentType),
    getter("doctype", doctypeOf),
    getter("documentElement", documentElement),
    getter("defaultView", defaultView),
    accessor("body", body, setBody),
    getter("head", head),
    accessor("title", title, setTitle),
    getter("readyState", readyState),
    getter("activeElement", activeElement),
    method("adoptNode", 1, adoptNode),
    method("createAttribute", 1, attribute_nodes.createAttribute),
    method("createAttributeNS", 2, attribute_nodes.createAttributeNs),
    method("createComment", 1, createComment),
    method("createCDATASection", 1, createCdataSection),
    method("createProcessingInstruction", 2, createProcessingInstruction),
    method("createDocumentFragment", 0, createDocumentFragment),
    method("createElement", 1, createElement),
    method("createElementNS", 2, createElementNs),
    method("createTextNode", 1, createTextNode),
    method("importNode", 1, importNode),
};

pub const doctype: []const members.Member = &.{
    getter("name", doctypeName),
    getter("publicId", publicId),
    getter("systemId", systemId),
};

pub const implementation: []const members.Member = documents.implementation ++ &[_]members.Member{
    method("createDocumentType", 3, createDocumentType),
    method("hasFeature", 0, hasFeature),
};

/// `setReadyState` for a document without a window.
pub fn setReadyStateOf(self: *Bridge, id: NodeId, state_name: []const u8) !void {
    (self.dom.factsOf(id) orelse return).ready_state = state_name;
    var event: DomEvent = .{ .type_name = "readystatechange", .bubbles = false, .cancelable = false, .is_trusted = true };
    _ = try self.events.dispatch(self.dom, id, &event);
}

/// Listeners hear of the new state.
pub fn setReadyState(self: *Bridge, state_name: []const u8) !void {
    self.ready_state = state_name;
    try font_set.noteReadyState(self);
    for (self.worlds.items) |world| try font_set.noteReadyState(world);
    if (self.dom.root == none) return;
    var event: DomEvent = .{ .type_name = "readystatechange", .bubbles = false, .cancelable = false, .is_trusted = true };
    _ = try self.events.dispatch(self.dom, self.dom.root, &event);
}

pub fn dispatchDocumentLifecycleEvent(self: *Bridge, event_type: []const u8) !void {
    if (self.dom.root == dom_runtime_mod.none) return;
    if (std.mem.eql(u8, event_type, "load")) return self.dispatchWindowEvent(event_type, null);
    var ev = DomEvent{
        .type_name = event_type,
        .bubbles = true,
        .cancelable = false,
        .is_trusted = true,
    };
    _ = try self.events.dispatch(self.dom, self.dom.root, &ev);
}

pub fn readDomTitleAlloc(self: *const Bridge) ![]u8 {
    return documents.titleOf(self.allocator, self.dom, self.dom.root);
}

pub fn writeDomTitle(self: *Bridge, new_title: []const u8) !void {
    return documents.setTitle(self, self.dom.root, new_title);
}

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const doc_obj = (try host_fn_mod.NodeObject.create(vm, try self.interfacePrototype(interface_names.ofDocument(self.dom, self.dom.root)), .{ .node = self.dom.root })).object;
    self.doc_obj = doc_obj;
    try self.shared.wrappers.put(self.allocator, .of(self, self.dom.root), .{ .obj = doc_obj });
}

fn characterSet(it: *Call) !Value {
    // One without a window was made of text.
    return try it.shared(if (it.id == it.dom().root) charset.nameOf(it.bridge.encoding) else "UTF-8");
}

fn contentType(it: *Call) !Value {
    return try it.shared(dom_runtime_mod.documents.mimeOf(it.dom(), it.id));
}

fn doctypeId(it: *Call) NodeId {
    var cur = it.node().first_child;
    while (it.dom().get(cur)) |n| : (cur = n.next_sibling) if (n.kind == .doctype) break;
    return cur;
}

fn compatMode(it: *Call) !Value {
    return try it.shared(if (it.node().document_mode == .quirks) "BackCompat" else "CSS1Compat");
}

fn doctypeOf(it: *Call) !Value {
    return try it.wrap(doctypeId(it));
}

fn documentElement(it: *Call) !Value {
    return try it.wrap(tree_reading.elementAmong(it.dom(), it.node().first_child, .next));
}

fn defaultView(it: *Call) !Value {
    if (!documents.isPage(it)) return .null_val;
    return if (it.bridge.window_obj) |window| .{ .object = window } else .null_val;
}

fn head(it: *Call) !Value {
    return try it.wrap(try documents.headOf(it.bridge, it.id));
}

fn body(it: *Call) !Value {
    return try it.wrap(try documents.bodyOf(it.bridge, it.id));
}

fn setBody(it: *Call) !Value {
    const doc = it.dom();
    const new = it.optionalNode(0) orelse none;
    if (new == none and it.arg(0) != .null_val) return it.fail("TypeError", "Failed to convert value to 'HTMLElement'.", .{});
    const n = doc.get(new) orelse return it.fail("HierarchyRequestError", "The 1st argument provided is either null, or an invalid HTMLElement object.", .{});
    if (n.kind != .element or !names.isHtml(n)) return it.fail("TypeError", "Failed to convert value to 'HTMLElement'.", .{});
    if (!std.mem.eql(u8, n.tag, "body") and !std.mem.eql(u8, n.tag, "frameset")) {
        return it.fail("HierarchyRequestError", "The new body element is of type '{s}'. It must be either a 'BODY' or 'FRAMESET' element.", .{(try tree_reading.nameOf(it, new)).string.bytes});
    }
    const old = try documents.bodyOf(it.bridge, it.id);
    if (old == new) return .undefined;
    const html = documents.htmlOf(doc, it.id);
    if (html == none) return it.fail("HierarchyRequestError", "No document element exists.", .{});
    if (old != none) {
        try it.bridge.leaveFocus(old, .itself);
        if (doc.get(old).?.parent == html) _ = try doc.replaceChild(html, new, old);
    } else try doc.appendChild(html, new);
    doc.findLandmarks();
    return .undefined;
}

fn title(it: *Call) !Value {
    try it.vm.chargeElements(4 * it.dom().nodes.count);
    const text = try documents.titleOf(it.bridge.allocator, it.dom(), it.id);
    defer it.bridge.allocator.free(text);
    return try it.string(text);
}

fn setTitle(it: *Call) !Value {
    const text = try it.text(0);
    try it.vm.chargeElements(4 * it.dom().nodes.count);
    documents.setTitle(it.bridge, it.id, text) catch |err| return it.bridge.refused(err, .undefined);
    return .undefined;
}

fn readyState(it: *Call) !Value {
    return try it.shared(if (it.dom().factsOf(it.id)) |facts| facts.ready_state else it.bridge.main().ready_state);
}

fn activeElement(it: *Call) !Value {
    const doc = it.dom();
    if (!documents.isPage(it)) {
        const own = try documents.bodyOf(it.bridge, it.id);
        return if (own == none) try documentElement(it) else try it.wrap(own);
    }
    // An element that was disabled keeps the focus until the next frame.
    const id = doc.active_element;
    // Outside its shadow tree, focus shows only as the host.
    if (doc.isConnected(id)) return try it.wrap(dom_runtime_mod.shadow.retarget(doc, id, doc.root));
    for ([_]NodeId{ doc.body_id, doc.html_id }) |fallback| {
        if (doc.isConnected(fallback)) return try it.wrap(fallback);
    }
    return .null_val;
}

fn createElement(it: *Call) !Value {
    const tag = try it.text(0);
    const is = try custom_elements.isOption(it, 1);
    try checkTag(it, tag);
    const kind = it.dom().typeOf(it.id);
    if (!it.dom().nodes.custom.isUnused() and (kind == .html or kind == .xhtml)) {
        const allocator = it.bridge.allocator;
        const local = if (kind == .html) try std.ascii.allocLowerString(allocator, tag) else try allocator.dupe(u8, tag);
        defer allocator.free(local);
        if (try custom_elements.create(it, "", local, is)) |made| return made;
    }
    const id = switch (kind) {
        .html => try it.dom().createElement(tag),
        .xhtml => try it.dom().createElementNs(names.html, tag),
        else => try it.dom().createElementNs(null, tag),
    };
    if (is) |text| try dom_runtime_mod.custom_elements.setIs(it.dom(), it.dom().getMut(id).?, text);
    return try wrapNew(it, id);
}

/// The object of a new node, which gets the document of `this`.
fn wrapNew(it: *Call, id: NodeId) !Value {
    try it.dom().adopt(id, it.id);
    return try it.wrap(id);
}

fn checkTag(it: *Call, tag: []const u8) !void {
    if (!names.isValidElementName(tag)) return it.fail("InvalidCharacterError", "The tag name provided ('{s}') is not a valid name.", .{tag});
}

fn createElementNs(it: *Call) !Value {
    const namespace = try it.nullableText(0);
    const name = try it.text(1);
    const is = try custom_elements.isOption(it, 2);
    try documents.checkName(it, namespace, name);
    if (!it.dom().nodes.custom.isUnused() and std.mem.eql(u8, namespace, names.html)) {
        const colon = std.mem.indexOfScalar(u8, name, ':');
        const prefix, const local = if (colon) |at| .{ name[0..at], name[at + 1 ..] } else .{ "", name };
        if (try custom_elements.create(it, prefix, local, is)) |made| return made;
    }
    const id = try it.dom().createElementNs(namespace, name);
    if (is) |text| try dom_runtime_mod.custom_elements.setIs(it.dom(), it.dom().getMut(id).?, text);
    return try wrapNew(it, id);
}

fn createTextNode(it: *Call) !Value {
    const text = try it.text(0);
    try it.vm.chargeBytes(text.len);
    return try wrapNew(it, try it.dom().createTextNode(text));
}

fn createComment(it: *Call) !Value {
    const text = try it.text(0);
    try it.vm.chargeBytes(text.len);
    return try wrapNew(it, try it.dom().createComment(text));
}

fn createCdataSection(it: *Call) !Value {
    const text = try it.text(0);
    if (!documents.isXml(it.dom(), it.id)) return it.fail("NotSupportedError", "This operation is not supported for HTML documents.", .{});
    if (std.mem.indexOf(u8, text, "]]>") != null) return it.fail("InvalidCharacterError", "String cannot contain ']]>' since that is the end delimiter of a CData section.", .{});
    try it.vm.chargeBytes(text.len);
    return try wrapNew(it, try it.dom().createCdataSection(text));
}

fn createProcessingInstruction(it: *Call) !Value {
    const target = try it.text(0);
    const data = try it.text(1);
    if (!html_mod.xml.chars.isName(target)) return it.fail("InvalidCharacterError", "The target provided ('{s}') is not a valid name.", .{target});
    if (std.mem.indexOf(u8, data, "?>") != null) return it.fail("InvalidCharacterError", "The data provided ('{s}') contains '?>'.", .{data});
    try it.vm.chargeBytes(target.len +| data.len);
    return try wrapNew(it, try it.dom().createProcessingInstruction(target, data));
}

fn createDocumentFragment(it: *Call) !Value {
    return try wrapNew(it, try it.dom().createDocumentFragment());
}

fn importNode(it: *Call) !Value {
    if (try attribute_nodes.import(it)) |attribute| return attribute;
    const id = try it.nodeArg(0);
    const deep = it.arg(1).isTruthy();
    return switch (it.dom().get(id).?.extendedKind()) {
        .document => it.fail("NotSupportedError", "The node provided is a document, which may not be imported.", .{}),
        .shadow_root => it.fail("NotSupportedError", "The node provided is a shadow root, which may not be imported.", .{}),
        else => try it.wrap(try nodes.copy(it, id, deep, it.id)),
    };
}

fn adoptNode(it: *Call) !Value {
    if (try attribute_nodes.adopt(it)) return it.arg(0);
    const id = try it.nodeArg(0);
    switch (it.dom().get(id).?.extendedKind()) {
        .document => return it.fail("NotSupportedError", "The node provided is of type '#document', which may not be adopted.", .{}),
        .shadow_root => return it.fail("HierarchyRequestError", "The node provided is a shadow root, which may not be adopted.", .{}),
        else => {},
    }
    try nodes.detach(it, id);
    try it.dom().adopt(id, it.id);
    it.dom().findLandmarks();
    // It can be that only the document of another window has changed so far.
    try custom_elements.settle(it.bridge, it.arg(0), .at_end);
    return it.arg(0);
}

/// A part of what follows `<!DOCTYPE`.
pub fn doctypePart(node: *const Node, part: enum { name, public_id, system_id }) []const u8 {
    const spaces = " \t\n\r\x0c";
    const text = std.mem.trim(u8, node.text, spaces);
    const name_end = std.mem.indexOfAny(u8, text, spaces) orelse text.len;
    if (part == .name) return text[0..name_end];
    var rest = std.mem.trimStart(u8, text[name_end..], spaces);
    const is_public = std.ascii.startsWithIgnoreCase(rest, "public");
    if (!is_public and !std.ascii.startsWithIgnoreCase(rest, "system")) return "";
    rest = rest["public".len..];
    if (is_public) {
        const own = nextQuoted(&rest);
        if (part == .public_id) return own;
    } else if (part == .public_id) return "";
    return nextQuoted(&rest);
}

fn nextQuoted(rest: *[]const u8) []const u8 {
    const start = std.mem.indexOfAny(u8, rest.*, "\"'") orelse return "";
    const quote = rest.*[start];
    const inner = rest.*[start + 1 ..];
    const end = std.mem.indexOfScalar(u8, inner, quote) orelse inner.len;
    rest.* = inner[@min(end + 1, inner.len)..];
    return inner[0..end];
}

fn doctypeName(it: *Call) !Value {
    return try it.shared(doctypePart(it.node(), .name));
}

fn publicId(it: *Call) !Value {
    return try it.shared(doctypePart(it.node(), .public_id));
}

fn systemId(it: *Call) !Value {
    return try it.shared(doctypePart(it.node(), .system_id));
}

fn hasFeature(_: *Call) !Value {
    return boolean(true);
}

fn createDocumentType(it: *Call) !Value {
    const name = try it.text(0);
    const public = try it.text(1);
    const system = try it.text(2);
    for (name) |c| if (std.ascii.isWhitespace(c) or c == 0 or c == '>') {
        return it.fail("InvalidCharacterError", "The qualified name provided ('{s}') contains the invalid character '{c}'.", .{ name, c });
    };
    const allocator = it.bridge.allocator;
    const text = if (public.len > 0)
        try std.fmt.allocPrint(allocator, "{s} PUBLIC \"{s}\" \"{s}\"", .{ name, public, system })
    else if (system.len > 0)
        try std.fmt.allocPrint(allocator, "{s} SYSTEM \"{s}\"", .{ name, system })
    else
        try allocator.dupe(u8, name);
    defer allocator.free(text);
    const id = try it.dom().createDoctype(text);
    try it.dom().adopt(id, documents.documentOfImplementation(it));
    return try it.wrap(id);
}
