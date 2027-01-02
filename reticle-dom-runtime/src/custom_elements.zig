//! What the document knows of custom elements: which names windows have defined, the state of each
//! element, and the reactions to what happens to it (HTML, "custom element reactions").
//!
//! - Script runs elsewhere. Each change of the tree puts its reactions into the queues of the elements
//!   it is about, and those elements on `Table.elements`. The host takes them with `take` as soon as
//!   the function that made the change is done.
//! - Elements defined in any window have a place in one list of definitions, as nodes move between
//!   windows. `Dom.defined` says which names mean something in the document of a window.
//! - Nothing is done and no node pays more than a pointer until a window defines the first element.

const std = @import("std");
const dom = @import("dom.zig");
const names = @import("names.zig");
const node_mod = @import("node.zig");
const NodeTable = @import("node_table.zig").NodeTable;
const text_limit = @import("text_limit.zig");
const tree_order = @import("tree_order.zig");

const Allocator = std.mem.Allocator;
const Dom = dom.Dom;
const DomError = node_mod.DomError;
const Node = node_mod.Node;
const NodeId = node_mod.NodeId;
const none = node_mod.none;

/// Names with a hyphen that SVG and MathML had first.
const taken_names = std.StaticStringMap(void).initComptime(.{
    .{"annotation-xml"}, .{"color-profile"},    .{"font-face"},      .{"font-face-src"},
    .{"font-face-uri"},  .{"font-face-format"}, .{"font-face-name"}, .{"missing-glyph"},
});

/// HTML, "valid custom element name". Every `PotentialCustomElementName` of older versions of the
/// standard is one, and since 2025 so is all that the parser can make a name of.
pub fn isValidName(name: []const u8) bool {
    if (name.len < 2 or !std.ascii.isLower(name[0])) return false;
    var has_hyphen = false;
    for (name) |c| switch (c) {
        '-' => has_hyphen = true,
        'A'...'Z', 0, '\t', '\n', '\x0c', '\r', ' ', '/', '>' => return false,
        else => {},
    };
    return has_hyphen and !taken_names.has(name);
}

/// The number of a definition, which no other one gets.
pub const Number = u32;

/// What script says of an element with `define`, as far as it matters here.
pub const Definition = struct {
    name: []u8,
    /// The same as `name`, unless the definition extends an element of HTML.
    local_name: []u8,
    observed: []const []u8,
    hears: Hears,

    /// Which changes it has a function for. Nothing is queued for the others.
    pub const Hears = packed struct {
        connected: bool = false,
        disconnected: bool = false,
        adopted: bool = false,
        attribute: bool = false,
    };

    fn create(allocator: Allocator, name: []const u8, local_name: []const u8, observed: []const []const u8, hears: Hears) Allocator.Error!Definition {
        const own_name = try allocator.dupe(u8, name);
        errdefer allocator.free(own_name);
        const own_local = try allocator.dupe(u8, local_name);
        errdefer allocator.free(own_local);
        const own_observed = try allocator.alloc([]u8, observed.len);
        errdefer allocator.free(own_observed);
        for (observed, own_observed, 0..) |attribute, *copy, i| copy.* = allocator.dupe(u8, attribute) catch |err| {
            for (own_observed[0..i]) |made| allocator.free(made);
            return err;
        };
        return .{ .name = own_name, .local_name = own_local, .observed = own_observed, .hears = hears };
    }

    fn deinit(self: *Definition, allocator: Allocator) void {
        allocator.free(self.name);
        allocator.free(self.local_name);
        for (self.observed) |name| allocator.free(name);
        allocator.free(self.observed);
        self.* = .{ .name = &.{}, .local_name = &.{}, .observed = &.{}, .hears = .{} };
    }

    pub fn isAutonomous(self: *const Definition) bool {
        return std.mem.eql(u8, self.name, self.local_name);
    }

    fn observes(self: *const Definition, attribute: []const u8) bool {
        if (!self.hears.attribute) return false;
        for (self.observed) |name| if (std.mem.eql(u8, name, attribute)) return true;
        return false;
    }
};

