//! Style sheets that `<link>` elements name, and the events of `<style>` elements.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const storage_mod = @import("storage");
const computed_style = @import("../computed_style.zig");
const engine_mod = @import("../engine.zig");
const data_url = @import("data_url.zig");
const files_mod = @import("files.zig");
const integrity = @import("integrity.zig");
const loads_mod = @import("loads.zig");
const script_kinds = @import("script_kinds.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;

const spaces = " \t\r\n\x0c";

fn isCssType(text: []const u8) bool {
    const essence = text[0 .. std.mem.indexOfScalar(u8, text, ';') orelse text.len];
    return std.ascii.eqlIgnoreCase(std.mem.trim(u8, essence, spaces), "text/css");
}

/// HTML, "update a style block". Its text applies at once.
pub fn updateStyle(self: *BrowserEngine, id: NodeId) !void {
    const st = self.state;
    const given = st.dom.getAttribute(id, "type") orelse "";
    if (!st.dom.isConnected(id) or (given.len > 0 and !std.ascii.eqlIgnoreCase(given, "text/css"))) return files_mod.dropOpen(self, id);
    // One event tells of all changes until then.
    if (st.files.open.contains(id)) return;
    const text = try st.dom.getChildText(st.allocator, id);
    defer st.allocator.free(text);
    const applies = text.len == 0 or computed_style.styleApplies(try self.styleDecisions(), id);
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
        const is_preload = relations.contains(.preload) and preloadKind(doc.getAttribute(id, "as") orelse "") != null;
        if (!is_preload and !relations.contains(.prefetch)) return;
    } else if (!is_typed or doc.hasAttribute(id, "disabled")) return;

    const url = try self.resolveUrl(raw) orelse return files_mod.tellLater(self, id, .failed);
    defer st.allocator.free(url);
    const cors = script_kinds.corsOf(doc, id);
    if (!is_sheet) {
        const kind = preloadKind(doc.getAttribute(id, "as") orelse "") orelse .other;
        return files_mod.keepOpen(self, .{ .kind = kind, .node = id, .url = url, .cors = cors, .delays_window = !relations.contains(.prefetch), .finish = plainReady });
    }
    if (!try self.checkCsp(.style_src_elem, url, doc.getNonce(id), null)) {
        st.console.push(.err, "csp blocked style sheet") catch {};
        try dropSheet(self, id);
        return files_mod.tellLater(self, id, .failed);
    }
    if (order == .any) return files_mod.keepOpen(self, .{ .kind = .style, .node = id, .url = url, .cors = cors, .finish = sheetReady });
    var response = try self.loadNowShared(.style, url, cors);
    defer if (response) |*answer| answer.deinit(st.allocator);
    const has_come = try accept(self, id, if (response) |*answer| answer else null);
    try files_mod.tellLater(self, id, if (has_come) .loaded else .failed);
}

/// Preload, "translate a preload destination". Null for one that nothing is loaded for.
fn preloadKind(as: []const u8) ?loads_mod.Kind {
    const kinds = [_]struct { []const u8, loads_mod.Kind }{
        .{ "script", .script }, .{ "style", .style }, .{ "image", .image }, .{ "font", .font },
        .{ "fetch", .other },   .{ "track", .other }, .{ "json", .other },
    };
    for (kinds) |known| if (std.ascii.eqlIgnoreCase(as, known[0])) return known[1];
    return null;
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
    try files_mod.tell(self, load.node, if (has_come) .loaded else .failed);
}

/// Lets the text of an answer apply. Returns whether it is a style sheet.
fn accept(self: *BrowserEngine, id: NodeId, response: ?*const loads_mod.Response) !bool {
    const st = self.state;
    try dropSheet(self, id);
    const answer = response orelse return false;
    if (!answer.isOk() or !try isSheetType(self, answer) or !try hasIntegrity(self, id, answer)) return false;
    try st.dom.setLinkedSheet(id, .{
        .text = script_kinds.withoutMark(answer.body),
        .address = answer.url,
        .is_readable = script_kinds.corsOf(&st.dom, id) != .none or try isOwn(self, answer.url),
    });
    return true;
}

/// A page in quirks mode takes any type from its own origin.
fn isSheetType(self: *BrowserEngine, response: *const loads_mod.Response) !bool {
    const given = response.header("content-type") orelse return true;
    if (std.mem.trim(u8, given, spaces).len == 0 or isCssType(given)) return true;
    if (!@import("../bridge/viewport_api.zig").isQuirky(&self.state.dom)) return false;
    if (response.header("x-content-type-options")) |option| if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, option, spaces), "nosniff")) return false;
    return isOwn(self, response.url);
}

/// Whether what is at `url` belongs to the origin of the page.
fn isOwn(self: *BrowserEngine, url: []const u8) !bool {
    if (data_url.isDataUrl(url)) return true;
    var origin = storage_mod.Origin.fromUrl(self.state.allocator, url) catch |err| return if (err == error.OutOfMemory) err else false;
    defer origin.deinit(self.state.allocator);
    return self.state.current_origin.isSameOrigin(&origin);
}

fn hasIntegrity(self: *BrowserEngine, id: NodeId, response: *const loads_mod.Response) !bool {
    const wanted = self.state.dom.getAttribute(id, "integrity") orelse return true;
    if (!integrity.isWanted(wanted)) return true;
    if (script_kinds.corsOf(&self.state.dom, id) == .none and !try self.isSharedWith(response, .anonymous)) return false;
    return integrity.matches(wanted, response.body);
}

pub fn dropSheet(self: *BrowserEngine, id: NodeId) !void {
    const sheet = self.state.dom.get(id).?.sheet orelse return;
    if (sheet.linked != null) try self.state.dom.setLinkedSheet(id, null);
}
