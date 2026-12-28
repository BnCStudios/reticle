//! What assistive technology calls the elements of a document (Accessible Name and Description
//! Computation), without the parts that need styles.

const std = @import("std");
const dom_rt = @import("dom_runtime");
const a11y = @import("a11y.zig");

const Allocator = std.mem.Allocator;
const Dom = dom_rt.Dom;
const NodeId = dom_rt.NodeId;
const none = dom_rt.none;

/// How many nodes all the names together may read. Elements can name each other, over and over.
const max_steps = 4 << 20;
/// Of one name.
const max_bytes = 64 << 10;

pub const Names = struct {
    allocator: Allocator,
    doc: *const Dom,
    /// The labels of the controls that have any, in the order of the document.
    labels: std.AutoHashMapUnmanaged(NodeId, std.ArrayList(NodeId)) = .empty,
    steps_left: usize = max_steps,

    pub fn init(allocator: Allocator, doc: *const Dom) !Names {
        var self: Names = .{ .allocator = allocator, .doc = doc };
        errdefer self.deinit();
        const labels = try doc.getElementsByTagName(allocator, "label");
        defer allocator.free(labels);
        for (labels) |label| {
            const control = dom_rt.forms.labeledControl(doc, label) orelse continue;
            const known = try self.labels.getOrPut(allocator, control);
            if (!known.found_existing) known.value_ptr.* = .empty;
            try known.value_ptr.append(allocator, label);
        }
        return self;
    }

    pub fn deinit(self: *Names) void {
        var lists = self.labels.valueIterator();
        while (lists.next()) |list| list.deinit(self.allocator);
        self.labels.deinit(self.allocator);
        self.* = undefined;
    }

    /// The caller frees it.
    pub fn of(self: *Names, id: NodeId) error{ OutOfMemory, TooMuchToRead }![]u8 {
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(self.allocator);
        const node = self.doc.get(id) orelse return self.allocator.dupe(u8, "");
        switch (node.kind) {
            .text => try self.add(&text, node.text),
            .element => try self.name(&text, id),
            else => return a11y.computeAccessibleName(self.allocator, self.doc, id, node),
        }
        return collapsed(self.allocator, text.items);
    }

    fn name(self: *Names, out: *std.ArrayList(u8), id: NodeId) !void {
        const doc = self.doc;
        if (doc.getAttribute(id, "aria-labelledby")) |list| {
            var ids = std.mem.tokenizeAny(u8, list, whitespace);
            while (ids.next()) |one| {
                try self.step();
                const other = doc.getElementById(one) orelse continue;
                if (!try self.own(out, other)) try self.contents(out, other, other, 0);
                try self.add(out, " ");
            }
            if (!isBlank(out.items)) return;
        }
        if (try self.own(out, id)) return;
        if (self.labels.get(id)) |labels| {
            for (labels.items) |label| {
                try self.contents(out, label, id, 0);
                try self.add(out, " ");
            }
            if (!isBlank(out.items)) return;
        }
        if (named_by_contents.has(a11y.computeRole(doc, id, doc.get(id).?))) {
            try self.contents(out, id, id, 0);
            if (!isBlank(out.items)) return;
        }
        for ([_][]const u8{ "title", "placeholder" }) |attribute| {
            const given = doc.getAttribute(id, attribute) orelse continue;
            if (!isBlank(given)) return self.add(out, given);
        }
    }

    /// The name that an element gives itself by an attribute.
    fn own(self: *Names, out: *std.ArrayList(u8), id: NodeId) !bool {
        const doc = self.doc;
        const tag = doc.get(id).?.tag;
        const given = doc.getAttribute(id, "aria-label") orelse "";
        const shown = if (!isBlank(given)) given else if (isOneOf(tag, &.{ "img", "area" }))
            doc.getAttribute(id, "alt") orelse return false
        else if (std.mem.eql(u8, tag, "input")) button: {
            const kind = doc.getAttribute(id, "type") orelse return false;
            for ([_][3][]const u8{ .{ "submit", "value", "Submit" }, .{ "reset", "value", "Reset" }, .{ "button", "value", "" }, .{ "image", "alt", "Submit" } }) |known| {
                if (std.ascii.eqlIgnoreCase(kind, known[0])) break :button doc.getAttribute(id, known[1]) orelse known[2];
            }
            return false;
        } else return false;
        if (isBlank(shown)) return false;
        try self.add(out, shown);
        return true;
    }

    /// The text inside `id`, but for that of the control that gets its name from it.
    fn contents(self: *Names, out: *std.ArrayList(u8), id: NodeId, named: NodeId, depth: usize) error{ OutOfMemory, TooMuchToRead }!void {
        const doc = self.doc;
        if (depth > doc.limits.max_depth or out.items.len >= max_bytes) return;
        var child = (doc.get(id) orelse return).first_child;
        while (child != none) : (child = doc.nodes.at(child).next_sibling) {
            try self.step();
            const node = doc.get(child) orelse return;
            if (node.kind == .text) try self.add(out, node.text);
            if (node.kind != .element or child == named or a11y.isIgnoredNode(doc, child, node)) continue;
            // Of a control inside a name counts what the user put in, never a password.
            if (isOneOf(node.tag, &.{ "select", "textarea" })) continue;
            const is_word = isOneOf(node.tag, &inline_tags);
            if (!is_word) try self.add(out, " ");
            if (!try self.own(out, child)) try self.contents(out, child, named, depth + 1);
            if (!is_word) try self.add(out, " ");
        }
    }

    fn step(self: *Names) error{TooMuchToRead}!void {
        self.steps_left = std.math.sub(usize, self.steps_left, 1) catch return error.TooMuchToRead;
    }

    fn add(self: *Names, out: *std.ArrayList(u8), text: []const u8) !void {
        try self.step();
        var end = @min(text.len, max_bytes -| out.items.len);
        while (end > 0 and end < text.len and text[end] & 0xc0 == 0x80) end -= 1;
        try out.appendSlice(self.allocator, text[0..end]);
    }
};

const whitespace = " \t\r\n\x0c";
const inline_tags = [_][]const u8{ "a", "abbr", "b", "bdi", "bdo", "cite", "code", "em", "font", "i", "kbd", "label", "mark", "q", "s", "small", "span", "strong", "sub", "sup", "u", "var", "wbr" };

const named_by_contents: std.StaticStringMap(void) = .initComptime(.{
    .{"button"},           .{"cell"},          .{"checkbox"}, .{"columnheader"}, .{"gridcell"}, .{"heading"},   .{"link"},   .{"menuitem"},
    .{"menuitemcheckbox"}, .{"menuitemradio"}, .{"option"},   .{"radio"},        .{"row"},      .{"rowheader"}, .{"switch"}, .{"tab"},
    .{"tooltip"},          .{"treeitem"},
});

fn isOneOf(tag: []const u8, tags: []const []const u8) bool {
    for (tags) |known| if (std.mem.eql(u8, tag, known)) return true;
    return false;
}

fn isBlank(text: []const u8) bool {
    return std.mem.trim(u8, text, whitespace).len == 0;
}

/// Without white space around it, and with one space for any in it.
fn collapsed(allocator: Allocator, text: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(allocator);
    var words = std.mem.tokenizeAny(u8, text, whitespace);
    while (words.next()) |word| {
        if (out.items.len > 0) try out.append(allocator, ' ');
        try out.appendSlice(allocator, word);
    }
    return out.toOwnedSlice(allocator);
}