/// What happened to an attribute. The texts go with it.
pub const AttributeChange = struct {
    name: []const u8,
    old: ?[]const u8,
    new: ?[]const u8,
    namespace: ?[]const u8,
    bytes: []u8,

    fn create(allocator: Allocator, name: []const u8, old: ?[]const u8, new: ?[]const u8, namespace: ?[]const u8) Allocator.Error!*AttributeChange {
        const self = try allocator.create(AttributeChange);
        errdefer allocator.destroy(self);
        const given = [_]?[]const u8{ name, old, new, namespace };
        var length: usize = 0;
        for (given) |text| length += text_limit.lengthOf(text);
        const bytes = try allocator.alloc(u8, length);
        var kept: [given.len]?[]const u8 = @splat(null);
        var at: usize = 0;
        for (given, &kept) |text, *copy| if (text) |known| {
            copy.* = bytes[at..][0..known.len];
            @memcpy(bytes[at..][0..known.len], known);
            at += known.len;
        };
        self.* = .{ .name = kept[0].?, .old = kept[1], .new = kept[2], .namespace = kept[3], .bytes = bytes };
        return self;
    }
};

pub const Reaction = union(enum) {
    /// The definition that the element has to become.
    upgrade: Number,
    connected,
    disconnected,
    /// Both are documents.
    adopted: struct { from: NodeId, to: NodeId },
    attribute: *AttributeChange,

    pub fn deinit(self: Reaction, allocator: Allocator) void {
        switch (self) {
            .attribute => |change| {
                allocator.free(change.bytes);
                allocator.destroy(change);
            },
            else => {},
        }
    }
};

/// DOM, "custom element state", for the elements of which there is more to say than their name does.
pub const State = enum {
    /// Not a custom element, or not yet.
    plain,
    /// Its constructor threw, so it will never be one.
    failed,
    /// Its constructor is running.
    precustomized,
    custom,
};

/// What an element has that is a custom element, is about to be one, or was made with `is`.
pub const Custom = struct {
    state: State = .plain,
    /// Whether it got the interface `HTMLUnknownElement` in place of what its constructor did not make.
    is_unknown: bool = false,
    /// Whether an upgrade is in `reactions`.
    is_due: bool = false,
    /// Holds unless the state is `plain` or `failed`.
    definition: Number = 0,
    /// DOM, "is value".
    is: ?[]u8 = null,
    /// Where it was put into `Table.elements` last.
    place: usize = 0,
    /// "Custom element reaction queue". Those before `done` are over.
    reactions: std.ArrayList(Reaction) = .empty,
    done: usize = 0,

    pub fn destroy(self: *Custom, allocator: Allocator) void {
        self.forget(allocator);
        self.reactions.deinit(allocator);
        if (self.is) |text| allocator.free(text);
        allocator.destroy(self);
    }

    fn forget(self: *Custom, allocator: Allocator) void {
        for (self.reactions.items[self.done..]) |reaction| reaction.deinit(allocator);
        self.reactions.clearRetainingCapacity();
        self.done = 0;
        self.is_due = false;
    }

    /// Those that are still to come.
    pub fn waiting(self: *const Custom) []const Reaction {
        return self.reactions.items[self.done..];
    }
};

/// What the documents of all windows of a page have together.
pub const Table = struct {
    definitions: std.ArrayList(Definition) = .empty,
    /// "Custom element reactions stack": the queues of elements one after the other.
    elements: std.ArrayList(NodeId) = .empty,
    /// Where the queue on top starts. What is before it waits for functions that are not done.
    base: usize = 0,
    /// The node that left its document when it was adopted, although it still has its parent.
    taken_out: NodeId = none,
    /// What finding the elements that change took, for the host to charge.
    steps: usize = 0,
    /// For the order of the elements that one definition upgrades.
    ranks: tree_order.Ranks = .{},

    pub fn deinit(self: *Table, allocator: Allocator) void {
        for (self.definitions.items) |*definition| definition.deinit(allocator);
        self.definitions.deinit(allocator);
        self.elements.deinit(allocator);
        self.ranks.deinit(allocator);
        self.* = undefined;
    }

    /// Whether nobody has defined anything, so that nothing has to be looked at.
    pub inline fn isUnused(self: *const Table) bool {
        return self.definitions.items.len == 0;
    }

    /// Whether there are elements on top of the stack.
    pub inline fn isDue(self: *const Table) bool {
        return self.elements.items.len > self.base;
    }

    /// Opens a queue for what script does from now on. The result closes it again.
    pub fn open(self: *Table) usize {
        defer self.base = self.elements.items.len;
        return self.base;
    }

    pub fn close(self: *Table, outer: usize) void {
        self.base = outer;
    }

    /// Nothing of the window that had the definition is left.
    pub fn forget(self: *Table, allocator: Allocator, number: Number) void {
        self.definitions.items[number].deinit(allocator);
    }
};

