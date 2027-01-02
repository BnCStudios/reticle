//! Where the nodes of a document are. A number is never given to a second node: one that is out of
//! date finds nothing, and a larger one belongs to a node that was made later. A node stays where it
//! is. A page whose nodes are all gone gives its memory back, so that what is left of a
//! node is a byte.

const std = @import("std");
const custom_elements = @import("custom_elements.zig");
const Dom = @import("dom.zig").Dom;
const MutationObserver = @import("observer.zig").MutationObserver;
const mutation_notify = @import("mutation_notify.zig");
const node_mod = @import("node.zig");
const text_limit = @import("text_limit.zig");
const NodeIterator = @import("traversal.zig").NodeIterator;
const Ranges = @import("range.zig").Ranges;
const unused_nodes = @import("unused_nodes.zig");
const UsedNames = @import("used_names.zig").UsedNames;

const Allocator = std.mem.Allocator;
const Node = node_mod.Node;
const NodeId = node_mod.NodeId;

const page_len = 16;

const Page = struct {
    nodes: ?*[page_len]Node = null,
    /// Which of `nodes` there are. Here, as each look at a node needs it.
    live: std.StaticBitSet(page_len) = .empty,
    /// Its place in `NodeTable.in_use`.
    place: u32 = 0,
};

pub const NodeTable = struct {
    /// By number.
    pages: std.ArrayList(Page) = .empty,
    /// The numbers of those with memory, in no order.
    in_use: std.ArrayList(u32) = .empty,
    /// How many nodes there ever were, which is the number of the next.
    made: NodeId = 0,
    count: usize = 0,
    growth: unused_nodes.Growth = .{},
    texts: text_limit.Texts = .{},
    /// Of elements in any document, as they can move.
    used_names: UsedNames = .{},
    /// No node with a smaller number is freed.
    held_below: NodeId = 0,
    /// The document that `Node.document` leaves out: the page's, or the only one there is.
    page: NodeId = node_mod.none,
    /// The documents that have a window beside others. Without frames there is none here.
    windows: std.AutoArrayHashMapUnmanaged(NodeId, *Dom) = .empty,
    /// Whether a frame can have been taken out of its document since the host last cleared this.
    is_frame_due: bool = false,
    /// `Dom.generation` and `Dom.attribute_changes` of all documents together, for what goes with a node
    /// from one to another.
    generation: u64 = 1,
    attribute_changes: u64 = 0,
    /// How many windows had their events sent to a number of their own.
    windows_made: NodeId = 0,
    /// Those of all windows: one can observe the documents of others too.
    observers: std.ArrayList(*MutationObserver) = .empty,
    mutation_microtask_pending: bool = false,
    /// What finding out who observes a change took, for the host to charge.
    observer_steps: usize = 0,
    /// See `Dom.takeLateError`.
    late_error: ?node_mod.DomError = null,
    /// The host's own, for each parent whose children change.
    watcher: ?mutation_notify.Watcher = null,
    /// Those that move on when nodes are taken out.
    iterators: std.ArrayList(*NodeIterator) = .empty,
    /// Those that stay where they are while the tree changes.
    ranges: Ranges = .{},
    custom: custom_elements.Table = .{},

    pub fn deinit(self: *NodeTable, allocator: Allocator) void {
        for (self.observers.items) |observer| observer.nodes = null;
        self.observers.deinit(allocator);
        self.iterators.deinit(allocator);
        self.ranges.deinit(allocator);
        self.custom.deinit(allocator);
        for (self.in_use.items) |number| {
            const page = &self.pages.items[number];
            for (page.nodes.?, 0..) |*node, i| if (page.live.isSet(i)) node.deinit(allocator);
            allocator.destroy(page.nodes.?);
        }
        self.windows.deinit(allocator);
        self.in_use.deinit(allocator);
        self.pages.deinit(allocator);
        self.* = undefined;
    }

    pub fn get(self: *const NodeTable, id: NodeId) ?*Node {
        const number = id / page_len;
        if (number >= self.pages.items.len) return null;
        const page = &self.pages.items[number];
        return if (page.live.isSet(id % page_len)) &page.nodes.?[id % page_len] else null;
    }

    /// A node that is known to exist.
    pub fn at(self: *const NodeTable, id: NodeId) *Node {
        return self.get(id).?;
    }

    pub fn walk(self: *const NodeTable) Walk {
        return .{ .table = self };
    }

    /// Takes what `node` owns, unless it fails.
    pub fn add(self: *NodeTable, allocator: Allocator, node: Node) (Allocator.Error || error{NodeLimitExceeded})!NodeId {
        if (self.made >= node_mod.first_window) return error.NodeLimitExceeded;
        const id = self.made;
        if (id / page_len == self.pages.items.len) try self.addPage(allocator);
        const page = &self.pages.items[id / page_len];
        page.nodes.?[id % page_len] = node;
        page.live.set(id % page_len);
        self.count += 1;
        self.made += 1;
        return id;
    }

    fn addPage(self: *NodeTable, allocator: Allocator) Allocator.Error!void {
        try self.pages.ensureUnusedCapacity(allocator, 1);
        try self.in_use.ensureUnusedCapacity(allocator, 1);
        const nodes = try allocator.create([page_len]Node);
        self.pages.appendAssumeCapacity(.{ .nodes = nodes, .place = @intCast(self.in_use.items.len) });
        self.in_use.appendAssumeCapacity(@intCast(self.pages.items.len - 1));
        // The one before stayed for the nodes that it still had to get.
        if (self.pages.items.len > 1) self.dropIfEmpty(allocator, self.pages.items.len - 2);
    }

    pub fn remove(self: *NodeTable, allocator: Allocator, id: NodeId) void {
        self.at(id).deinit(allocator);
        const number = id / page_len;
        self.pages.items[number].live.unset(id % page_len);
        self.count -= 1;
        if (number + 1 < self.pages.items.len) self.dropIfEmpty(allocator, number);
    }

    fn dropIfEmpty(self: *NodeTable, allocator: Allocator, number: usize) void {
        const page = &self.pages.items[number];
        const nodes = page.nodes orelse return;
        if (page.live.count() > 0) return;
        page.nodes = null;
        allocator.destroy(nodes);
        _ = self.in_use.swapRemove(page.place);
        if (page.place < self.in_use.items.len) self.pages.items[self.in_use.items[page.place]].place = page.place;
    }

    /// Finds the nodes of a long walk faster than `get`, as neighbours are mostly close to each other.
    /// No node may be removed on the way.
    pub const Walk = struct {
        table: *const NodeTable,
        number: usize = std.math.maxInt(usize),
        page: Page = .{},

        pub inline fn get(self: *Walk, id: NodeId) ?*Node {
            if (id / page_len != self.number) {
                if (id / page_len >= self.table.pages.items.len) return null;
                self.number = id / page_len;
                self.page = self.table.pages.items[self.number];
            }
            return if (self.page.live.isSet(id % page_len)) &self.page.nodes.?[id % page_len] else null;
        }
    };

    /// A `T` for each node that there is now, as long as none is removed.
    pub fn PerNode(comptime T: type) type {
        return struct {
            table: *const NodeTable,
            /// Page after page, as the numbers get ever larger.
            values: []T,

            const Self = @This();

            pub fn deinit(self: Self, allocator: Allocator) void {
                allocator.free(self.values);
            }

            fn place(self: Self, id: NodeId) usize {
                return @as(usize, self.table.pages.items[id / page_len].place) * page_len + id % page_len;
            }

            pub fn ptr(self: Self, id: NodeId) *T {
                return &self.values[self.place(id)];
            }

            /// Null for a number without a node, and null or the first value for a later node.
            pub fn get(self: Self, id: NodeId) ?T {
                if (self.table.get(id) == null) return null;
                const i = self.place(id);
                return if (i < self.values.len) self.values[i] else null;
            }
        };
    }

    pub fn perNode(self: *const NodeTable, comptime T: type, allocator: Allocator, value: T) Allocator.Error!PerNode(T) {
        const values = try allocator.alloc(T, self.in_use.items.len * page_len);
        @memset(values, value);
        return .{ .table = self, .values = values };
    }

    pub const Entry = struct { id: NodeId, node: *Node };

    pub const Iterator = struct {
        table: *const NodeTable,
        id: NodeId,

        pub fn next(self: *Iterator) ?Entry {
            while (self.id < self.table.made) {
                const id = self.id;
                const page = &self.table.pages.items[id / page_len];
                const nodes = page.nodes orelse {
                    self.id += page_len - id % page_len;
                    continue;
                };
                self.id += 1;
                if (page.live.isSet(id % page_len)) return .{ .id = id, .node = &nodes[id % page_len] };
            }
            return null;
        }
    };

    /// How much `iterator` goes through: the nodes, and the pages that have gone.
    pub fn walkLength(self: *const NodeTable) usize {
        return self.count + (self.pages.items.len - self.in_use.items.len);
    }

    /// All nodes in the order in which they were made. Removing one on the way is fine.
    pub fn iterator(self: *const NodeTable) Iterator {
        return self.iteratorFrom(0);
    }

    /// Those that were made when `made` was `first` or later.
    pub fn iteratorFrom(self: *const NodeTable, first: NodeId) Iterator {
        return .{ .table = self, .id = first };
    }
};
