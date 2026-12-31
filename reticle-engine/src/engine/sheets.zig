//! Style sheets that `<link>` elements name, and the events of `<style>` elements.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const storage_mod = @import("storage");
const computed_style = @import("../computed_style.zig");
const engine_mod = @import("../engine.zig");
const files_mod = @import("files.zig");
const integrity = @import("integrity.zig");
const loads_mod = @import("loads.zig");
const script_kinds = @import("script_kinds.zig");
const FileText = @import("file_text.zig").FileText;

const BrowserEngine = engine_mod.BrowserEngine;
const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const xml_stylesheet = dom_runtime_mod.xml_stylesheet;

const spaces = " \t\r\n\x0c";

fn isCssType(text: []const u8) bool {
    const essence = text[0 .. std.mem.indexOfScalar(u8, text, ';') orelse text.len];
    return std.ascii.eqlIgnoreCase(std.mem.trim(u8, essence, spaces), "text/css");
}

/// HTML, "update a style block". Its text applies at once, and what it imports once that is there.
pub fn updateStyle(self: *BrowserEngine, id: NodeId, order: files_mod.Order) !void {
    const st = self.state;
    const given = st.dom.getAttribute(id, "type") orelse "";
    st.bridge.imports.drop(st.allocator, id);
    if (!st.dom.isConnected(id) or (given.len > 0 and !std.ascii.eqlIgnoreCase(given, "text/css"))) return files_mod.dropOpen(self, id);
    const text = try st.dom.getChildText(st.allocator, id);
    defer st.allocator.free(text);
    const applies = text.len == 0 or computed_style.styleApplies(try self.styleDecisions(), id);
    if (applies and mayImport(text)) {
        files_mod.dropOpen(self, id);
        if (try import(self, id, order)) return;
        return files_mod.tellLater(self, id, if (st.bridge.imports.isFileMissing(id)) .failed else .loaded);
    }
    // One event tells of all changes until then.
    if (st.files.open.contains(id)) return;
    try files_mod.tellLater(self, id, if (applies) .loaded else .failed);
}

const Relation = enum { stylesheet, alternate, preload, prefetch, modulepreload };

fn relationsOf(doc: *const Dom, id: NodeId) std.EnumSet(Relation) {
    var found: std.EnumSet(Relation) = .empty;
    var words = std.mem.tokenizeAny(u8, doc.getAttribute(id, "rel") orelse "", spaces);
    while (words.next()) |word| inline for (comptime std.enums.values(Relation)) |relation| {
        if (std.ascii.eqlIgnoreCase(word, @tagName(relation))) found.insert(relation);
    };
    return found;
}

/// HTML, "fetch and process the linked resource".
pub fn updateLink(self: *BrowserEngine, id: NodeId, order: files_mod.Order) !void {
    const st = self.state;
    const doc = &st.dom;
    files_mod.dropOpen(self, id);
    const relations = relationsOf(doc, id);
    const is_sheet = relations.contains(.stylesheet);
    const raw = doc.getAttribute(id, "href") orelse "";
    const is_typed = isCssType(doc.getAttribute(id, "type") orelse "text/css") or doc.getAttribute(id, "type").?.len == 0;
    if (!is_sheet or raw.len == 0 or !doc.isConnected(id) or !is_typed or doc.hasAttribute(id, "disabled")) try dropSheet(self, id);
    if (raw.len == 0 or !doc.isConnected(id)) return;
    if (!is_sheet) {
        const is_preload = relations.contains(.preload) and destinationOf(doc.getAttribute(id, "as") orelse "") != null;
        if (!is_preload and !relations.contains(.prefetch)) return;
    } else if (!is_typed or doc.hasAttribute(id, "disabled")) return;

    const url = try self.resolveUrl(raw) orelse return files_mod.tellLater(self, id, .failed);
    defer st.allocator.free(url);
    const cors = script_kinds.corsOf(doc, id);
    if (!is_sheet) {
        const destination = destinationOf(doc.getAttribute(id, "as") orelse "");
        var rules = self.rulesFor(.default_src, doc.getNonce(id));
        if (destination != null and relations.contains(.preload)) rules.directive = destination.?.directive else rules.is_hint = true;
        if (!try self.allowsRequest(rules, url, null)) {
            st.console.push(.err, "csp blocked preload") catch {};
            return files_mod.tellLater(self, id, .failed);
        }
        const kind = if (destination) |known| known.kind else .other;
        return files_mod.keepOpen(self, .{ .kind = kind, .node = id, .url = url, .cors = cors, .rules = rules, .delays_window = !relations.contains(.prefetch), .finish = plainReady });
    }
    const rules = self.rulesFor(.style_src_elem, doc.getNonce(id));
    if (!try self.allowsRequest(rules, url, null)) {
        st.console.push(.err, "csp blocked style sheet") catch {};
        try dropSheet(self, id);
        return files_mod.tellLater(self, id, .failed);
    }
    if (order == .any) return files_mod.keepOpen(self, .{ .kind = .style, .node = id, .url = url, .cors = cors, .rules = rules, .finish = sheetReady });
    var response = try self.loadNow(.style, url, cors, rules);
    defer if (response) |*answer| answer.deinit(st.allocator);
    const has_come = try accept(self, id, if (response) |*answer| answer else null) and !try import(self, id, order);
    try files_mod.tellLater(self, id, if (has_come and !st.bridge.imports.isFileMissing(id)) .loaded else .failed);
}