/// What the document of a window takes as custom elements: "custom element registry".
pub const Registry = struct {
    /// By the name that script gave. The definitions own them.
    numbers: std.StringHashMapUnmanaged(Number) = .empty,
    /// The elements that came into the document before they were defined, by their names, so that a
    /// definition does not have to look for them. They are noted from the first definition on. Some may
    /// be gone until `forgetGone`, or elsewhere.
    awaited: std.StringArrayHashMapUnmanaged(Awaited) = .empty,
    is_noting: bool = false,
    /// "Throw-on-dynamic-markup-insertion counter" of the document. It is up only while the parser waits
    /// for what its own elements do, not when script inserts an element.
    no_writing: usize = 0,
    /// The nodes that the parser would not have made yet are in the document from the start. Those with
    /// these numbers are none of its custom elements so far.
    unreached: struct { from: NodeId = 0, to: NodeId = 0 } = .{},

    const Awaited = std.AutoArrayHashMapUnmanaged(NodeId, void);

    pub fn deinit(self: *Registry, allocator: Allocator) void {
        self.numbers.deinit(allocator);
        self.forgetAwaited(allocator);
        self.* = undefined;
    }

    /// Nothing will be defined any more.
    pub fn forgetAwaited(self: *Registry, allocator: Allocator) void {
        for (self.awaited.keys(), self.awaited.values()) |name, *ids| {
            allocator.free(name);
            ids.deinit(allocator);
        }
        self.awaited.clearAndFree(allocator);
    }

    fn stopAwaiting(self: *Registry, allocator: Allocator, name: []const u8) void {
        var noted = self.awaited.fetchSwapRemove(name) orelse return;
        allocator.free(noted.key);
        noted.value.deinit(allocator);
    }

    /// Drops the nodes that were freed, and the names that only they had.
    fn forgetGone(self: *Registry, allocator: Allocator, nodes: *const NodeTable) void {
        var i = self.awaited.count();
        while (i > 0) {
            i -= 1;
            const ids = &self.awaited.values()[i];
            var at = ids.count();
            while (at > 0) {
                at -= 1;
                if (nodes.get(ids.keys()[at]) == null) ids.swapRemoveAt(at);
            }
            if (ids.count() > 0) continue;
            ids.deinit(allocator);
            const name = self.awaited.keys()[i];
            self.awaited.swapRemoveAt(i);
            allocator.free(name);
        }
        if (self.awaited.count() == 0) self.awaited.clearAndFree(allocator);
    }

    fn isUnreached(self: *const Registry, id: NodeId) bool {
        return id >= self.unreached.from and id < self.unreached.to;
    }

    fn expect(self: *Registry, allocator: Allocator, id: NodeId, n: *const Node) Allocator.Error!void {
        for ([_]?[]const u8{ n.tag, isOf(n) }) |given| if (given) |name| {
            if (self.awaited.getPtr(name)) |ids| {
                try ids.put(allocator, id, {});
                continue;
            }
            try self.awaited.ensureUnusedCapacity(allocator, 1);
            var ids: Awaited = .empty;
            errdefer ids.deinit(allocator);
            try ids.put(allocator, id, {});
            self.awaited.putAssumeCapacity(try allocator.dupe(u8, name), ids);
        };
    }
};

/// To be called after nodes were freed.
pub fn forgetGone(self: *Dom) void {
    self.nodes.custom.ranks.clear(self.allocator);
    self.defined.forgetGone(self.allocator, self.nodes);
    for (self.nodes.windows.values()) |view| if (view != self) view.defined.forgetGone(self.allocator, self.nodes);
}

fn isOf(n: *const Node) ?[]const u8 {
    return (n.rare.custom() orelse return null).is;
}

/// The definition of an element that is a custom one by now.
pub fn definitionOf(self: *const Dom, n: *const Node) ?*const Definition {
    const own = n.rare.custom() orelse return null;
    return if (own.state == .custom) &self.nodes.custom.definitions.items[own.definition] else null;
}

