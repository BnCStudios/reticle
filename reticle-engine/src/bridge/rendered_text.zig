//! The text of an element as it is rendered (HTML, "get the text steps"): without what is not shown,
//! with white space collapsed as CSS says, and with line breaks between blocks. It follows from the
//! styles alone. The start of an element in a paragraph depends on what is before it there.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const style_api = @import("style_api.zig");

const Bridge = bridge_mod.Bridge;
const NodeId = dom_runtime_mod.NodeId;
const Node = dom_runtime_mod.Node;
const Vm = js_mod.vm.Vm;
const none = dom_runtime_mod.none;

/// How an element takes part in the text.
const Look = struct {
    outside: enum { none, contents, flowing, atomic, block } = .flowing,
    inside: enum { flow, items, table } = .flow,
    part: enum { none, row, group, cell, caption } = .none,
    /// Does not end the line that it is taken out of.
    is_floating: bool = false,
    is_visible: bool = true,
    /// Counts for what is selected only.
    is_selectable: bool = true,
    keeps_spaces: bool = false,
    keeps_newlines: bool = false,
    letters: enum { as_given, upper, lower, capital } = .as_given,

    /// Whether its text continues that around it.
    fn isOpen(self: Look) bool {
        return self.outside == .contents or self.outside == .flowing and self.part == .none;
    }
};

const displays: std.StaticStringMap(Look) = .initComptime(.{
    .{ "none", Look{ .outside = .none } },
    .{ "table-column", Look{ .outside = .none } },
    .{ "table-column-group", Look{ .outside = .none } },
    .{ "contents", Look{ .outside = .contents } },
    .{ "inline-block", Look{ .outside = .atomic } },
    .{ "inline-flex", Look{ .outside = .atomic, .inside = .items } },
    .{ "inline-grid", Look{ .outside = .atomic, .inside = .items } },
    .{ "inline-table", Look{ .outside = .atomic, .inside = .table } },
    .{ "block", Look{ .outside = .block } },
    .{ "flow-root", Look{ .outside = .block } },
    .{ "list-item", Look{ .outside = .block } },
    .{ "flex", Look{ .outside = .block, .inside = .items } },
    .{ "grid", Look{ .outside = .block, .inside = .items } },
    .{ "table", Look{ .outside = .block, .inside = .table } },
    .{ "table-caption", Look{ .outside = .block, .part = .caption } },
    .{ "table-row-group", Look{ .inside = .table, .part = .group } },
    .{ "table-header-group", Look{ .inside = .table, .part = .group } },
    .{ "table-footer-group", Look{ .inside = .table, .part = .group } },
    .{ "table-row", Look{ .inside = .table, .part = .row } },
    .{ "table-cell", Look{ .part = .cell } },
});

/// What an element is besides its style.
const Kind = enum { plain, line_break, paragraph, replaced, select, details, svg };

const kinds: std.StaticStringMap(Kind) = .initComptime(.{
    .{ "br", .line_break },   .{ "p", .paragraph },       .{ "select", .select },     .{ "details", .details },
    .{ "audio", .replaced },  .{ "canvas", .replaced },   .{ "embed", .replaced },    .{ "frame", .replaced },
    .{ "iframe", .replaced }, .{ "img", .replaced },      .{ "input", .replaced },    .{ "meter", .replaced },
    .{ "object", .replaced }, .{ "progress", .replaced }, .{ "textarea", .replaced }, .{ "video", .replaced },
});

fn kindOf(node: *const Node) Kind {
    if (dom_runtime_mod.names.isHtml(node)) return kinds.get(node.tag) orelse .plain;
    return if (std.mem.eql(u8, node.tag, "svg")) .svg else .plain;
}

fn isTag(node: *const Node, tag: []const u8) bool {
    return node.kind == .element and std.mem.eql(u8, node.tag, tag);
}

/// The text of `id`, or null if the element is not rendered, so that all its text counts. To be freed
/// by the caller.
pub fn of(bridge: *Bridge, id: NodeId) !?[]u8 {
    var arena: std.heap.ArenaAllocator = .init(bridge.allocator);
    defer arena.deinit();
    var writer: Writer = .{ .bridge = bridge, .vm = &bridge.js.inner, .a = arena.allocator() };
    switch (try writer.placeOf(id)) {
        .nowhere => return null,
        .closed => {},
        .shown => try writer.target(id),
    }
    return try writer.text();
}

