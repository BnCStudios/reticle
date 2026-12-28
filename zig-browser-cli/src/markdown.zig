//! A page as Markdown: what its elements mean, of the document as it is after its scripts, and without
//! what nobody sees.

const std = @import("std");
const dom_runtime = @import("dom_runtime");
const engine_mod = @import("engine");
const tables = @import("markdown_table.zig");
const Text = @import("markdown_text.zig").Text;

const Allocator = std.mem.Allocator;
const Dom = dom_runtime.Dom;
const Node = dom_runtime.Node;
const NodeId = dom_runtime.NodeId;
const none = dom_runtime.none;

pub const Error = anyerror;

/// The caller frees the result, which ends with a line break unless it is empty.
pub fn of(gpa: Allocator, engine: *engine_mod.BrowserEngine) ![]u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var self: Converter = .{
        .gpa = gpa,
        .arena = arena.allocator(),
        .engine = engine,
        .doc = engine.dom(),
        .page = engine.ensureLayout() catch |err| if (err == error.OutOfMemory) return err else null,
        .text = .{ .gpa = gpa },
    };
    defer self.text.deinit();
    try self.children(engine.dom().root, .{ .is_guessed = self.page == null });
    if (self.text.out.items.len > 0) try self.text.out.append(gpa, '\n');
    return self.text.out.toOwnedSlice(gpa);
}

/// What an element passes on to what is in it.
pub const State = struct {
    /// Whether text here is seen.
    is_shown: bool = false,
    /// The layout knows nothing of shadow trees, and fails for some pages. There the names of elements
    /// have to do.
    is_guessed: bool = false,
    is_bold: bool = false,
    is_italic: bool = false,
    is_struck: bool = false,
    is_linked: bool = false,
    /// The items of a flex box or a grid stand apart, whatever they are.
    is_spread: bool = false,
    depth: usize = 0,
};

const Kind = enum {
    skipped,
    line_break,
    rule,
    heading,
    list,
    item,
    quote,
    preformatted,
    code,
    bold,
    italic,
    struck,
    link,
    image,
    table,
    slot,
    other,
};

const kinds: std.StaticStringMap(Kind) = .initComptime(.{
    .{ "script", .skipped },       .{ "style", .skipped },  .{ "template", .skipped }, .{ "noscript", .skipped },
    .{ "head", .skipped },         .{ "svg", .skipped },    .{ "math", .other },       .{ "textarea", .skipped },
    .{ "select", .skipped },       .{ "iframe", .skipped }, .{ "object", .skipped },   .{ "video", .skipped },
    .{ "audio", .skipped },        .{ "canvas", .skipped }, .{ "br", .line_break },    .{ "hr", .rule },
    .{ "h1", .heading },           .{ "h2", .heading },     .{ "h3", .heading },       .{ "h4", .heading },
    .{ "h5", .heading },           .{ "h6", .heading },     .{ "ul", .list },          .{ "ol", .list },
    .{ "menu", .list },            .{ "li", .item },        .{ "blockquote", .quote }, .{ "pre", .preformatted },
    .{ "listing", .preformatted }, .{ "code", .code },      .{ "kbd", .code },         .{ "samp", .code },
    .{ "tt", .code },              .{ "b", .bold },         .{ "strong", .bold },      .{ "i", .italic },
    .{ "em", .italic },            .{ "del", .struck },     .{ "s", .struck },         .{ "strike", .struck },
    .{ "a", .link },               .{ "img", .image },      .{ "table", .table },      .{ "slot", .slot },
});

const blocks: std.StaticStringMap(void) = .initComptime(.{
    .{"address"}, .{"article"}, .{"aside"}, .{"blockquote"}, .{"dd"},      .{"details"}, .{"div"},   .{"dl"}, .{"dt"},     .{"fieldset"}, .{"figcaption"}, .{"figure"},
    .{"footer"},  .{"form"},    .{"h1"},    .{"h2"},         .{"h3"},      .{"h4"},      .{"h5"},    .{"h6"}, .{"header"}, .{"hr"},       .{"li"},         .{"main"},
    .{"nav"},     .{"ol"},      .{"p"},     .{"pre"},        .{"section"}, .{"summary"}, .{"table"}, .{"ul"},
});