/// Whether `n` has to be looked at when something happens to it: it is a custom element or can be one.
fn isCandidate(n: *const Node) bool {
    if (n.kind != .element or !names.isHtml(n)) return false;
    return n.rare.custom() != null or std.mem.indexOfScalar(u8, n.tag, '-') != null;
}

fn customOf(self: *Dom, id: NodeId) Allocator.Error!*Custom {
    return self.nodes.at(id).rare.ensureCustom(self.allocator);
}

/// To be called for an element that is not in a document yet, with what it was made with. Script
/// changes the attribute of the same name later without any effect.
pub fn setIs(self: *Dom, n: *Node, is: []const u8) DomError!void {
    if (n.kind != .element or !names.isHtml(n)) return;
    try text_limit.reserve(self, is.len);
    const text = try self.allocator.dupe(u8, is);
    errdefer self.allocator.free(text);
    const own = try n.rare.ensureCustom(self.allocator);
    if (own.is) |old| self.allocator.free(old);
    own.is = text;
}

/// `setIs` with what the parser found among the attributes.
pub fn noteParsed(self: *Dom, n: *Node) DomError!void {
    if (n.kind != .element or !names.isHtml(n)) return;
    for (n.attrs.items) |attr| if (attr.name.len == 2 and attr.namespace == null and std.mem.eql(u8, attr.name, "is")) {
        return setIs(self, n, attr.value);
    };
}

/// "Look up a custom element definition" for an element of HTML in `document`.
pub fn lookUp(self: *const Dom, document: NodeId, local_name: []const u8, is: ?[]const u8) ?Number {
    if (self.nodes.custom.isUnused()) return null;
    return lookUpIn(self, &(self.viewOf(document) orelse return null).defined, local_name, is);
}

fn lookUpIn(self: *const Dom, registry: *const Registry, local_name: []const u8, is: ?[]const u8) ?Number {
    for ([_]?[]const u8{ local_name, is }) |name| {
        const number = registry.numbers.get(name orelse return null) orelse continue;
        if (std.mem.eql(u8, self.nodes.custom.definitions.items[number].local_name, local_name)) return number;
    }
    return null;
}

/// Adds a definition to the document of this window, where there is none of that name, and queues the
/// upgrades of the elements that it is for. An error leaves everything as it was.
pub fn define(self: *Dom, name: []const u8, local_name: []const u8, observed: []const []const u8, hears: Definition.Hears) DomError!Number {
    const allocator = self.allocator;
    const definitions = &self.nodes.custom.definitions;
    const numbers = &self.defined.numbers;
    std.debug.assert(numbers.get(name) == null);
    try definitions.ensureUnusedCapacity(allocator, 1);
    try numbers.ensureUnusedCapacity(allocator, 1);
    var made: Definition = try .create(allocator, name, local_name, observed, hears);
    errdefer made.deinit(allocator);
    const number: Number = @intCast(definitions.items.len);
    definitions.appendAssumeCapacity(made);
    numbers.putAssumeCapacity(made.name, number);
    errdefer {
        _ = numbers.remove(made.name);
        _ = definitions.pop();
    }
    if (!self.is_closed) try upgradeFor(self, number);
    return number;
}

/// Puts an element into the queue on top of the stack, which has room for it, unless it is there.
fn putOnStack(self: *Dom, id: NodeId, own: *Custom) void {
    const table = &self.nodes.custom;
    const elements = &table.elements;
    if (own.place >= table.base and own.place < elements.items.len and elements.items[own.place] == id) return;
    elements.appendAssumeCapacity(id);
    own.place = elements.items.len - 1;
}

fn enqueue(self: *Dom, id: NodeId, own: *Custom, reaction: Reaction) Allocator.Error!void {
    try own.reactions.ensureUnusedCapacity(self.allocator, 1);
    try self.nodes.custom.elements.ensureUnusedCapacity(self.allocator, 1);
    putOnStack(self, id, own);
    own.reactions.appendAssumeCapacity(reaction);
}

