//! What the texts of all nodes may take together, attributes and values included.

const std = @import("std");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");

const Dom = dom.Dom;
const DomError = node_mod.DomError;
const Node = node_mod.Node;

pub const Texts = struct {
    /// What there was when they were counted last.
    counted: usize = 0,
    /// What was added since. What went away since is not known.
    added: usize = 0,
};

/// To be called before `len` more bytes of text are kept. Counting goes through all nodes, so
/// near the limit it is only done again after an eighth of it was added.
pub fn reserve(self: *Dom, len: usize) DomError!void {
    self.nodes.growth.bytes +|= len;
    const max = self.limits.max_text_bytes;
    const texts = &self.nodes.texts;
    if (texts.added +| len > @max(max -| texts.counted, max / 8)) {
        texts.* = .{ .counted = count(self) };
        if (texts.counted +| len > max) return error.TextLimitExceeded;
    }
    texts.added += len;
}

fn count(self: *const Dom) usize {
    var total: usize = 0;
    var nodes = self.nodes.iterator();
    while (nodes.next()) |entry| total +|= bytesOf(entry.node);
    if (self.nodes.windows.count() == 0) return total +| countRecords(self);
    for (self.nodes.windows.values()) |view| total +|= countRecords(view);
    return total;
}

fn countRecords(self: *const Dom) usize {
    var total: usize = 0;
    for (self.nodes.observers.items) |observer| {
        for (observer.records.items) |*record| total +|= record.bytes();
    }
    return total;
}

pub fn bytesOf(node: *const Node) usize {
    var total = node.tag.len +| node.namespace.len +| node.text.len +| lengthOf(node.form_state.value);
    for (std.enums.values(node_mod.Rare.Which)) |which| total +|= lengthOf(node.rare.get(which));
    for (node.attrs.items) |attr| total +|= attr.name.len +| attr.value.len +| lengthOf(attr.uri());
    if (node.rare.custom()) |own| total +|= lengthOf(own.is);
    if (node.facts) |facts| total +|= facts.mime.len +| facts.url.len +| facts.base.len;
    if (node.sheet) |sheet| {
        total +|= lengthOf(sheet.edited) +| lengthOf(sheet.media);
        if (sheet.linked) |file| total +|= file.text.len +| file.address.len;
    }
    return total;
}

pub fn lengthOf(text: ?[]const u8) usize {
    return if (text) |known| known.len else 0;
}