const cells: std.StaticStringMap(void) = .initComptime(.{ .{"td"}, .{"th"}, .{"button"} });

pub const Converter = struct {
    gpa: Allocator,
    /// For what lives until the end.
    arena: Allocator,
    engine: *engine_mod.BrowserEngine,
    doc: *Dom,
    /// Null for a page that has no layout.
    page: ?PagePointer,
    text: Text,

    const PagePointer = @typeInfo(@typeInfo(@TypeOf(engine_mod.BrowserEngine.ensureLayout)).@"fn".return_type.?).error_union.payload;

    pub fn children(self: *Converter, id: NodeId, state: State) Error!void {
        const node = self.doc.get(id) orelse return;
        if (state.depth > self.doc.limits.max_depth) return;
        var inner = state;
        inner.depth += 1;
        if (node.shadow_root != none) {
            inner.is_guessed = true;
            return self.children(node.shadow_root, inner);
        }
        var child = node.first_child;
        while (child != none) : (child = self.doc.nodes.at(child).next_sibling) try self.one(child, inner);
    }

    fn one(self: *Converter, id: NodeId, state: State) Error!void {
        const node = self.doc.get(id) orelse return;
        switch (node.kind) {
            .text => if (state.is_shown) try self.text.write(node.text),
            .element => try self.element(id, node, state),
            else => {},
        }
    }

    pub const Look = struct { is_shown: bool, has_box: bool = true, is_block: bool = false, is_apart: bool = false, spreads: bool = false };

    /// Null when neither the element nor anything in it is displayed.
    pub fn look(self: *const Converter, id: NodeId, node: *const Node, state: State) ?Look {
        if (state.is_guessed) {
            if (self.doc.getAttribute(id, "hidden") != null) return null;
            return .{ .is_shown = true, .is_block = blocks.has(node.tag), .is_apart = cells.has(node.tag) };
        }
        const page = self.page.?;
        const at = page.boxes.get(id) orelse return .{ .is_shown = false, .has_box = false };
        const style = &page.tree.nodes.items[at].style;
        return switch (style.display) {
            .none => null,
            .inline_flow => .{ .is_shown = style.visible },
            .inline_block, .table_cell => .{ .is_shown = style.visible, .is_apart = true },
            .flex, .grid => .{ .is_shown = style.visible, .is_block = true, .spreads = true },
            else => .{ .is_shown = style.visible, .is_block = true },
        };
    }

    fn element(self: *Converter, id: NodeId, node: *const Node, given: State) Error!void {
        const kind = if (node.namespace.len > 0) .skipped else kinds.get(node.tag) orelse Kind.other;
        if (kind == .skipped) return;
        const seen = self.look(id, node, given) orelse return;
        var state = given;
        state.is_shown = seen.is_shown;
        state.is_spread = seen.spreads;
        const is_block = seen.is_block and kind != .line_break;
        self.text.leave(if (is_block) .block else if (seen.is_apart or given.is_spread) .space else .none);
        defer self.text.leave(if (is_block) .block else if (seen.is_apart or given.is_spread) .space else .none);
        switch (kind) {
            .skipped => unreachable,
            .other => try self.children(id, state),
            .slot => try self.slot(id, state),
            .line_break => self.text.leave(.line),
            .rule => if (state.is_shown) try self.text.rule(),
            .heading => try self.heading(id, node.tag[1] - '0', state),
            .list => try self.list(id, node, state),
            // One without a list.
            .item => try self.item(id, "- ", state),
            .quote => {
                const mark = try self.text.open("> ", "> ");
                try self.children(id, state);
                self.text.close(mark);
            },
            .preformatted => try self.preformatted(id, state),
            .code => try self.code(id, state),
            .bold => try self.marked(id, "**", "is_bold", state),
            .italic => try self.marked(id, "*", "is_italic", state),
            .struck => try self.marked(id, "~~", "is_struck", state),
            .link => try self.link(id, state),
            .image => if (state.is_shown) try self.image(id),
            .table => if (!try tables.write(self, id, state)) try self.children(id, state),
        }
    }

    /// The elements of the page that the shadow tree shows here, which have boxes again.
    fn slot(self: *Converter, id: NodeId, state: State) Error!void {
        const shown = try self.doc.assignedNodes(self.gpa, id, .{});
        defer self.gpa.free(shown);
        if (shown.len == 0) return self.children(id, state);
        var outside = state;
        outside.is_guessed = self.page == null;
        for (shown) |child| try self.one(child, outside);
    }

    fn heading(self: *Converter, id: NodeId, level: usize, given: State) !void {
        var state = given;
        state.is_bold = true;
        const inside = try self.apart(id, state);
        defer self.gpa.free(inside.text);
        if (inside.text.len == 0) return;
        // Not in the middle of a line, such as in a link.
        if (!self.text.is_flat) try self.text.raw("######"[0..level]);
        if (!self.text.is_flat) try self.text.raw(" ");
        try self.text.raw(inside.text);
    }

    fn list(self: *Converter, id: NodeId, node: *const Node, state: State) Error!void {
        // A list in an item stands directly below its text.
        if (self.text.isInItem() and self.text.pending.items.len == 0) self.text.gap = @fromBackingInt(@min(@backingInt(self.text.gap), @backingInt(Text.Gap.line)));
        const is_ordered = std.mem.eql(u8, node.tag, "ol");
        var number: u32 = if (is_ordered) numberOf(self.doc.getAttribute(id, "start")) orelse 1 else 0;
        var child = node.first_child;
        while (child != none) : (child = self.doc.nodes.at(child).next_sibling) {
            const inner = self.doc.nodes.at(child);
            if (inner.kind != .element) continue;
            var deeper = state;
            deeper.depth += 1;
            if (!std.mem.eql(u8, inner.tag, "li")) {
                try self.one(child, deeper);
                continue;
            }
            const seen = self.look(child, inner, deeper) orelse continue;
            deeper.is_shown = seen.is_shown;
            deeper.is_spread = seen.spreads;
            if (is_ordered) number = numberOf(self.doc.getAttribute(child, "value")) orelse number;
            var marker: [16]u8 = undefined;
            try self.item(child, if (is_ordered) std.fmt.bufPrint(&marker, "{d}. ", .{number}) catch unreachable else "- ", deeper);
            number +|= 1;
        }
    }

    /// More digits are no number of a list.
    fn numberOf(text: ?[]const u8) ?u32 {
        const number = std.fmt.parseInt(u32, std.mem.trim(u8, text orelse return null, " \t\r\n"), 10) catch return null;
        return if (number < 1_000_000_000) number else null;
    }

    fn item(self: *Converter, id: NodeId, marker: []const u8, state: State) !void {
        const spaces: [16]u8 = comptime @splat(' ');
        const length = self.text.out.items.len;
        const mark = try self.text.open(marker, spaces[0..marker.len]);
        try self.children(id, state);
        self.text.close(mark);
        if (self.text.out.items.len > length) self.text.gap = .line;
    }

    const Apart = struct {
        text: []u8,
        /// Whether space was at its ends.
        starts: bool,
        ends: bool,
    };

    /// What is in an element, on one line. The caller frees the text.
    pub fn apart(self: *Converter, id: NodeId, state: State) Error!Apart {
        const outer = self.text;
        self.text = .{ .gpa = self.gpa, .is_flat = true };
        defer self.text = outer;
        errdefer self.text.deinit();
        try self.children(id, state);
        const ends = self.text.gap != .none;
        self.text.pending.deinit(self.gpa);
        self.text.prefix.deinit(self.gpa);
        return .{ .text = try self.text.out.toOwnedSlice(self.gpa), .starts = self.text.starts_with_gap, .ends = ends };
    }

    fn marked(self: *Converter, id: NodeId, comptime mark: []const u8, comptime name: []const u8, given: State) Error!void {
        if (@field(given, name) or self.hasBlock(id, given.depth)) return self.children(id, given);
        var state = given;
        @field(state, name) = true;
        const inside = try self.apart(id, state);
        defer self.gpa.free(inside.text);
        if (inside.starts) self.text.leave(.space);
        if (inside.text.len > 0) {
            // Two in a row are one, as the marks between them would mean something else.
            if (self.text.gap == .none and self.text.closed == self.text.out.items.len and std.mem.endsWith(u8, self.text.out.items, mark)) {
                self.text.out.items.len -= mark.len;
            } else try self.text.raw(mark);
            try self.text.raw(inside.text);
            try self.text.raw(mark);
            self.text.closed = self.text.out.items.len;
        }
        if (inside.ends) self.text.leave(.space);
    }

    fn hasBlock(self: *const Converter, id: NodeId, depth: usize) bool {
        if (self.text.is_flat or depth > self.doc.limits.max_depth) return false;
        var child = self.doc.nodes.at(id).first_child;
        while (child != none) : (child = self.doc.nodes.at(child).next_sibling) {
            const node = self.doc.nodes.at(child);
            if (node.kind != .element) continue;
            const seen = self.look(child, node, .{ .is_guessed = self.page == null }) orelse continue;
            if (seen.is_block or self.hasBlock(child, depth + 1)) return true;
        }
        return false;
    }

    fn link(self: *Converter, id: NodeId, given: State) !void {
        const url = if (given.is_linked) null else try self.address(self.doc.getAttribute(id, "href"));
        if (url == null) return self.children(id, given);
        var state = given;
        state.is_linked = true;
        const inside = try self.apart(id, state);
        defer self.gpa.free(inside.text);
        var name: []const u8 = inside.text;
        // Such as one with an icon only.
        if (name.len == 0 and given.is_shown) for ([_][]const u8{ "aria-label", "title" }) |attribute| {
            const label = self.doc.getAttribute(id, attribute) orelse continue;
            name = try self.plain(label);
            if (name.len > 0) break;
        };
        if (inside.starts) self.text.leave(.space);
        if (name.len > 0) for ([_][]const u8{ "[", name, "](", url.?, ")" }) |part| try self.text.raw(part);
        if (inside.ends) self.text.leave(.space);
    }

    fn image(self: *Converter, id: NodeId) !void {
        const alt = self.doc.getAttribute(id, "alt");
        // It says of itself that it means nothing.
        if (alt != null and std.mem.trim(u8, alt.?, " \t\r\n").len == 0) return;
        const name = if (alt) |text| try self.plain(text) else "";
        const url = try self.address(self.doc.getAttribute(id, "src")) orelse return self.text.raw(name);
        for ([_][]const u8{ "![", name, "](", url, ")" }) |part| try self.text.raw(part);
    }

    /// Text from an attribute, on one line.
    fn plain(self: *Converter, text: []const u8) ![]const u8 {
        var line: Text = .{ .gpa = self.arena, .is_flat = true };
        try line.write(text);
        return line.out.items;
    }

    /// The whole address, or null when it leads nowhere outside of the page.
    fn address(self: *Converter, given: ?[]const u8) !?[]const u8 {
        const raw = std.mem.trim(u8, given orelse return null, " \t\r\n\x0c");
        if (raw.len == 0) return null;
        const url = try self.engine.resolveUrl(raw) orelse return null;
        defer self.engine.state.allocator.free(url);
        for ([_][]const u8{ "http:", "https:", "file:", "mailto:", "tel:" }) |scheme| {
            if (std.ascii.startsWithIgnoreCase(url, scheme)) break;
        } else return null;
        var out: std.ArrayList(u8) = .empty;
        for (url) |c| switch (c) {
            0...' ', '(', ')', '<', '>', '|', '\\', 0x7f => try out.print(self.arena, "%{X:0>2}", .{c}),
            else => try out.append(self.arena, c),
        };
        return out.items;
    }

    fn code(self: *Converter, id: NodeId, state: State) !void {
        const inside = try self.literal(id, state);
        const whole = std.mem.trim(u8, inside, " \t\r\n");
        if (whole.len == 0) return;
        const is_line = std.mem.indexOfScalar(u8, whole, '\n') == null;
        if (!is_line) for (inside) |*c| if (std.ascii.isWhitespace(c.*)) {
            c.* = ' ';
        };
        const fence = try self.ticks(whole, 1);
        const pad: []const u8 = if (whole[0] == '`' or whole[whole.len - 1] == '`') " " else "";
        if (std.ascii.isWhitespace(inside[0])) self.text.leave(.space);
        for ([_][]const u8{ fence, pad, whole, pad, fence }) |part| try self.text.raw(part);
        if (std.ascii.isWhitespace(inside[inside.len - 1])) self.text.leave(.space);
    }

    fn preformatted(self: *Converter, id: NodeId, state: State) !void {
        if (self.text.is_flat) return self.code(id, state);
        const inside = try self.literal(id, state);
        const whole = std.mem.trimEnd(u8, if (std.mem.startsWith(u8, inside, "\n")) inside[1..] else inside, " \t\r\n");
        if (whole.len == 0) return;
        const fence = try self.ticks(whole, 3);
        try self.text.raw(fence);
        try self.text.raw(self.language(id));
        var lines = std.mem.splitScalar(u8, whole, '\n');
        while (lines.next()) |line| try self.text.line(std.mem.trimEnd(u8, line, "\r"));
        try self.text.line(fence);
    }

    /// As highlighters and Markdown programs write it: `<pre><code class="language-zig">`.
    fn language(self: *const Converter, id: NodeId) []const u8 {
        const first = self.doc.nodes.at(id).first_child;
        for ([_]NodeId{ id, first }) |one_of| {
            const classes = if (one_of == none) null else self.doc.getAttribute(one_of, "class");
            var words = std.mem.tokenizeAny(u8, classes orelse continue, " \t\r\n");
            while (words.next()) |word| for ([_][]const u8{ "language-", "lang-" }) |start| {
                const name = std.mem.cutPrefix(u8, word, start) orelse continue;
                for (name) |c| {
                    if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "+-#._", c) == null) break;
                } else return name;
            };
        }
        return "";
    }

    /// More of them than are anywhere in the text.
    fn ticks(self: *Converter, text: []const u8, least: usize) ![]const u8 {
        var longest: usize = 0;
        var run: usize = 0;
        for (text) |c| {
            run = if (c == '`') run + 1 else 0;
            longest = @max(longest, run);
        }
        const out = try self.arena.alloc(u8, @max(least, longest + 1));
        @memset(out, '`');
        return out;
    }

    /// The text of code, with its spaces and lines. It lives until the end.
    fn literal(self: *Converter, id: NodeId, state: State) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        try self.collect(id, state, &out);
        return out.items;
    }

    fn collect(self: *Converter, id: NodeId, state: State, out: *std.ArrayList(u8)) Allocator.Error!void {
        if (state.depth > self.doc.limits.max_depth) return;
        var inner = state;
        inner.depth += 1;
        var child = self.doc.nodes.at(id).first_child;
        while (child != none) : (child = self.doc.nodes.at(child).next_sibling) {
            const node = self.doc.nodes.at(child);
            switch (node.kind) {
                .text => if (state.is_shown) try out.appendSlice(self.arena, node.text),
                .element => {
                    if (std.mem.eql(u8, node.tag, "br")) {
                        try out.append(self.arena, '\n');
                        continue;
                    }
                    const seen = self.look(child, node, state) orelse continue;
                    // Highlighters put each line into an element of its own.
                    const is_line = seen.is_block and out.items.len > 0 and out.items[out.items.len - 1] != '\n';
                    if (is_line) try out.append(self.arena, '\n');
                    inner.is_shown = seen.is_shown;
                    try self.collect(child, inner, out);
                },
                else => {},
            }
        }
    }
};