/// Whether it is worth to look for imports.
fn mayImport(text: []const u8) bool {
    return std.ascii.findIgnoreCase(text, "@import") != null;
}

/// Asks for what the sheet of `id` imports. Returns whether something is still to come, after which the
/// element is told. Before a script all has to come at once.
fn import(self: *BrowserEngine, id: NodeId, order: files_mod.Order) !bool {
    const st = self.state;
    const table = &st.bridge.imports;
    const text = try st.dom.sheetText(st.allocator, id) orelse return false;
    defer st.allocator.free(text);
    if (!mayImport(text)) {
        table.drop(st.allocator, id);
        return false;
    }
    const linked = if (st.dom.get(id).?.sheet) |sheet| sheet.linked else null;
    const base = if (linked) |file| try st.allocator.dupe(u8, file.address) else try self.resolveUrl("") orelse return false;
    defer st.allocator.free(base);
    while (try table.next(st.allocator, id, st.dom.sheetVersion(id)[0], text, base, st.bridge.encoding)) |url| {
        const rules = self.rulesFor(.style_src_elem, null);
        if (!try self.allowsRequest(rules, url, null)) {
            st.console.push(.err, "csp blocked style sheet") catch {};
            try table.put(id, url, url, null);
        } else if (order == .any) {
            try files_mod.keepOpen(self, .{ .kind = .style, .node = id, .url = url, .rules = rules, .finish = importReady });
            return true;
        } else {
            var response = try self.loadNow(.style, url, .none, rules);
            defer if (response) |*answer| answer.deinit(st.allocator);
            try keepImport(self, id, url, if (response) |*answer| answer else null);
        }
    }
    st.dom.markDirty();
    return false;
}

fn keepImport(self: *BrowserEngine, id: NodeId, url: []const u8, response: ?*const loads_mod.Response) !void {
    const st = self.state;
    const table = &st.bridge.imports;
    const answer = response orelse return table.put(id, url, url, null);
    if (!answer.isOk() or !try isSheetType(self, answer) or !table.fits(id, answer.body.len)) return table.put(id, url, url, null);
    const read: FileText = try .of(st.allocator, answer, .sheet, null, st.bridge.encoding);
    defer read.deinit(st.allocator);
    try table.put(id, url, answer.url, read.text);
}

fn importReady(self: *BrowserEngine, load: *loads_mod.Load) anyerror!void {
    const st = self.state;
    _ = st.files.open.remove(load.node);
    if (!st.dom.isConnected(load.node)) return;
    try keepImport(self, load.node, load.url, if (load.response) |*response| response else null);
    if (try import(self, load.node, .any)) return;
    // No event tells of an instruction.
    if (st.dom.get(load.node).?.kind != .element) return;
    try files_mod.tell(self, load.node, if (st.bridge.imports.isFileMissing(load.node)) .failed else .loaded);
}

/// Loads what an `<?xml-stylesheet?>` names. No event tells of it.
pub fn updateInstruction(self: *BrowserEngine, id: NodeId) !void {
    const st = self.state;
    const doc = &st.dom;
    files_mod.dropOpen(self, id);
    const raw = if (xml_stylesheet.isUsed(doc, id)) try xml_stylesheet.addressAlloc(st.allocator, doc.get(id).?) else null;
    defer if (raw) |text| st.allocator.free(text);
    const is_wanted = raw != null and raw.?.len > 0 and raw.?[0] != '#' and !(doc.isAlternateSheet(id) and doc.sheetTitle(id).len == 0);
    const url = if (is_wanted) try self.resolveUrl(raw.?) else null;
    defer if (url) |text| st.allocator.free(text);
    const rules = self.rulesFor(.style_src_elem, null);
    if (url != null) {
        if (try self.allowsRequest(rules, url.?, null)) {
            return files_mod.keepOpen(self, .{ .kind = .style, .node = id, .url = url.?, .rules = rules, .finish = instructionReady });
        }
        st.console.push(.err, "csp blocked style sheet") catch {};
    }
    try dropSheet(self, id);
}