/// Queues the upgrades of elements that the definition is for, where they can have one, in this order.
/// An error leaves the queues as they were.
fn queueUpgrades(self: *Dom, ids: []const NodeId, number: Number) Allocator.Error!void {
    try self.nodes.custom.elements.ensureUnusedCapacity(self.allocator, ids.len);
    for (ids) |id| try (try customOf(self, id)).reactions.ensureUnusedCapacity(self.allocator, 1);
    for (ids) |id| {
        const own = self.nodes.at(id).rare.custom().?;
        if (!own.is_due) {
            if (own.state != .plain) continue;
            own.reactions.appendAssumeCapacity(.{ .upgrade = number });
            own.is_due = true;
        }
        putOnStack(self, id, own);
    }
}

/// "Try to upgrade an element".
fn tryUpgrade(self: *Dom, view: *Dom, id: NodeId, n: *Node) Allocator.Error!void {
    if (n.rare.custom()) |own| {
        if (own.is_due) {
            // What script does now may not go on before it, whatever it waited for.
            try self.nodes.custom.elements.ensureUnusedCapacity(self.allocator, 1);
            return putOnStack(self, id, own);
        }
        if (own.state != .plain) return;
    }
    if (lookUpIn(self, &view.defined, n.tag, isOf(n))) |number| return queueUpgrades(self, &.{id}, number);
    if (view.defined.is_noting) try view.defined.expect(self.allocator, id, n);
}

/// Goes through the elements of a tree with its shadow trees in their order.
const Walk = struct {
    self: *Dom,
    top: NodeId,
    next_id: NodeId,

    fn of(self: *Dom, top: NodeId) Walk {
        return .{ .self = self, .top = top, .next_id = top };
    }

    /// The next node that `isCandidate` is true for.
    fn next(walk: *Walk) ?NodeId {
        const nodes = walk.self.nodes;
        while (walk.next_id != none) {
            const id = walk.next_id;
            const n = nodes.at(id);
            nodes.custom.steps += 1;
            walk.next_id = if (n.shadow_root != none) n.shadow_root else if (n.first_child != none) n.first_child else walk.after(id);
            if (isCandidate(n)) return id;
        }
        return null;
    }

    /// The node that follows those in `start`.
    fn after(walk: *const Walk, start: NodeId) NodeId {
        const nodes = walk.self.nodes;
        var id = start;
        while (id != walk.top) {
            const n = nodes.at(id);
            if (n.is_shadow_root) {
                // What the host has itself comes after its shadow tree.
                const host = nodes.at(n.shadow_host);
                if (host.first_child != none) return host.first_child;
                id = n.shadow_host;
            } else if (n.next_sibling != none) return n.next_sibling else id = n.parent;
        }
        return none;
    }
};

/// Whether nothing in a node that moves can be a custom element, seen without going through it.
fn isPlainLeaf(n: *const Node) bool {
    return n.first_child == none and n.shadow_root == none and !isCandidate(n);
}

/// To be called after nodes, each the next sibling of the one before, were put under a parent.
pub fn noteInserted(self: *Dom, added: []const NodeId) Allocator.Error!void {
    self.nodes.custom.ranks.noteInserted(self.allocator, self.nodes, added);
    var view: ?*Dom = null;
    for (added) |id| {
        const n = self.nodes.at(id);
        if (isPlainLeaf(n)) continue;
        const own_view = view orelse blk: {
            if (!self.isInDocument(id)) return;
            view = self.viewOf(self.documentOf(id)) orelse self;
            break :blk view.?;
        };
        const has_window = !own_view.is_closed and own_view.root == self.documentOf(id);
        var walk: Walk = .of(self, id);
        while (walk.next()) |found| {
            const node = self.nodes.at(found);
            if (definitionOf(self, node)) |definition| {
                if (definition.hears.connected) try enqueue(self, found, node.rare.custom().?, .connected);
            } else if (has_window) try tryUpgrade(self, own_view, found, node);
        }
    }
}

/// To be called before a node is taken out of its parent.
pub fn noteRemoved(self: *Dom, id: NodeId) Allocator.Error!void {
    self.nodes.custom.ranks.noteRemoved(id);
    if (self.nodes.custom.taken_out == id) {
        self.nodes.custom.taken_out = none;
        return;
    }
    if (isPlainLeaf(self.nodes.at(id)) or !self.isInDocument(id)) return;
    var walk: Walk = .of(self, id);
    while (walk.next()) |found| {
        const node = self.nodes.at(found);
        const definition = definitionOf(self, node) orelse continue;
        if (definition.hears.disconnected) try enqueue(self, found, node.rare.custom().?, .disconnected);
    }
}

