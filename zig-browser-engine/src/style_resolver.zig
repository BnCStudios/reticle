const std = @import("std");
const css_mod = @import("css");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const render_mod = @import("render");
const inline_style = @import("bridge/inline_style.zig");
const style_sheets = @import("bridge/style_sheets.zig");
const computed_style = @import("computed_style.zig");

const Allocator = std.mem.Allocator;
const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const dom_none = dom_runtime_mod.none;
const nextInTree = @import("bridge/node_lists.zig").nextInTree;
const Cascade = css_mod.cascade.Cascade;

/// What the styles of a document depend on.
pub const Input = struct {
    dom: *const Dom,
    decisions: ?*const computed_style.StyleDecisions = null,
    external_stylesheets: []const []const u8 = &.{},
    /// What the document and its shadow roots have adopted.
    adopted: ?*const style_sheets.AdoptedTable = null,
    media: css_mod.MediaContext,
    limits: css_mod.Limits = .{},
    /// Pays for the work if script waits for it.
    vm: ?*js_mod.vm.Vm = null,
};

/// The style sheets that count for the elements of a tree, in their order: `scope` is a shadow root
/// or the root of the document.
pub fn sheetTexts(a: Allocator, input: Input, scope: NodeId) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    try out.appendSlice(a, input.external_stylesheets);
    const dom = input.dom;
    // Of the sheets with a title those of one title apply: the first that no `rel=alternate` has.
    var chosen: ?[]const u8 = null;
    var cur = if (dom.get(scope)) |root| root.first_child else dom_none;
    while (cur != dom_none and out.items.len < computed_style.max_style_sheets) : (cur = nextInTree(dom, scope, cur)) {
        if (!computed_style.sheetApplies(dom, input.decisions, cur) or dom.isSheetDisabled(cur)) continue;
        const title = if (scope == dom.root) dom.getAttribute(cur, "title") orelse "" else "";
        if (title.len > 0) {
            if (chosen == null and !isAlternate(dom, cur)) chosen = title;
            if (!std.mem.eql(u8, title, chosen orelse continue)) continue;
        } else if (scope == dom.root and isAlternate(dom, cur)) continue;
        const media = dom.sheetMedia(cur);
        if (input.vm) |vm| if (vm.isRunning()) vm.noteElements(inline_style.parseCost(media));
        if (media.len > 0 and !try computed_style.evalMatchMedia(a, media, input.media)) continue;
        const text = (try dom.sheetText(a, cur)).?;
        if (text.len > 0) try out.append(a, text);
    }
    if (input.adopted) |table| if (table.get(scope)) |tree| try out.appendSlice(a, tree.texts);
    return out.items[0..@min(out.items.len, computed_style.max_style_sheets)];
}

fn isAlternate(dom: *const Dom, link: NodeId) bool {
    if (!std.mem.eql(u8, dom.get(link).?.tag, "link")) return false;
    var words = std.mem.tokenizeAny(u8, dom.getAttribute(link, "rel") orelse "", " \t\r\n\x0c");
    while (words.next()) |word| if (std.ascii.eqlIgnoreCase(word, "alternate")) return true;
    return false;
}