/// The text that a user sees of what is selected. To be freed by the caller.
pub fn ofRange(bridge: *Bridge, range: *const dom_runtime_mod.Range) ![]u8 {
    var arena: std.heap.ArenaAllocator = .init(bridge.allocator);
    defer arena.deinit();
    const dom = bridge.dom;
    const common = range.commonAncestorContainer();
    const top = if (dom.get(common).?.isCharacterData()) dom.get(common).?.parent else common;
    var clip: Clip = .{ .start = range.start.place, .end = range.end.place };
    for ([_]*[]const NodeId{ &clip.start_way, &clip.end_way }, [_]NodeId{ clip.start.container, clip.end.container }) |way, from| {
        var nodes: std.ArrayList(NodeId) = .empty;
        var cur = from;
        while (cur != top) : (cur = dom.get(cur).?.parent) try nodes.append(arena.allocator(), cur);
        try nodes.append(arena.allocator(), top);
        way.* = nodes.items;
    }
    var writer: Writer = .{ .bridge = bridge, .vm = &bridge.js.inner, .a = arena.allocator(), .clip = clip };
    const element = if (dom.get(top).?.isShadowRoot()) dom.get(top).?.shadow_host else top;
    if (dom.get(element).?.kind != .element) {
        try writer.children(top, .{});
    } else if (try writer.placeOf(element) == .shown) {
        var look = try writer.lookOf(element, false);
        var cur = element;
        look.is_selectable = while (dom.get(cur)) |_| : (cur = dom_runtime_mod.shadow.flatParent(dom, cur)) {
            if (try writer.selects(cur)) |known| break known;
        } else true;
        if (!look.is_selectable) look.is_visible = false;
        if (element == top) try writer.inside(top, look) else try writer.children(top, look);
    }
    return try writer.text();
}

/// The part of the tree that is asked for, with the nodes from each of its ends up to the top.
const Clip = struct {
    start: dom_runtime_mod.range.Place,
    end: dom_runtime_mod.range.Place,
    start_way: []const NodeId = &.{},
    end_way: []const NodeId = &.{},

    /// The first child of `id` that has something of it, for a node on the way to its start.
    fn firstIn(self: *const Clip, dom: *const dom_runtime_mod.Dom, id: NodeId) NodeId {
        const i = std.mem.indexOfScalar(NodeId, self.start_way, id) orelse return dom.get(id).?.first_child;
        return if (i > 0) self.start_way[i - 1] else self.start.childAfter(dom.nodes);
    }

    /// The first child behind it, or `none`.
    fn stopIn(self: *const Clip, dom: *const dom_runtime_mod.Dom, id: NodeId) NodeId {
        const i = std.mem.indexOfScalar(NodeId, self.end_way, id) orelse return none;
        return if (i > 0) dom.get(self.end_way[i - 1]).?.next_sibling else self.end.childAfter(dom.nodes);
    }

    fn textOf(self: *const Clip, id: NodeId, text: []const u8) []const u8 {
        const byteOffset = dom_runtime_mod.text_units.byteOffset;
        const from = if (id == self.start.container) byteOffset(text, self.start.offset) else 0;
        const to = if (id == self.end.container) byteOffset(text, self.end.offset) else text.len;
        return text[from..to];
    }
};

const Piece = struct {
    /// Between two texts, the greatest number of line breaks counts.
    breaks: u8 = 0,
    start: usize = 0,
    end: usize = 0,
    /// A space that only stays if something follows it in its line.
    is_open: bool = false,
};

/// The line that the text is at the end of.
const Line = struct {
    /// Whether a space that collapses goes away here.
    drops: bool = true,
    /// Where `pieces` has the open space.
    space: ?usize = null,
    in_word: bool = false,
};

