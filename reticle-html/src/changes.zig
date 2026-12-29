//! What the tree builder did to its document since somebody last asked, for a tree elsewhere that has
//! to follow: the live document of a page into which a script writes markup.

const std = @import("std");
const document = @import("document.zig");
const tokenizer = @import("tokenizer.zig");

const NodeId = document.NodeId;

pub const Place = struct {
    parent: NodeId,
    /// The node that follows, or `none` for the end.
    before: NodeId = document.none,
};

pub const Change = union(enum) {
    /// A new node, or one from elsewhere in the tree, is at this place now.
    placed: struct { node: NodeId, at: Place },
    removed: NodeId,
    /// Text for this place, which goes on with the text node before it if there is one. `node` is
    /// that or the one it makes.
    text: struct { node: NodeId, at: Place, data: []const u8 },
    /// The element gets those of these that it does not have.
    attributes: struct { node: NodeId, added: []const tokenizer.Attribute },
    shadow: struct { host: NodeId, root: NodeId },
};

pub const Changes = struct {
    allocator: std.mem.Allocator,
    list: std.ArrayList(Change) = .empty,
    /// Whether one of them is missing, as there was no memory for it.
    is_broken: bool = false,

    pub fn deinit(self: *Changes) void {
        self.list.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn note(self: *Changes, change: Change) void {
        self.list.append(self.allocator, change) catch {
            self.is_broken = true;
        };
    }
};
