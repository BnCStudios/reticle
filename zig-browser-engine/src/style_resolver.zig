const std = @import("std");
const css_mod = @import("css");
const dom_runtime_mod = @import("dom_runtime");
const render_mod = @import("render");
const computed_style = @import("computed_style.zig");

const Allocator = std.mem.Allocator;
const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const dom_none = dom_runtime_mod.none;
const StyleSheetSource = css_mod.cascade.StyleSheetSource;

/// What the styles of a document depend on.
pub const Input = struct {
    dom: *const Dom,
    decisions: ?*const computed_style.StyleDecisions = null,
    external_stylesheets: []const []const u8 = &.{},
    media: css_mod.MediaContext,
    limits: css_mod.Limits = .{},
};

/// Computes styles of single elements, and keeps what they share until the document changes: the
/// parsed style sheets, the elements as selectors see them, and the styles of ancestors.
pub const StyleResolver = struct {
    allocator: Allocator,
    user_agent: ?css_mod.StyleSheet = null,
    current: ?Current = null,

    /// What was computed for one state of the document.
    const Current = struct {
        arena: std.heap.ArenaAllocator,
        generation: u64,
        media: css_mod.MediaContext,
        external_stylesheets: []const []const u8,
        elements: []css_mod.Element = &.{},
        element_of: []?usize = &.{},
        node_of: []NodeId = &.{},
        /// By shadow root, or by the root of the document.
        sheets: std.AutoHashMapUnmanaged(NodeId, []StyleSheetSource) = .empty,
        parsed: std.ArrayList(css_mod.StyleSheet) = .empty,
        styles: std.AutoHashMapUnmanaged(usize, Entry) = .empty,
    };

    const Entry = struct {
        style: css_mod.ComputedStyle,
        inline_size: f32,
        container: ?css_mod.ContainerContext,
    };

    pub fn init(allocator: Allocator) StyleResolver {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *StyleResolver) void {
        self.forget();
        if (self.user_agent) |*sheet| sheet.deinit();
        self.* = undefined;
    }

    /// Drops what belongs to the document.
    pub fn forget(self: *StyleResolver) void {
        const now = if (self.current) |*c| c else return;
        var styles = now.styles.valueIterator();
        while (styles.next()) |entry| entry.style.deinit();
        now.styles.deinit(self.allocator);
        for (now.parsed.items) |*sheet| sheet.deinit();
        now.parsed.deinit(self.allocator);
        now.arena.deinit();
        self.current = null;
    }

    /// The style of an element. It is valid until the next call.
    pub fn styleOf(self: *StyleResolver, node: NodeId, input: Input) !*const css_mod.ComputedStyle {
        const target = input.dom.get(node) orelse return error.InvalidNode;
        if (target.kind != .element) return error.InvalidNode;
        const fresh = if (self.current) |*c|
            c.generation == input.dom.generation and std.meta.eql(c.media, input.media) and
                c.external_stylesheets.ptr == input.external_stylesheets.ptr and
                c.external_stylesheets.len == input.external_stylesheets.len
        else
            false;
        if (!fresh) try self.begin(input);
        errdefer self.forget();

        const now = &self.current.?;
        const element = elementAt(now.element_of, node) orelse return error.InvalidNode;

        // The ancestors without a style yet, from the element upwards.
        var missing: std.ArrayList(usize) = .empty;
        defer missing.deinit(self.allocator);
        var cursor: ?usize = element;
        while (cursor) |i| : (cursor = now.elements[i].parent) {
            if (now.styles.contains(i) or missing.items.len > input.dom.limits.max_depth) break;
            try missing.append(self.allocator, i);
        }
        while (missing.pop()) |i| try self.compute(i, input);
        return &now.styles.getPtr(element).?.style;
    }

    /// Hands over a style that `styleOf` returned.
    pub fn take(self: *StyleResolver, node: NodeId) css_mod.ComputedStyle {
        const now = &self.current.?;
        return now.styles.fetchRemove(now.element_of[node].?).?.value.style;
    }

    /// The style sheet of the browser, parsed once. It stays in place until `deinit`.
    pub fn userAgentSheet(self: *StyleResolver) !*const css_mod.StyleSheet {
        if (self.user_agent == null) {
            self.user_agent = try css_mod.parser.parseStylesheet(self.allocator, render_mod.ua_stylesheet, .{});
        }
        return &self.user_agent.?;
    }

    fn begin(self: *StyleResolver, input: Input) !void {
        self.forget();
        _ = try self.userAgentSheet();
        self.current = .{
            .arena = .init(self.allocator),
            .generation = input.dom.generation,
            .media = input.media,
            .external_stylesheets = input.external_stylesheets,
        };
        errdefer self.forget();
        try collectElements(&self.current.?, input.dom);
    }

    fn compute(self: *StyleResolver, element: usize, input: Input) !void {
        const now = &self.current.?;
        const node = now.node_of[element];
        const parent: ?*Entry = if (now.elements[element].parent) |p| now.styles.getPtr(p) else null;

        // The containers around the element, nearest first.
        var containers: std.ArrayList(css_mod.ContainerContext) = .empty;
        defer containers.deinit(self.allocator);
        var cursor = now.elements[element].parent;
        while (cursor) |i| : (cursor = now.elements[i].parent) {
            if (containers.items.len >= computed_style.max_container_ancestors) break;
            const entry = now.styles.getPtr(i) orelse break;
            if (entry.container) |c| try containers.append(self.allocator, c);
        }

        var style = try css_mod.cascade.computeElementStyleWithContainers(
            self.allocator,
            now.elements,
            element,
            try self.sheetsFor(node, input),
            input.dom.getAttribute(node, "style"),
            if (parent) |p| &p.style else null,
            input.media,
            containers.items,
            input.limits,
        );
        errdefer style.deinit();

        // Without layout a container has the size that its own style gives it.
        const available = if (parent) |p| p.inline_size else input.media.viewport_width;
        var units = style.lengthContext(input.media);
        units.percent_base = available;
        const inline_size = style.getLengthPx("width", units) orelse available;
        units.percent_base = input.media.viewport_height;
        const block_size = style.getLengthPx("height", units) orelse 0;
        const kind = css_mod.parseContainerType(style.getOrInitial("container-type")) orelse .normal;
        const name = std.mem.trim(u8, style.getOrInitial("container-name"), " \t\r\n");
        try now.styles.put(self.allocator, element, .{
            .style = style,
            .inline_size = inline_size,
            .container = if (kind == .normal) null else .{
                .name = if (name.len == 0 or std.ascii.eqlIgnoreCase(name, "none")) null else name,
                .container_type = kind,
                .inline_size = inline_size,
                .block_size = block_size,
            },
        });
    }

    /// The style sheets that apply to an element: those of its shadow tree or of the document.
    fn sheetsFor(self: *StyleResolver, node: NodeId, input: Input) ![]const StyleSheetSource {
        const now = &self.current.?;
        const scope = computed_style.enclosingShadowRoot(input.dom, node) orelse input.dom.root;
        const a = now.arena.allocator();
        const known = try now.sheets.getOrPut(a, scope);
        if (known.found_existing) return known.value_ptr.*;
        errdefer _ = now.sheets.remove(scope);

        // The parsed sheets point into their text.
        var texts: std.ArrayList([]u8) = .empty;
        if (scope != dom_none) try computed_style.collectStyleTextsFromSubtree(a, input.dom, scope, input.decisions, &texts, 0);

        const first = now.parsed.items.len;
        for ([_][]const []const u8{ input.external_stylesheets, texts.items }) |group| {
            for (group) |text| {
                if (now.parsed.items.len - first >= computed_style.max_style_sheets) break;
                var sheet = css_mod.parser.parseStylesheet(self.allocator, text, input.limits) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => continue,
                };
                errdefer sheet.deinit();
                try now.parsed.append(self.allocator, sheet);
            }
        }
        // The sheets themselves live in the arena, as the list may still move.
        const sources = try a.alloc(StyleSheetSource, now.parsed.items.len - first + 1);
        sources[0] = .{ .sheet = &self.user_agent.?, .origin = .user_agent };
        for (sources[1..], now.parsed.items[first..]) |*source, sheet| {
            const kept = try a.create(css_mod.StyleSheet);
            kept.* = sheet;
            source.* = .{ .sheet = kept };
        }
        known.value_ptr.* = sources;
        return sources;
    }
};

