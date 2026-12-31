//! `DOM.performSearch`: the nodes that a text stands for, as part of a name, an attribute or a text, or
//! as a selector.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const nextInTree = @import("../bridge/node_lists.zig").nextInTree;
const known_nodes = @import("known_nodes.zig");
const Request = @import("request.zig").Request;

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;
const containsIgnoreCase = std.ascii.findIgnoreCase;

/// A client that lets go of none loses the oldest.
const max_searches = 64;

const Found = struct { number: u64, nodes: []NodeId };

pub const Searches = struct {
    items: std.ArrayList(Found) = .empty,
    next_number: u64 = 1,

    pub fn clear(self: *Searches, allocator: std.mem.Allocator) void {
        for (self.items.items) |found| allocator.free(found.nodes);
        self.items.clearRetainingCapacity();
    }

    pub fn deinit(self: *Searches, allocator: std.mem.Allocator) void {
        self.clear(allocator);
        self.items.deinit(allocator);
    }

    fn find(self: *const Searches, it: Request) ?usize {
        const name = it.string("searchId") orelse return null;
        if (!std.mem.startsWith(u8, name, "search-")) return null;
        const number = std.fmt.parseInt(u64, name["search-".len..], 10) catch return null;
        for (self.items.items, 0..) |found, i| if (found.number == number) return i;
        return null;
    }

    fn remove(self: *Searches, allocator: std.mem.Allocator, i: usize) void {
        allocator.free(self.items.orderedRemove(i).nodes);
    }
};

/// As in the panel of Chrome: `<a>` is a whole name, `<a` its start, and `"x"` a whole value.
const Query = struct {
    name: []const u8,
    from_start: bool,
    to_end: bool,
    value: []const u8,
    is_whole_value: bool,
    text: []const u8,

    fn of(text: []const u8) Query {
        const from_start = std.mem.startsWith(u8, text, "<");
        const to_end = std.mem.endsWith(u8, text, ">");
        const quoted = text.len >= 2 and text[0] == '"' and text[text.len - 1] == '"';
        const start: usize = @intFromBool(from_start);
        return .{
            .name = text[start..@max(start, text.len - @intFromBool(to_end))],
            .from_start = from_start,
            .to_end = to_end,
            .value = if (quoted) text[1 .. text.len - 1] else text,
            .is_whole_value = quoted,
            .text = text,
        };
    }

    fn matches(self: *const Query, doc: *const Dom, id: NodeId) bool {
        const node = doc.get(id) orelse return false;
        switch (node.kind) {
            .text, .comment => return containsIgnoreCase(node.text, self.text) != null,
            .element => {},
            else => return false,
        }
        if (self.name.len > 0) if (switch (@as(u2, @intFromBool(self.from_start)) * 2 + @intFromBool(self.to_end)) {
            0 => containsIgnoreCase(node.tag, self.name) != null,
            1 => std.ascii.endsWithIgnoreCase(node.tag, self.name),
            2 => std.ascii.startsWithIgnoreCase(node.tag, self.name),
            3 => std.ascii.eqlIgnoreCase(node.tag, self.name),
        }) return true;
        for (node.attrs.items) |*attr| {
            if (containsIgnoreCase(attr.name, self.text) != null) return true;
            if (if (self.is_whole_value) std.mem.eql(u8, attr.value, self.value) else containsIgnoreCase(attr.value, self.value) != null) return true;
        }
        return false;
    }
};

pub fn perform(it: Request) ![]u8 {
    const text = std.mem.trim(u8, it.string("query") orelse return it.invalid("query: a string is required"), " \t\n\r\x0c");
    const st = it.engine.state;
    const doc = &st.dom;
    const allocator = st.devtools.allocator;
    var nodes: std.array_hash_map.Auto(NodeId, void) = .empty;
    defer nodes.deinit(allocator);
    if (text.len > 0) {
        const query: Query = .of(text);
        var cur = doc.root;
        while (cur != none) : (cur = nextInTree(doc, doc.root, cur)) {
            if (query.matches(doc, cur)) try nodes.put(allocator, cur, {});
        }
        if (doc.querySelectorAll(allocator, text)) |found| {
            defer allocator.free(found);
            for (found) |id| try nodes.put(allocator, id, {});
        } else |err| if (err == error.OutOfMemory) return error.OutOfMemory;
    }

    const searches = &st.devtools.searches;
    try searches.items.ensureTotalCapacity(allocator, max_searches);
    const own = try allocator.dupe(NodeId, nodes.keys());
    if (searches.items.items.len == max_searches) searches.remove(allocator, 0);
    const number = searches.next_number;
    searches.next_number += 1;
    searches.items.appendAssumeCapacity(.{ .number = number, .nodes = own });
    var name: [32]u8 = undefined;
    return it.answer(.{ .searchId = std.fmt.bufPrint(&name, "search-{d}", .{number}) catch unreachable, .resultCount = own.len });
}

pub fn getResults(it: Request) ![]u8 {
    const st = it.engine.state;
    const i = st.devtools.searches.find(it) orelse return it.refuse("No search session with given id found");
    const nodes = st.devtools.searches.items.items[i].nodes;
    const from = std.math.cast(usize, it.int("fromIndex") orelse -1) orelse return it.refuse("Invalid search result range");
    const to = std.math.cast(usize, it.int("toIndex") orelse -1) orelse return it.refuse("Invalid search result range");
    if (to > nodes.len or from >= to) return it.refuse("Invalid search result range");
    const out = try it.allocator.alloc(u64, to - from);
    defer it.allocator.free(out);
    for (nodes[from..to], out) |node, *number| {
        // Those that are gone have no number any more.
        number.* = if (st.dom.get(node) == null) 0 else st.devtools.numberOf(node);
        if (number.* != 0) try known_nodes.introduce(st, node);
    }
    return it.answer(.{ .nodeIds = out });
}

pub fn discard(it: Request) ![]u8 {
    const devtools = it.engine.state.devtools;
    if (devtools.searches.find(it)) |i| devtools.searches.remove(devtools.allocator, i);
    return it.done();
}