const Writer = struct {
    bridge: *Bridge,
    vm: *Vm,
    a: std.mem.Allocator,
    bytes: std.ArrayList(u8) = .empty,
    pieces: std.ArrayList(Piece) = .empty,
    line: Line = .{},
    /// Null for all of an element. What the user cannot select counts only in a selection.
    clip: ?Clip = null,

    fn get(self: *const Writer, id: NodeId) ?*const Node {
        return self.bridge.dom.get(id);
    }

    /// The pieces as one text. Line breaks at its start and end go away.
    fn text(self: *const Writer) ![]u8 {
        try self.vm.chargeElements(self.pieces.items.len + self.bytes.items.len / 4);
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(self.bridge.allocator);
        try out.ensureTotalCapacity(self.bridge.allocator, self.bytes.items.len);
        var breaks: u8 = 0;
        for (self.pieces.items) |piece| {
            breaks = @max(breaks, piece.breaks);
            if (piece.breaks > 0 or piece.is_open) continue;
            if (out.items.len > 0) try out.appendNTimes(self.bridge.allocator, '\n', breaks);
            breaks = 0;
            try out.appendSlice(self.bridge.allocator, self.bytes.items[piece.start..piece.end]);
        }
        return out.toOwnedSlice(self.bridge.allocator);
    }

    fn put(self: *Writer, bytes: []const u8) !void {
        if (bytes.len == 0) return;
        const start = self.bytes.items.len;
        try self.bytes.appendSlice(self.a, bytes);
        if (self.pieces.items.len > 0) {
            const last = &self.pieces.items[self.pieces.items.len - 1];
            if (last.breaks == 0 and !last.is_open) {
                last.end = self.bytes.items.len;
                return;
            }
        }
        try self.pieces.append(self.a, .{ .start = start, .end = self.bytes.items.len });
    }

    fn breakLines(self: *Writer, count: u8) !void {
        if (count == 0) return;
        if (self.pieces.items.len > 0) {
            const last = &self.pieces.items[self.pieces.items.len - 1];
            if (last.breaks > 0) {
                last.breaks = @max(last.breaks, count);
                return;
            }
        }
        try self.pieces.append(self.a, .{ .breaks = count });
    }

    /// Something other than a space that collapses comes, so that the one before it stays.
    fn fill(self: *Writer) void {
        self.line.drops = false;
        const at = self.line.space orelse return;
        self.line.space = null;
        const pieces = self.pieces.items;
        pieces[at].is_open = false;
        if (at + 1 != pieces.len or at == 0) return;
        const before = &pieces[at - 1];
        if (before.breaks > 0 or before.is_open) return;
        before.end = pieces[at].end;
        self.pieces.items.len -= 1;
    }

    fn space(self: *Writer, is_visible: bool) !void {
        self.line.in_word = false;
        if (self.line.drops or self.line.space != null) return;
        if (!is_visible) {
            self.line.drops = true;
            return;
        }
        const start = self.bytes.items.len;
        try self.bytes.append(self.a, ' ');
        self.line.space = self.pieces.items.len;
        try self.pieces.append(self.a, .{ .start = start, .end = start + 1, .is_open = true });
    }

    fn newline(self: *Writer, is_visible: bool) !void {
        self.line = .{};
        if (is_visible) try self.put("\n");
    }

    fn words(self: *Writer, given: []const u8, look: Look) !void {
        try self.vm.chargeElements(1 + given.len / 4);
        const shown = switch (look.letters) {
            .upper => (try js_mod.letter_case.changed(self.vm, given, .upper)).bytes,
            .lower => (try js_mod.letter_case.changed(self.vm, given, .lower)).bytes,
            .as_given, .capital => given,
        };
        var i: usize = 0;
        while (i < shown.len) {
            const start = i;
            const c = shown[i];
            i += 1;
            if (look.keeps_newlines and isNewline(c)) {
                if (c == '\r' and i < shown.len and shown[i] == '\n') i += 1;
                try self.newline(look.is_visible);
            } else if (isSpace(c)) {
                while (i < shown.len and isSpace(shown[i]) and !(look.keeps_newlines and isNewline(shown[i]))) i += 1;
                if (!look.keeps_spaces) {
                    try self.space(look.is_visible);
                    continue;
                }
                self.fill();
                self.line.in_word = false;
                if (look.is_visible) try self.put(shown[start..i]);
            } else {
                while (i < shown.len and !isSpace(shown[i])) i += 1;
                self.fill();
                if (!look.is_visible) continue;
                if (look.letters == .capital) try self.capitals(shown[start..i]) else try self.put(shown[start..i]);
            }
        }
    }

    /// The first letter of each word becomes a capital.
    fn capitals(self: *Writer, given: []const u8) !void {
        const unicode = js_mod.unicode;
        var from: usize = 0;
        var i: usize = 0;
        while (i < given.len) {
            const start = i;
            const len = std.unicode.utf8ByteSequenceLength(given[i]) catch 1;
            i = @min(given.len, i + len);
            const cp: u21 = std.unicode.utf8Decode(given[start..i]) catch continue;
            const is_first = !self.line.in_word;
            const is_apostrophe = cp == '\'' or cp == 0x2019;
            if (!is_apostrophe) self.line.in_word = cp != '$' and unicode.isIdContinue(cp);
            if (!is_first or !self.line.in_word) continue;
            try self.put(given[from..start]);
            from = i;
            if (unicode.specialCase(cp, .upper)) |several| {
                // Only the first of the letters that it stands for is a capital.
                const first = std.unicode.utf8ByteSequenceLength(several[0]) catch 1;
                try self.put(several[0..first]);
                try self.put((try js_mod.letter_case.changed(self.vm, several[first..], .lower)).bytes);
                continue;
            }
            var buf: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(titled(cp), &buf) catch 0;
            try self.put(buf[0..n]);
        }
        try self.put(given[from..]);
    }

    /// How an element looks inside of one that lays out its children as items, or not.
    fn lookOf(self: *Writer, id: NodeId, is_item: bool) !Look {
        const style = try style_api.styleOf(self.bridge, id);
        var look: Look = displays.get(style.get("display") orelse "inline") orelse .{};
        const node = self.get(id).?;
        if (isTag(node, "noscript") or isTag(node, "template")) look.outside = .none;
        look.is_visible = std.mem.eql(u8, style.get("visibility") orelse "visible", "visible");
        if (self.clip != null) {
            if (std.mem.eql(u8, style.get("content-visibility") orelse "visible", "hidden")) look.outside = .none;
        }
        const white_space = style.get("white-space") orelse "normal";
        const keeps_all = for ([_][]const u8{ "pre", "pre-wrap", "break-spaces" }) |name| {
            if (std.mem.eql(u8, white_space, name)) break true;
        } else false;
        look.keeps_spaces = keeps_all;
        look.keeps_newlines = keeps_all or std.mem.eql(u8, white_space, "pre-line");
        const letters = style.get("text-transform") orelse "none";
        if (std.mem.eql(u8, letters, "uppercase")) look.letters = .upper;
        if (std.mem.eql(u8, letters, "lowercase")) look.letters = .lower;
        if (std.mem.eql(u8, letters, "capitalize")) look.letters = .capital;
        if (look.outside == .none or look.outside == .contents) return look;

        const position = style.get("position") orelse "static";
        const float = style.get("float") orelse "none";
        look.is_floating = std.mem.eql(u8, position, "absolute") or std.mem.eql(u8, position, "fixed") or
            (!is_item and !std.mem.eql(u8, float, "none"));
        if (is_item or look.is_floating) {
            look.outside = .block;
            if (look.part != .none and look.part != .cell) look.inside = .flow;
            look.part = .none;
        }
        if (look.outside == .flowing) switch (kindOf(node)) {
            .replaced, .select, .svg => look.outside = .atomic,
            else => {},
        };
        return look;
    }

    /// Whether the user can select the text of a node, or null if that is as around it.
    fn selects(self: *Writer, id: NodeId) !?bool {
        if (self.get(id).?.kind != .element) return null;
        const wanted = (try style_api.styleOf(self.bridge, id)).get("user-select") orelse return null;
        return if (std.mem.eql(u8, wanted, "auto")) null else !std.mem.eql(u8, wanted, "none");
    }

    /// Whether an element is rendered. The styles of all elements around it count.
    fn placeOf(self: *Writer, id: NodeId) !enum { shown, closed, nowhere } {
        const dom = self.bridge.dom;
        if (!dom.isConnected(id) or dom.isInert(id)) return .nowhere;
        if (isTag(dom.get(id).?, "object")) return .nowhere;
        var is_closed = false;
        var cur = id;
        while (true) {
            if ((try self.lookOf(cur, false)).outside == .none) return .nowhere;
            const node = dom.get(cur).?;
            const parent = dom.get(node.parent) orelse return .nowhere;
            if (parent.isShadowRoot()) {
                cur = dom.shadowHost(node.parent) orelse return .nowhere;
                continue;
            }
            if (parent.kind != .element) break;
            if (dom.internalShadowRoot(node.parent) != null) {
                cur = try self.slotOf(cur) orelse return .nowhere;
                continue;
            }
            switch (kindOf(parent)) {
                .replaced => return .nowhere,
                .details => if (self.shownPart(node.parent)) |shown| {
                    is_closed = is_closed or cur != shown;
                },
                .select => if (!isList(parent, dom, node.parent)) return .nowhere,
                else => {},
            }
            cur = node.parent;
        }
        return if (is_closed) .closed else .shown;
    }

    /// The slot in whose place a child of a shadow host is shown.
    fn slotOf(self: *Writer, id: NodeId) !?NodeId {
        const dom = self.bridge.dom;
        // It is looked for in the whole shadow tree.
        try self.vm.chargeElements(1 + dom.nodes.count / 8);
        return dom_runtime_mod.shadow.assignedSlot(dom, id, false);
    }

    /// The only child that a closed `<details>` shows, or none. Null for one that is open.
    fn shownPart(self: *const Writer, id: NodeId) ?NodeId {
        if (self.bridge.dom.getAttribute(id, "open") != null) return null;
        var cur = self.get(id).?.first_child;
        while (self.get(cur)) |node| : (cur = node.next_sibling) if (isTag(node, "summary")) return cur;
        return none;
    }

    /// The text of the element that is asked for.
    fn target(self: *Writer, id: NodeId) !void {
        const parent = self.get(id).?.parent;
        const is_item = if (self.get(parent)) |above| above.kind == .element and (try self.lookOf(parent, false)).inside == .items else false;
        const look = try self.lookOf(id, is_item);
        const flows = look.isOpen();
        if (flows) self.line.drops = try self.neighbour(id, .prev_sibling) != .content;
        try self.inside(id, look);
        if (flows and self.line.space != null and try self.neighbour(id, .next_sibling) == .content) self.fill();
    }

    const Direction = enum { prev_sibling, next_sibling };

    /// What is next to `id` in its paragraph.
    fn neighbour(self: *Writer, id: NodeId, comptime direction: Direction) !enum { edge, space, content } {
        const inwards = if (direction == .next_sibling) "first_child" else "last_child";
        var cur = id;
        while (true) {
            var next = @field(self.get(cur).?, @tagName(direction));
            while (next == none) {
                cur = self.get(cur).?.parent;
                const node = self.get(cur) orelse return .edge;
                if (node.kind != .element or !(try self.lookOf(cur, false)).isOpen()) return .edge;
                next = @field(node, @tagName(direction));
            }
            cur = next;
            while (true) {
                try self.vm.chargeElements(1);
                const node = self.get(cur).?;
                if (node.kind == .text) {
                    const above = self.get(node.parent).?;
                    const look: Look = if (above.kind == .element) try self.lookOf(node.parent, false) else .{};
                    try self.vm.chargeElements(node.text.len / 4);
                    switch (endOf(node.text, look, direction)) {
                        .nothing => break,
                        .edge => return .edge,
                        .space => return .space,
                        .content => return .content,
                    }
                }
                if (node.kind != .element) break;
                const look = try self.lookOf(cur, false);
                if (look.outside == .none or look.is_floating) break;
                if (kindOf(self.get(cur).?) == .line_break) return .edge;
                if (look.outside == .atomic) return .content;
                if (!look.isOpen()) return .edge;
                const child = @field(self.get(cur).?, inwards);
                if (child == none) break;
                cur = child;
            }
        }
    }

    /// What is in an element, for which there is no more to do.
    fn inside(self: *Writer, id: NodeId, look: Look) anyerror!void {
        const node = self.get(id).?;
        switch (kindOf(node)) {
            .line_break, .replaced => {},
            .select => if (self.clip == null) try self.options(id, look, isList(node, self.bridge.dom, id)),
            .svg => try self.drawing(id),
            .details => if (self.shownPart(id)) |shown| {
                if (shown != none) try self.element(shown, look);
            } else try self.children(id, look),
            .plain, .paragraph => try self.children(id, look),
        }
    }

    fn children(self: *Writer, id: NodeId, look: Look) anyerror!void {
        const in_slots = self.bridge.dom.internalShadowRoot(id) != null;
        var last_slot: NodeId = none;
        var shows_slot = false;
        var cur = if (self.clip) |*clip| clip.firstIn(self.bridge.dom, id) else self.get(id).?.first_child;
        const stop = if (self.clip) |*clip| clip.stopIn(self.bridge.dom, id) else none;
        while (self.get(cur)) |node| {
            if (cur == stop) break;
            const next = node.next_sibling;
            defer cur = next;
            if (node.kind != .text and node.kind != .element) continue;
            if (in_slots) {
                const slot = try self.slotOf(cur) orelse continue;
                if (slot != last_slot) shows_slot = try self.placeOf(slot) == .shown;
                last_slot = slot;
                if (!shows_slot) continue;
            }
            if (node.kind == .element) {
                try self.element(cur, look);
                continue;
            }
            if (look.inside != .flow) {
                // Nobody sees the space between cells or items. Other text gets a box of its own.
                if (isBlank(node.text)) continue;
                self.line = .{};
            }
            try self.words(if (self.clip) |*clip| clip.textOf(cur, node.text) else node.text, look);
        }
    }

    fn element(self: *Writer, id: NodeId, above: Look) anyerror!void {
        var look = try self.lookOf(id, above.inside == .items);
        if (look.outside == .none) return;
        if (self.clip != null) {
            look.is_selectable = try self.selects(id) orelse above.is_selectable;
            if (!look.is_selectable) look.is_visible = false;
        }
        const kind = kindOf(self.get(id).?);
        if (look.outside == .contents) {
            if (above.inside != .flow) look.inside = above.inside;
            return self.inside(id, look);
        }
        if (kind == .line_break and look.outside == .flowing) return self.newline(look.is_visible);
        const breaks: u8 = if (!look.is_visible) 0 else if (kind == .paragraph) 2 else if (look.outside == .block) 1 else 0;
        try self.breakLines(breaks);
        defer self.vm.noteElements(1);

        if (look.outside == .atomic) self.fill();
        const around = self.line;
        if (!look.isOpen()) self.line = .{};
        try self.inside(id, look);
        if (look.outside == .atomic or look.is_floating) {
            self.line = around;
        } else if (!look.isOpen()) self.line = .{};
        if (look.is_visible) switch (look.part) {
            .cell => if (try self.hasNextCell(id)) try self.put("\t"),
            .row => if (try self.hasNextRow(id)) try self.put("\n"),
            else => {},
        };
        try self.breakLines(breaks);
    }

    fn hasNextCell(self: *Writer, id: NodeId) !bool {
        var cur = self.get(id).?.next_sibling;
        while (self.get(cur)) |node| : (cur = self.get(cur).?.next_sibling) {
            try self.vm.chargeElements(1);
            if (node.kind == .text and !isBlank(node.text)) return true;
            if (node.kind != .element) continue;
            const look = try self.lookOf(cur, false);
            if (look.outside != .none) return look.part == .none or look.part == .cell;
        }
        return false;
    }

    fn hasNextRow(self: *Writer, id: NodeId) !bool {
        if (try self.hasRowFrom(self.get(id).?.next_sibling)) return true;
        const parent = self.get(id).?.parent;
        if (self.get(parent).?.kind != .element or (try self.lookOf(parent, false)).part != .group) return false;
        return self.hasRowFrom(self.get(parent).?.next_sibling);
    }

    fn hasRowFrom(self: *Writer, first: NodeId) !bool {
        var cur = first;
        while (self.get(cur)) |node| : (cur = self.get(cur).?.next_sibling) {
            try self.vm.chargeElements(1);
            if (node.kind != .element) continue;
            const look = try self.lookOf(cur, false);
            if (look.outside == .none or look.part == .caption) continue;
            if (look.part != .group) return true;
            var child = self.get(cur).?.first_child;
            while (self.get(child)) |row| : (child = self.get(child).?.next_sibling) {
                try self.vm.chargeElements(1);
                if (row.kind == .element and (try self.lookOf(child, false)).outside != .none) return true;
            }
        }
        return false;
    }

    /// The options below `id`. A select that opens a list of them has it in no box, so that the style
    /// of the options says little.
    fn options(self: *Writer, id: NodeId, above: Look, is_list: bool) anyerror!void {
        var cur = self.get(id).?.first_child;
        while (self.get(cur)) |node| {
            const next = node.next_sibling;
            defer cur = next;
            try self.vm.chargeElements(1);
            if (node.kind != .element) continue;
            const is_option = isTag(node, "option");
            const is_group = isTag(node, "optgroup");
            const look = try self.lookOf(cur, false);
            if (is_list and look.outside == .none) continue;
            if (is_option or is_group) try self.breakLines(1);
            self.line = .{};
            if (is_option) try self.children(cur, look) else try self.options(cur, above, is_list);
            self.line = .{};
            if (is_option or is_group) try self.breakLines(1);
        }
    }

    /// The texts of an SVG image, each of which is a block.
    fn drawing(self: *Writer, id: NodeId) anyerror!void {
        var cur = self.get(id).?.first_child;
        while (self.get(cur)) |node| {
            const next = node.next_sibling;
            defer cur = next;
            try self.vm.chargeElements(1);
            if (node.kind != .element) continue;
            const is_silent = for ([_][]const u8{ "title", "desc", "metadata", "style", "script" }) |tag| {
                if (std.mem.eql(u8, node.tag, tag)) break true;
            } else false;
            if (is_silent) continue;
            const has_text = std.mem.eql(u8, node.tag, "text") or std.ascii.eqlIgnoreCase(node.tag, "foreignObject");
            var look = try self.lookOf(cur, false);
            if (look.outside == .none) continue;
            if (!has_text) {
                try self.drawing(cur);
                continue;
            }
            look.inside = .flow;
            try self.breakLines(1);
            self.line = .{};
            try self.children(cur, look);
            self.line = .{};
            try self.breakLines(1);
        }
    }
};