/// The elements of the document as selectors see them.
fn collectElements(now: anytype, dom: *const Dom) !void {
    const a = now.arena.allocator();
    const nodes = dom.nodes.items;
    now.element_of = try a.alloc(?usize, nodes.len);
    var node_of: std.ArrayList(NodeId) = .empty;
    for (nodes, now.element_of, 0..) |n, *element, i| {
        element.* = if (n.kind == .element) node_of.items.len else null;
        if (n.kind == .element) try node_of.append(a, @intCast(i));
    }
    now.node_of = node_of.items;
    now.elements = try a.alloc(css_mod.Element, now.node_of.len);

    for (now.node_of, now.elements) |id, *element| {
        const n = dom.get(id).?;
        element.* = .{
            .tag = n.tag,
            .state = .{ .hover = n.hover, .focus = n.focus },
            .parent = elementAt(now.element_of, n.parent),
            .prev_sibling = sibling(dom, now.element_of, n.prev_sibling, .prev_sibling),
            .next_sibling = sibling(dom, now.element_of, n.next_sibling, .next_sibling),
        };
        const attrs = try a.alloc(css_mod.Attribute, n.attrs.items.len);
        for (n.attrs.items, attrs) |from, *to| {
            // Selectors here are about attributes in no namespace.
            to.* = .{ .name = if (from.namespace == null) from.name else "", .value = from.value };
            if (std.mem.eql(u8, to.name, "id")) {
                element.id = from.value;
            } else if (std.mem.eql(u8, to.name, "class")) {
                var classes: std.ArrayList([]const u8) = .empty;
                var words = std.mem.tokenizeAny(u8, from.value, " \t\r\n\x0c");
                while (words.next()) |word| try classes.append(a, word);
                element.classes = classes.items;
            } else if (std.mem.eql(u8, to.name, "disabled")) {
                element.state.disabled = true;
            } else if (std.mem.eql(u8, to.name, "checked")) {
                element.state.checked = true;
            }
        }
        element.attrs = attrs;
    }
}

fn elementAt(element_of: []const ?usize, id: NodeId) ?usize {
    return if (id != dom_none and id < element_of.len) element_of[id] else null;
}

fn sibling(dom: *const Dom, element_of: []const ?usize, start: NodeId, comptime direction: enum { prev_sibling, next_sibling }) ?usize {
    var id = start;
    while (id != dom_none) {
        if (elementAt(element_of, id)) |element| return element;
        id = @field((dom.get(id) orelse return null), @tagName(direction));
    }
    return null;
}