/// To be called before a node with all in it goes to the document `to`. DOM has a node leave its
/// parent before that, so what `noteRemoved` is for is done here.
pub fn noteAdopted(self: *Dom, id: NodeId, to: NodeId) Allocator.Error!void {
    const table = &self.nodes.custom;
    table.taken_out = none;
    const n = self.nodes.at(id);
    if (isPlainLeaf(n)) return;
    if (n.parent != none) {
        try noteRemoved(self, id);
        table.taken_out = id;
    }
    const from = self.documentOf(id);
    var walk: Walk = .of(self, id);
    while (walk.next()) |found| {
        const node = self.nodes.at(found);
        const definition = definitionOf(self, node) orelse continue;
        if (definition.hears.adopted) try enqueue(self, found, node.rare.custom().?, .{ .adopted = .{ .from = from, .to = to } });
    }
}

/// To be called after an attribute was changed, with its local name.
pub fn noteAttribute(self: *Dom, id: NodeId, n: *const Node, name: []const u8, namespace: ?[]const u8, old: ?[]const u8) Allocator.Error!void {
    const definition = definitionOf(self, n) orelse return;
    if (!definition.observes(name)) return;
    const new = for (n.attrs.items) |attr| {
        if (std.mem.eql(u8, attr.localName(), name) and isSame(attr.uri(), namespace)) break attr.value;
    } else null;
    try enqueueAttribute(self, id, n.rare.custom().?, name, old, new, namespace);
}

fn isSame(a: ?[]const u8, b: ?[]const u8) bool {
    return if (a) |known| std.mem.eql(u8, known, b orelse return false) else b == null;
}

fn enqueueAttribute(self: *Dom, id: NodeId, own: *Custom, name: []const u8, old: ?[]const u8, new: ?[]const u8, namespace: ?[]const u8) Allocator.Error!void {
    const change: Reaction = .{ .attribute = try .create(self.allocator, name, old, new, namespace) };
    errdefer change.deinit(self.allocator);
    try enqueue(self, id, own, change);
}

/// Has the elements that were made since `Dom.nodes.made` was `first` become what their names say,
/// where they are in the document of a window, or may soon be.
pub fn noteMade(self: *Dom, first: NodeId) DomError!void {
    if (self.nodes.custom.isUnused()) return;
    var made = self.nodes.iteratorFrom(first);
    while (made.next()) |entry| {
        if (!isCandidate(entry.node)) continue;
        try tryUpgrade(self, self.viewOf(self.documentOf(entry.id)) orelse continue, entry.id, entry.node);
    }
}

/// Upgrades all in the tree of `top`, whether or not that is in a document.
pub fn upgradeIn(self: *Dom, top: NodeId) DomError!void {
    if (self.nodes.custom.isUnused()) return;
    const view = self.viewOf(self.documentOf(top)) orelse return;
    var walk: Walk = .of(self, top);
    while (walk.next()) |id| try tryUpgrade(self, view, id, self.nodes.at(id));
}

/// Queues the upgrades that a new definition of this window brings, all of them or none.
fn upgradeFor(self: *Dom, number: Number) Allocator.Error!void {
    const allocator = self.allocator;
    const registry = &self.defined;
    var due: std.ArrayList(NodeId) = .empty;
    defer due.deinit(allocator);
    if (!registry.is_noting) {
        // The next definition notes them all again, and can be of one of these names.
        errdefer registry.forgetAwaited(allocator);
        var walk: Walk = .of(self, self.root);
        while (walk.next()) |id| {
            // `reach` looks at those that are left out.
            if (registry.isUnreached(id)) continue;
            const n = self.nodes.at(id);
            if (lookUpIn(self, registry, n.tag, isOf(n)) == number) try due.append(allocator, id) else try registry.expect(allocator, id, n);
        }
        try queueUpgrades(self, due.items, number);
        registry.is_noting = true;
        return;
    }
    const name = self.nodes.custom.definitions.items[number].name;
    const noted = registry.awaited.getPtr(name) orelse return;
    try due.ensureTotalCapacity(allocator, noted.count());
    for (noted.keys()) |id| {
        const n = self.nodes.get(id) orelse continue;
        if (registry.isUnreached(id) or lookUpIn(self, registry, n.tag, isOf(n)) != number) continue;
        if (self.isInDocument(id) and self.documentOf(id) == self.root) due.appendAssumeCapacity(id);
    }
    self.nodes.custom.steps += noted.count();
    try sortByTree(self, &due, number);
    try queueUpgrades(self, due.items, number);
    registry.stopAwaiting(allocator, name);
}