/// Whether a select shows its options all the time.
fn isList(node: *const Node, dom: *const dom_runtime_mod.Dom, id: NodeId) bool {
    std.debug.assert(node.kind == .element);
    if (dom.getAttribute(id, "multiple") != null) return true;
    const size = std.fmt.parseInt(u32, std.mem.trim(u8, dom.getAttribute(id, "size") orelse "", " \t\r\n\x0c"), 10) catch 0;
    return size > 1;
}

fn endOf(text: []const u8, look: Look, comptime direction: Writer.Direction) enum { nothing, edge, space, content } {
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        const c = if (direction == .next_sibling) text[i] else text[text.len - 1 - i];
        if (look.keeps_newlines and isNewline(c)) return .edge;
        if (!isSpace(c) or look.keeps_spaces) return .content;
        // What comes before the text loses its own space to this one.
        if (direction == .prev_sibling) return .space;
    }
    return .nothing;
}

/// The capital that a word begins with. A letter that is two in one has a form for that.
fn titled(cp: u21) u21 {
    return switch (cp) {
        0x1C4...0x1CC => 0x1C5 + (cp - 0x1C4) / 3 * 3,
        0x1F1...0x1F3 => 0x1F2,
        else => js_mod.unicode.mapped(cp, .upper),
    };
}

fn isNewline(c: u8) bool {
    return c == '\n' or c == '\r';
}

fn isSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\x0c' or isNewline(c);
}

fn isBlank(text: []const u8) bool {
    for (text) |c| if (!isSpace(c)) return false;
    return true;
}