fn instructionReady(self: *BrowserEngine, load: *loads_mod.Load) anyerror!void {
    _ = self.state.files.open.remove(load.node);
    if (!self.state.dom.isConnected(load.node)) return;
    if (try accept(self, load.node, if (load.response) |*response| response else null)) _ = try import(self, load.node, .any);
}

const Destination = struct {
    kind: loads_mod.Kind,
    /// CSP3, "Get the effective directive for request".
    directive: storage_mod.policy.Directive,
};

/// Preload, "translate a preload destination". Null for one that nothing is loaded for.
fn destinationOf(as: []const u8) ?Destination {
    const known = std.StaticStringMapWithEql(Destination, std.static_string_map.eqlAsciiIgnoreCase).initComptime(.{
        .{ "script", Destination{ .kind = .script, .directive = .script_src_elem } },
        .{ "style", Destination{ .kind = .style, .directive = .style_src_elem } },
        .{ "image", Destination{ .kind = .image, .directive = .img_src } },
        .{ "font", Destination{ .kind = .font, .directive = .font_src } },
        .{ "track", Destination{ .kind = .other, .directive = .media_src } },
        .{ "fetch", Destination{ .kind = .other, .directive = .connect_src } },
        .{ "json", Destination{ .kind = .other, .directive = .connect_src } },
    });
    return known.get(as);
}

fn plainReady(self: *BrowserEngine, load: *loads_mod.Load) anyerror!void {
    _ = self.state.files.open.remove(load.node);
    const has_come = if (load.response) |*response| response.isOk() else false;
    if (self.state.dom.isConnected(load.node)) try files_mod.tell(self, load.node, if (has_come) .loaded else .failed);
}

fn sheetReady(self: *BrowserEngine, load: *loads_mod.Load) anyerror!void {
    const st = self.state;
    _ = st.files.open.remove(load.node);
    if (!st.dom.isConnected(load.node)) return;
    const has_come = try accept(self, load.node, if (load.response) |*response| response else null);
    if (has_come and try import(self, load.node, .any)) return;
    try files_mod.tell(self, load.node, if (has_come and !st.bridge.imports.isFileMissing(load.node)) .loaded else .failed);
}

/// Lets the text of an answer apply. Returns whether it is a style sheet.
fn accept(self: *BrowserEngine, id: NodeId, response: ?*const loads_mod.Response) !bool {
    const st = self.state;
    try dropSheet(self, id);
    const answer = response orelse return false;
    if (!answer.isOk() or !try isSheetType(self, answer) or !try hasIntegrity(self, id, answer)) return false;
    const read: FileText = try .of(st.allocator, answer, .sheet, st.dom.getAttribute(id, "charset"), st.bridge.encoding);
    defer read.deinit(st.allocator);
    try st.dom.setLinkedSheet(id, .{
        .text = read.text,
        .address = answer.url,
        .is_readable = !answer.is_opaque,
    });
    return true;
}

/// A page in quirks mode takes any type from its own origin.
fn isSheetType(self: *BrowserEngine, response: *const loads_mod.Response) !bool {
    const given = response.header("content-type") orelse return true;
    if (std.mem.trim(u8, given, spaces).len == 0 or isCssType(given)) return true;
    if (!@import("../bridge/viewport_api.zig").isQuirky(&self.state.dom)) return false;
    if (response.header("x-content-type-options")) |option| if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, option, spaces), "nosniff")) return false;
    return loads_mod.isOwn(self, response.url);
}

fn hasIntegrity(self: *BrowserEngine, id: NodeId, response: *const loads_mod.Response) !bool {
    const wanted = self.state.dom.getAttribute(id, "integrity") orelse return true;
    if (!integrity.isWanted(wanted)) return true;
    if (script_kinds.corsOf(&self.state.dom, id) == .none and !try self.isSharedWith(response, .anonymous)) return false;
    return integrity.matches(wanted, response.body);
}

pub fn dropSheet(self: *BrowserEngine, id: NodeId) !void {
    self.state.bridge.imports.drop(self.state.allocator, id);
    const sheet = self.state.dom.get(id).?.sheet orelse return;
    if (sheet.linked != null) try self.state.dom.setLinkedSheet(id, null);
}