/// Puts all elements that the definition is for into the order of the tree.
fn sortByTree(self: *Dom, due: *std.ArrayList(NodeId), number: Number) Allocator.Error!void {
    const nodes = self.nodes;
    if (due.items.len < 2) return;
    if (due.items.len <= nodes.count / 16) return tree_order.sort(&nodes.custom.ranks, self.allocator, nodes, due.items, &nodes.custom.steps);
    // Going through all nodes is faster than sorting many.
    due.clearRetainingCapacity();
    var walk: Walk = .of(self, self.root);
    while (walk.next()) |id| {
        const n = nodes.at(id);
        if (!self.defined.isUnreached(id) and lookUpIn(self, &self.defined, n.tag, isOf(n)) == number) try due.append(self.allocator, id);
    }
}

/// The parser of the document has come to the node `to`: what is before that and was not reached so
/// far becomes what it is defined as.
pub fn reach(self: *Dom, to: NodeId) DomError!void {
    const unreached = &self.defined.unreached;
    const first = unreached.from;
    unreached.from = @max(first, @min(to, unreached.to));
    if (self.nodes.custom.isUnused() or self.is_closed) return;
    var passed = self.nodes.iteratorFrom(first);
    while (passed.next()) |entry| {
        if (entry.id >= unreached.from) break;
        if (isCandidate(entry.node) and self.isConnected(entry.id)) try tryUpgrade(self, self, entry.id, entry.node);
    }
}

/// The next reaction of an element, which the caller frees.
pub fn take(self: *Dom, id: NodeId) ?Reaction {
    const own = (self.nodes.get(id) orelse return null).rare.custom() orelse return null;
    if (own.done == own.reactions.items.len) return null;
    const reaction = own.reactions.items[own.done];
    own.done += 1;
    if (own.done == own.reactions.items.len) {
        own.reactions.clearRetainingCapacity();
        own.done = 0;
    }
    if (reaction == .upgrade) own.is_due = false;
    return reaction;
}

/// Drops what waits on top of the stack.
pub fn dropDue(self: *Dom) void {
    const table = &self.nodes.custom;
    for (table.elements.items[table.base..]) |id| if (self.nodes.get(id)) |n| if (n.rare.custom()) |own| own.forget(self.allocator);
    table.elements.shrinkRetainingCapacity(table.base);
}

/// The first part of "upgrade an element", up to its constructor. False when it cannot become one.
pub fn beginUpgrade(self: *Dom, id: NodeId, number: Number) DomError!bool {
    const own = try customOf(self, id);
    if (own.state != .plain) return false;
    const n = self.nodes.at(id);
    const definition = &self.nodes.custom.definitions.items[number];
    own.definition = number;
    own.state = .failed;
    for (n.attrs.items) |attr| {
        if (definition.observes(attr.localName())) try enqueueAttribute(self, id, own, attr.localName(), null, attr.value, attr.uri());
    }
    if (definition.hears.connected and self.isInDocument(id)) try enqueue(self, id, own, .connected);
    return true;
}

/// The constructor of an element is about to run.
pub fn notePrecustomized(self: *Dom, id: NodeId) void {
    self.nodes.at(id).rare.custom().?.state = .precustomized;
}

/// It threw, or made something else.
pub fn failUpgrade(self: *Dom, id: NodeId) void {
    const own = self.nodes.at(id).rare.custom().?;
    own.state = .failed;
    own.forget(self.allocator);
}

pub fn noteCustom(self: *Dom, id: NodeId, number: Number) DomError!void {
    const own = try customOf(self, id);
    own.state = .custom;
    own.definition = number;
}

/// The element stands for one whose constructor failed.
pub fn noteUnknown(self: *Dom, id: NodeId) DomError!void {
    const own = try customOf(self, id);
    own.state = .failed;
    own.is_unknown = true;
}

pub fn isUnknown(n: *const Node) bool {
    return if (n.rare.custom()) |own| own.is_unknown else false;
}
