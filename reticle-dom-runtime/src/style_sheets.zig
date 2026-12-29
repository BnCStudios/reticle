//! The style sheet of each `<style>`, `<link>` and `<?xml-stylesheet?>`: which text counts and for which media. It is the
//! text of the element or of the file that was loaded for it, until script changes the rules.

const std = @import("std");
const dom = @import("dom.zig");
const names = @import("names.zig");
const node_mod = @import("node.zig");
const text_limit = @import("text_limit.zig");
const xml_stylesheet = @import("xml_stylesheet.zig");

const Allocator = std.mem.Allocator;
const Dom = dom.Dom;
const DomError = node_mod.DomError;
const Node = node_mod.Node;
const NodeId = node_mod.NodeId;

/// The file of a `<link>`.
pub const Linked = struct {
    text: []const u8,
    /// Where it came from, after redirects.
    address: []const u8,
    /// Whether scripts of the page can see the rules, which they cannot of another origin.
    is_readable: bool = true,
};

/// What is known of a sheet beside the text and the attributes of its element.
pub const Sheet = struct {
    linked: ?Linked = null,
    /// What script made of the rules.
    edited: ?[]const u8 = null,
    /// The media that script set, until the attribute changes.
    media: ?[]const u8 = null,
    is_disabled: bool = false,
    /// Counts the changes of `edited`.
    edits: u32 = 0,

    pub fn destroy(self: *Sheet, allocator: Allocator) void {
        if (self.linked) |file| {
            allocator.free(file.text);
            allocator.free(file.address);
        }
        if (self.edited) |text| allocator.free(text);
        if (self.media) |text| allocator.free(text);
        allocator.destroy(self);
    }
};

/// Whether the element has a style sheet when it is in a document.
pub fn hasSheet(self: *const Dom, id: NodeId) bool {
    const n = self.get(id) orelse return false;
    if (n.kind == .processing_instruction) return if (n.sheet) |sheet| sheet.linked != null else false;
    if (n.kind != .element) return false;
    if (std.mem.eql(u8, n.tag, "style") and (names.isHtml(n) or std.mem.eql(u8, n.namespace, names.svg))) {
        const kind = self.getAttribute(id, "type") orelse "";
        return kind.len == 0 or std.ascii.eqlIgnoreCase(kind, "text/css");
    }
    return if (n.sheet) |sheet| sheet.linked != null else false;
}

/// The rules as text, or null without a sheet. The caller owns it.
pub fn sheetText(self: *const Dom, allocator: Allocator, id: NodeId) Allocator.Error!?[]u8 {
    if (!hasSheet(self, id)) return null;
    if (self.get(id).?.sheet) |sheet| {
        if (sheet.edited) |text| return try allocator.dupe(u8, text);
        if (sheet.linked) |file| return try allocator.dupe(u8, file.text);
    }
    return try self.getChildText(allocator, id);
}

/// Which text `sheetText` gives: while the document is there, the same two numbers stand for the same text.
pub fn sheetVersion(self: *const Dom, id: NodeId) [2]u32 {
    const n = self.get(id) orelse return .{ 0, 0 };
    return .{ n.sheet_version, if (n.sheet) |sheet| sheet.edits else 0 };
}

pub fn sheetMedia(self: *const Dom, id: NodeId) []const u8 {
    const n = self.get(id) orelse return "";
    if (n.sheet) |sheet| if (sheet.media) |text| return text;
    return written(self, id, "media");
}

fn written(self: *const Dom, id: NodeId, name: []const u8) []const u8 {
    const n = self.get(id) orelse return "";
    return (if (n.kind == .processing_instruction) xml_stylesheet.attribute(n, name) else self.getAttribute(id, name)) orelse "";
}

pub fn sheetTitle(self: *const Dom, id: NodeId) []const u8 {
    return written(self, id, "title");
}

/// Whether the sheet only counts when somebody chooses its title.
pub fn isAlternateSheet(self: *const Dom, id: NodeId) bool {
    const n = self.get(id) orelse return false;
    if (n.kind == .processing_instruction) return std.mem.eql(u8, written(self, id, "alternate"), "yes");
    if (!std.mem.eql(u8, n.tag, "link")) return false;
    var words = std.mem.tokenizeAny(u8, self.getAttribute(id, "rel") orelse "", " \t\r\n\x0c");
    while (words.next()) |word| if (std.ascii.eqlIgnoreCase(word, "alternate")) return true;
    return false;
}

pub fn isSheetDisabled(self: *const Dom, id: NodeId) bool {
    const n = self.get(id) orelse return false;
    return if (n.sheet) |sheet| sheet.is_disabled else false;
}

/// Gives a `<link>` the file that was loaded for it, or takes it away. Its sheet is a new one then.
pub fn setLinkedSheet(self: *Dom, id: NodeId, file: ?Linked) DomError!void {
    if (self.get(id) == null) return error.InvalidNode;
    const made: ?*Sheet = if (file) |given| blk: {
        try text_limit.reserve(self, given.text.len +| given.address.len);
        const text = try self.allocator.dupe(u8, given.text);
        errdefer self.allocator.free(text);
        const address = try self.allocator.dupe(u8, given.address);
        errdefer self.allocator.free(address);
        const sheet = try self.allocator.create(Sheet);
        sheet.* = .{ .linked = .{ .text = text, .address = address, .is_readable = given.is_readable } };
        break :blk sheet;
    } else null;
    drop(self, id);
    self.getMut(id).?.sheet = made;
    self.markDirty();
}

/// What script did to the rules of a sheet.
pub fn setSheetText(self: *Dom, id: NodeId, text: []const u8) DomError!void {
    try text_limit.reserve(self, text.len);
    const own = try self.allocator.dupe(u8, text);
    errdefer self.allocator.free(own);
    const sheet = try entryOf(self, id);
    if (sheet.edited) |old| self.allocator.free(old);
    sheet.edited = own;
    sheet.edits +%= 1;
    self.markDirty();
}

pub fn setSheetMedia(self: *Dom, id: NodeId, text: []const u8) DomError!void {
    try text_limit.reserve(self, text.len);
    const own = try self.allocator.dupe(u8, text);
    errdefer self.allocator.free(own);
    const sheet = try entryOf(self, id);
    if (sheet.media) |old| self.allocator.free(old);
    sheet.media = own;
    self.markDirty();
}

pub fn setSheetDisabled(self: *Dom, id: NodeId, is_disabled: bool) DomError!void {
    if (isSheetDisabled(self, id) == is_disabled) return;
    (try entryOf(self, id)).is_disabled = is_disabled;
    self.markDirty();
}

fn entryOf(self: *Dom, id: NodeId) DomError!*Sheet {
    const n = self.getMut(id) orelse return error.InvalidNode;
    if (n.sheet) |known| return known;
    const made = try self.allocator.create(Sheet);
    made.* = .{};
    n.sheet = made;
    return made;
}

/// The element gets a new sheet: nothing that was done to the old one counts any more.
pub fn drop(self: *Dom, id: NodeId) void {
    const n = self.getMut(id) orelse return;
    n.sheet_version +%= 1;
    if (n.sheet) |sheet| sheet.destroy(self.allocator);
    n.sheet = null;
}

/// To be called after attribute `name` changed.
pub fn attributeChanged(self: *Dom, id: NodeId, name: []const u8) void {
    if (!std.mem.eql(u8, name, "media")) return;
    const sheet = self.getMut(id).?.sheet orelse return;
    if (sheet.media) |text| self.allocator.free(text);
    sheet.media = null;
}
