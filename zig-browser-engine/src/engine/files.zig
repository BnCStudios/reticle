//! What `<img>`, `<link>`, `<style>` and `<iframe>` elements load, and the events that tell the page
//! of it. `loads.zig` asks the host for the files.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const engine_mod = @import("../engine.zig");
const images_mod = @import("images.zig");
const loads_mod = @import("loads.zig");
const sheets_mod = @import("sheets.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;

pub const Files = struct {
    images: std.AutoArrayHashMapUnmanaged(NodeId, images_mod.Image) = .empty,
    pictures: images_mod.Pictures = .{},
    /// The request, or the event that is still to come, of each other element.
    open: std.AutoHashMapUnmanaged(NodeId, u64) = .empty,
    /// How many nodes of the parser were looked at, and how many it made.
    parsed: NodeId = 0,
    parsed_end: NodeId = 0,

    /// To be called without a page that was laid out, as that shows the pictures.
    pub fn clear(self: *Files, allocator: std.mem.Allocator) void {
        for (self.images.values()) |*image| image.deinit(allocator);
        self.images.clearRetainingCapacity();
        self.pictures.clear(allocator);
        self.open.clearRetainingCapacity();
        self.parsed = 0;
        self.parsed_end = 0;
    }

    pub fn deinit(self: *Files, allocator: std.mem.Allocator) void {
        self.clear(allocator);
        self.images.deinit(allocator);
        self.pictures.deinit(allocator);
        self.open.deinit(allocator);
    }
};

/// How a request ended before it began. It is the `tag` of the request.
pub const Outcome = enum(usize) { unknown, loaded, failed };

/// Whose turn it is.
pub const Order = enum {
    /// A script follows, which waits for the style sheets before it.
    before_script,
    any,
};

/// Lets every element that a change made ready load. To be called after each change by script.
pub fn updateFiles(self: *BrowserEngine) !void {
    while (self.state.dom.takeChangedFile()) |changed| {
        if (!changed.is_changed and self.state.files.images.contains(changed.id)) continue;
        if (changed.is_inserted) try sheets_mod.dropSheet(self, changed.id);
        try update(self, changed.id, .any);
    }
}

/// Lets the elements that the parser made before the node `end` load, in their order.
pub fn startParsedFiles(self: *BrowserEngine, end: NodeId, order: Order) !void {
    const st = self.state;
    const files = &st.files;
    const position = if (st.csp) |*csp| csp.position else 0;
    defer if (st.csp) |*csp| {
        csp.position = position;
    };
    while (files.parsed < @min(end, files.parsed_end)) {
        const id = files.parsed;
        files.parsed += 1;
        // A script before it can have dropped it.
        if (dom_runtime_mod.files.kindOf(st.dom.get(id) orelse continue) == null) continue;
        // What is outside of the tree already is the content of a template.
        if (!st.dom.isConnected(id)) continue;
        // A script before it can have changed it already.
        if (files.images.contains(id) or files.open.contains(id)) continue;
        if (st.csp) |*csp| csp.position = id;
        try update(self, id, order);
    }
}

fn update(self: *BrowserEngine, id: NodeId, order: Order) !void {
    const doc = &self.state.dom;
    if (isInTemplate(doc, id)) return;
    switch (dom_runtime_mod.files.kindOf(doc.get(id).?) orelse return) {
        .img => try images_mod.update(self, id),
        .link => try sheets_mod.updateLink(self, id, order),
        .style => try sheets_mod.updateStyle(self, id),
        .iframe => try updateFrame(self, id),
    }
}

/// The content of a template belongs to a document that is never shown.
fn isInTemplate(doc: *const Dom, id: NodeId) bool {
    var cur = doc.get(id).?.parent;
    while (doc.get(cur)) |n| : (cur = n.parent) if (n.kind == .element and std.mem.eql(u8, n.tag, "template")) return true;
    return false;
}

/// A frame has no document of its own yet. Like a frame whose document could not be loaded, it only
/// tells that it is done.
fn updateFrame(self: *BrowserEngine, id: NodeId) !void {
    dropOpen(self, id);
    if (self.state.dom.isConnected(id)) try tellLater(self, id, .loaded);
}

/// Nothing follows any more from what the element waits for.
pub fn dropOpen(self: *BrowserEngine, id: NodeId) void {
    if (self.state.files.open.fetchRemove(id)) |entry| self.cancelLoad(entry.value);
}

pub fn keepOpen(self: *BrowserEngine, wanted: loads_mod.Wanted) !void {
    const open = &self.state.files.open;
    try open.ensureUnusedCapacity(self.state.allocator, 1);
    open.putAssumeCapacity(wanted.node, try self.requestLoad(wanted));
}

/// The event of an element that waits for no file.
pub fn tellLater(self: *BrowserEngine, id: NodeId, outcome: Outcome) !void {
    try keepOpen(self, .{ .kind = .other, .node = id, .url = "", .rules = null, .content = "", .tag = @backingInt(outcome), .finish = tellFinished });
}

fn tellFinished(self: *BrowserEngine, load: *loads_mod.Load) anyerror!void {
    _ = self.state.files.open.remove(load.node);
    if (self.state.dom.isConnected(load.node)) try tell(self, load.node, @fromBackingInt(@intCast(load.tag)));
}

pub fn tell(self: *BrowserEngine, id: NodeId, outcome: Outcome) !void {
    if (outcome == .loaded) try self.fireAt(id, .load) else try self.fireAt(id, .@"error");
}