/// Computes styles of single elements, and keeps what they share until the document changes: the
/// elements as selectors see them and the styles of ancestors. The rules stay until the style
/// sheets change.
pub const StyleResolver = struct {
    allocator: Allocator,
    /// Also has the styles of the page that was laid out last.
    cache: css_mod.StyleCache,
    current: ?Current = null,
    /// The rules that this state of the document or the one before used.
    rules: std.ArrayList(*Rules) = .empty,

    const Rules = struct {
        cascade: Cascade,
        sheets: []const *css_mod.StyleCache.Sheet,
        used: bool = true,
    };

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
        cascades: std.AutoHashMapUnmanaged(NodeId, *Cascade) = .empty,
        matches: std.ArrayList(css_mod.cascade.Match) = .empty,
        styles: std.AutoHashMapUnmanaged(usize, Entry) = .empty,
    };

    const Entry = struct {
        style: css_mod.ComputedStyle,
        ancestors: css_mod.AncestorFilter,
        inline_size: f32,
        container: ?css_mod.ContainerContext,
    };

    pub fn init(allocator: Allocator) StyleResolver {
        return .{ .allocator = allocator, .cache = .init(allocator) };
    }

    pub fn deinit(self: *StyleResolver) void {
        self.forget();
        for (self.rules.items) |rules| self.dropRules(rules);
        self.rules.deinit(self.allocator);
        self.cache.deinit();
        self.* = undefined;
    }

    /// Drops what belongs to the document.
    pub fn forget(self: *StyleResolver) void {
        const now = if (self.current) |*c| c else return;
        var styles = now.styles.valueIterator();
        while (styles.next()) |entry| entry.style.deinit();
        now.styles.deinit(self.allocator);
        now.matches.deinit(self.allocator);
        now.arena.deinit();
        self.current = null;
    }

    /// Whether what is known belongs to the document as it is now.
    pub fn isOf(self: *const StyleResolver, dom: *const Dom) bool {
        return if (self.current) |*c| c.generation == dom.generation else false;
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

    fn dropRules(self: *StyleResolver, rules: *Rules) void {
        rules.cascade.deinit();
        for (rules.sheets) |sheet| self.cache.release(sheet);
        self.allocator.free(rules.sheets);
        self.allocator.destroy(rules);
    }

    fn begin(self: *StyleResolver, input: Input) !void {
        self.forget();
        var i = self.rules.items.len;
        while (i > 0) {
            i -= 1;
            const rules = self.rules.items[i];
            if (rules.used) rules.used = false else self.dropRules(self.rules.swapRemove(i));
        }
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

        const cascade = try self.cascadeFor(node, input);
        const ancestors: css_mod.AncestorFilter = if (parent) |p| p.ancestors.below(now.elements[now.elements[element].parent.?]) else .{};
        try cascade.match(self.allocator, &now.matches, now.elements, element, &ancestors, containers.items);
        var style = try css_mod.cascade.computeStyle(
            self.allocator,
            cascade,
            now.matches.items,
            input.dom.styleText(node),
            if (parent) |p| &p.style else null,
            css_mod.cascade.isRoot(now.elements[element]),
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
            .ancestors = ancestors,
            .inline_size = inline_size,
            .container = if (kind == .normal) null else .{
                .name = if (name.len == 0 or std.ascii.eqlIgnoreCase(name, "none")) null else name,
                .container_type = kind,
                .inline_size = inline_size,
                .block_size = block_size,
            },
        });
    }

    /// The rules that apply to an element: those of its shadow tree or of the document.
    fn cascadeFor(self: *StyleResolver, node: NodeId, input: Input) !*const Cascade {
        const now = &self.current.?;
        const scope = computed_style.enclosingShadowRoot(input.dom, node) orelse input.dom.root;
        if (now.cascades.get(scope)) |cascade| return cascade;

        const a = now.arena.allocator();
        const texts = try sheetTexts(a, input, scope);
        var sheets: std.ArrayList(*css_mod.StyleCache.Sheet) = .empty;
        defer sheets.deinit(self.allocator);
        errdefer for (sheets.items) |sheet| self.cache.release(sheet);
        try sheets.ensureTotalCapacity(self.allocator, texts.len + 1);
        // The limits are for the style sheets of pages.
        sheets.appendAssumeCapacity(try self.cache.acquire(render_mod.ua_stylesheet, .{}));
        for (texts) |text| {
            sheets.appendAssumeCapacity(self.cache.acquire(text, input.limits) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => continue,
            });
        }

        try now.cascades.ensureUnusedCapacity(a, 1);
        for (self.rules.items) |rules| {
            if (!std.mem.eql(*css_mod.StyleCache.Sheet, rules.sheets, sheets.items) or
                !std.meta.eql(rules.cascade.media, input.media) or !std.meta.eql(rules.cascade.limits, input.limits)) continue;
            // `rules` already holds these.
            for (sheets.items) |sheet| self.cache.release(sheet);
            rules.used = true;
            now.cascades.putAssumeCapacity(scope, &rules.cascade);
            return &rules.cascade;
        }

        const sources = try a.alloc(css_mod.cascade.StyleSheetSource, sheets.items.len);
        for (sources, sheets.items, 0..) |*source, sheet, i| {
            source.* = .{ .sheet = &sheet.sheet, .origin = if (i == 0) .user_agent else .author };
        }
        try self.rules.ensureUnusedCapacity(self.allocator, 1);
        const kept = try self.allocator.dupe(*css_mod.StyleCache.Sheet, sheets.items);
        errdefer self.allocator.free(kept);
        const rules = try self.allocator.create(Rules);
        errdefer self.allocator.destroy(rules);
        rules.* = .{ .cascade = try .init(self.allocator, sources, input.media, input.limits), .sheets = kept };
        self.rules.appendAssumeCapacity(rules);
        now.cascades.putAssumeCapacity(scope, &rules.cascade);
        return &rules.cascade;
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
    css_mod.selector.numberSiblings(now.elements);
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
