const std = @import("std");
const css_mod = @import("css");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const render_mod = @import("render");
const inline_style = @import("bridge/inline_style.zig");
const style_sheets = @import("bridge/style_sheets.zig");
const computed_style = @import("computed_style.zig");
const sheet_imports = @import("engine/sheet_imports.zig");
const sheet_urls = @import("engine/sheet_urls.zig");

const Allocator = std.mem.Allocator;
const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const dom_none = dom_runtime_mod.none;
const nextInTree = @import("bridge/node_lists.zig").nextInTree;
const Cascade = css_mod.cascade.Cascade;
const Sheet = css_mod.StyleCache.Sheet;

/// What the styles of a document depend on.
pub const Input = struct {
    dom: *const Dom,
    decisions: ?*const computed_style.StyleDecisions = null,
    external_stylesheets: []const []const u8 = &.{},
    /// What the document and its shadow roots have adopted.
    adopted: ?*const style_sheets.AdoptedTable = null,
    imports: ?*const sheet_imports.Table = null,
    /// What some addresses in the sheets of `cache` are relative to.
    bases: *sheet_urls.Bases,
    media: css_mod.MediaContext,
    limits: css_mod.Limits = .{},
    /// Pays for the work if script waits for it.
    vm: ?*js_mod.vm.Vm = null,
};

/// The style sheets that count for the elements of a tree, in their order.
pub const Sheets = struct {
    items: std.ArrayList(*Sheet) = .empty,

    /// `scope` is a shadow root or the root of the document.
    pub fn of(cache: *css_mod.StyleCache, a: Allocator, input: Input, scope: NodeId) !Sheets {
        var self: Sheets = .{};
        errdefer self.release(cache, a);
        var total: usize = 0;
        // These are of the document, so no shadow tree sees them.
        if (scope == input.dom.root) for (input.external_stylesheets) |text| try self.add(cache, a, try cache.acquireNext(text, input.limits, &total));
        var arena: std.heap.ArenaAllocator = .init(a);
        defer arena.deinit();
        for (try elementsWithSheets(arena.allocator(), input, scope)) |id| {
            if (input.imports) |table| for (table.partsOf(input.dom, id)) |*part| {
                const applies = for (part.media) |media| {
                    if (!try computed_style.evalMatchMedia(arena.allocator(), media, input.media)) break false;
                } else true;
                if (!applies) continue;
                const known = cache.acquireNamed(part.name, input.limits, &total);
                try self.add(cache, a, known orelse new: {
                    const made = try sheet_urls.absolute(arena.allocator(), part.text, part.base, input.bases, input.limits);
                    break :new try acquire(cache, part.name, made, part.layers, input.limits, &total);
                });
            };
            const version = input.dom.sheetVersion(id);
            const name: css_mod.StyleCache.Name = .{ .owner = id, .version = @as(u64, version[0]) << 32 | version[1] };
            const known = cache.acquireNamed(name, input.limits, &total);
            try self.add(cache, a, known orelse new: {
                const text = (try input.dom.sheetText(arena.allocator(), id)).?;
                if (text.len == 0) continue;
                // The addresses of any other sheet are relative to the document, whose base can change.
                const linked = if (input.dom.get(id).?.sheet) |sheet| sheet.linked else null;
                const base = if (linked) |file| file.address else "";
                const made = try sheet_urls.absolute(arena.allocator(), text, base, input.bases, input.limits);
                break :new try acquire(cache, name, made, null, input.limits, &total);
            });
        }
        if (input.adopted) |table| if (table.get(scope)) |tree| for (tree.texts) |own| {
            const known = cache.acquireNamed(own.name, input.limits, &total);
            try self.add(cache, a, known orelse try acquire(cache, own.name, .{ .text = own.text, .limits = input.limits }, null, input.limits, &total));
        };
        return self;
    }

    fn acquire(cache: *css_mod.StyleCache, name: css_mod.StyleCache.Name, made: sheet_urls.Made, layers: ?[]const u8, limits: css_mod.Limits, total: *usize) !?*Sheet {
        const sheet = try cache.acquireImport(made.text, layers, made.limits, total) orelse return null;
        errdefer cache.release(sheet);
        try cache.giveName(name, limits, sheet);
        return sheet;
    }

    fn add(self: *Sheets, cache: *css_mod.StyleCache, a: Allocator, given: ?*Sheet) !void {
        const sheet = given orelse return;
        errdefer cache.release(sheet);
        try self.items.append(a, sheet);
    }

    pub fn release(self: *Sheets, cache: *css_mod.StyleCache, a: Allocator) void {
        for (self.items.items) |sheet| cache.release(sheet);
        self.items.deinit(a);
        self.* = undefined;
    }
};

/// The style sheets of the shadow trees in the document, by their hosts.
pub const ShadowSheets = struct {
    by_host: std.AutoHashMapUnmanaged(NodeId, []const *Sheet) = .empty,
    held: std.ArrayList(Sheets) = .empty,

    pub fn of(cache: *css_mod.StyleCache, a: Allocator, input: Input) !ShadowSheets {
        var self: ShadowSheets = .{};
        errdefer self.release(cache, a);
        var nodes = input.dom.nodes.iterator();
        while (nodes.next()) |entry| {
            const root = input.dom.internalShadowRoot(entry.id) orelse continue;
            if (!input.dom.isConnected(entry.id)) continue;
            try self.held.ensureUnusedCapacity(a, 1);
            try self.by_host.ensureUnusedCapacity(a, 1);
            const sheets: Sheets = try .of(cache, a, input, root);
            self.held.appendAssumeCapacity(sheets);
            self.by_host.putAssumeCapacity(entry.id, sheets.items.items);
        }
        return self;
    }

    pub fn release(self: *ShadowSheets, cache: *css_mod.StyleCache, a: Allocator) void {
        for (self.held.items) |*sheets| sheets.release(cache, a);
        self.held.deinit(a);
        self.by_host.deinit(a);
        self.* = undefined;
    }
};

fn elementsWithSheets(a: Allocator, input: Input, scope: NodeId) ![]const NodeId {
    var out: std.ArrayList(NodeId) = .empty;
    const dom = input.dom;
    // Of the sheets with a title those of one title apply: the first that no `rel=alternate` has.
    var chosen: ?[]const u8 = null;
    var cur = if (dom.get(scope)) |root| root.first_child else dom_none;
    while (cur != dom_none) : (cur = nextInTree(dom, scope, cur)) {
        if (!computed_style.sheetApplies(dom, input.decisions, cur) or dom.isSheetDisabled(cur)) continue;
        const title = if (scope == dom.root) dom.sheetTitle(cur) else "";
        if (title.len > 0) {
            if (chosen == null and !dom.isAlternateSheet(cur)) chosen = title;
            if (!std.mem.eql(u8, title, chosen orelse continue)) continue;
        } else if (scope == dom.root and dom.isAlternateSheet(cur)) continue;
        const media = dom.sheetMedia(cur);
        if (input.vm) |vm| if (vm.isRunning()) vm.noteElements(inline_style.parseCost(media));
        if (media.len > 0 and !try computed_style.evalMatchMedia(a, media, input.media)) continue;
        try out.append(a, cur);
    }
    return out.items;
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
        sheets: []const *Sheet,
        used: bool = true,
    };

    /// What was computed for one state of the document.
    const Current = struct {
        arena: std.heap.ArenaAllocator,
        generation: u64,
        media: css_mod.MediaContext,
        external_stylesheets: []const []const u8,
        elements: []css_mod.Element = &.{},
        element_of: ?dom_runtime_mod.NodeTable.PerNode(?usize) = null,
        node_of: []NodeId = &.{},
        /// By shadow root, or by the root of the document.
        cascades: std.AutoHashMapUnmanaged(NodeId, *Cascade) = .empty,
        matches: std.ArrayList(css_mod.cascade.Match) = .empty,
        /// What the shadow tree of the element says about it.
        host_matches: std.ArrayList(css_mod.cascade.Match) = .empty,
        hints: std.ArrayList(u8) = .empty,
        styles: std.AutoHashMapUnmanaged(usize, Entry) = .empty,
        pseudo: ?struct { element: usize, which: css_mod.PseudoElement, style: css_mod.ComputedStyle } = null,
    };

    const Entry = struct {
        style: css_mod.ComputedStyle,
        /// The element that it inherits from.
        around: ?usize,
        /// The names of its ancestors in its own tree.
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
        if (now.pseudo) |*pseudo| pseudo.style.deinit();
        now.matches.deinit(self.allocator);
        now.host_matches.deinit(self.allocator);
        now.hints.deinit(self.allocator);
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

        // The elements around it without a style yet, from the element upwards.
        var missing: std.ArrayList(struct { element: usize, around: ?usize }) = .empty;
        defer missing.deinit(self.allocator);
        var cursor: ?usize = element;
        while (cursor) |i| {
            if (now.styles.contains(i) or missing.items.len > input.dom.limits.max_depth) break;
            cursor = try elementAround(now, i, input);
            try missing.append(self.allocator, .{ .element = i, .around = cursor });
        }
        while (missing.pop()) |one| try self.compute(one.element, one.around, input);
        return &now.styles.getPtr(element).?.style;
    }

    /// The style of a pseudo-element, whether it has a box or not. It is valid until the next call.
    pub fn pseudoStyleOf(self: *StyleResolver, node: NodeId, which: css_mod.PseudoElement, input: Input) !*const css_mod.ComputedStyle {
        _ = try self.styleOf(node, input);
        const now = &self.current.?;
        const element = elementAt(now.element_of, node).?;
        if (now.pseudo) |*known| if (known.element == element and known.which == which) return &known.style;
        errdefer self.forget();

        var containers: std.ArrayList(css_mod.ContainerContext) = .empty;
        defer containers.deinit(self.allocator);
        try self.addContainers(&containers, element);
        const cascade = try self.cascadeFor(node, input);
        const owner = now.styles.getPtr(element).?;
        try cascade.match(self.allocator, &now.matches, now.elements, element, which, &owner.ancestors, containers.items);
        const host = try self.hostRules(element, which, containers.items, input);
        const style = try css_mod.cascade.computeStyle(self.allocator, cascade, now.matches.items, .{ .host = host }, &owner.style, .ordinary);
        if (now.pseudo) |*old| old.style.deinit();
        now.pseudo = .{ .element = element, .which = which, .style = style };
        return &now.pseudo.?.style;
    }

    /// The containers from the element `start` upwards, nearest first.
    fn addContainers(self: *StyleResolver, out: *std.ArrayList(css_mod.ContainerContext), start: ?usize) !void {
        const now = &self.current.?;
        var cursor = start;
        while (cursor) |i| {
            if (out.items.len >= computed_style.max_container_ancestors) break;
            const entry = now.styles.getPtr(i) orelse break;
            cursor = entry.around;
            if (entry.container) |c| try out.append(self.allocator, c);
        }
    }

    /// Hands over a style that `styleOf` returned.
    pub fn take(self: *StyleResolver, node: NodeId) css_mod.ComputedStyle {
        const now = &self.current.?;
        return now.styles.fetchRemove(now.element_of.?.ptr(node).*.?).?.value.style;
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

    /// The element that `element` is in when the document is shown (CSS Scoping, the flat tree): what is at the
    /// top of a shadow tree is in its host, and what a host has beside its shadow tree is in a slot.
    fn elementAround(now: *const Current, element: usize, input: Input) !?usize {
        const e = &now.elements[element];
        const parent = e.parent orelse return e.shadow_host;
        if (input.dom.internalShadowRoot(now.node_of[parent]) == null) return parent;
        // The slot is looked for in the whole shadow tree.
        if (input.vm) |vm| try vm.chargeElements(1 + input.dom.nodes.count / 8);
        const slot = dom_runtime_mod.shadow.assignedSlot(input.dom, now.node_of[element], false) orelse return parent;
        return elementAt(now.element_of, slot) orelse parent;
    }

    /// The rules for an element that its own shadow tree has.
    fn hostRules(self: *StyleResolver, element: usize, which: ?css_mod.PseudoElement, containers: []const css_mod.ContainerContext, input: Input) !?css_mod.cascade.HostRules {
        const now = &self.current.?;
        const scope = input.dom.internalShadowRoot(now.node_of[element]) orelse return null;
        const cascade = try self.cascadeOf(scope, input);
        try cascade.matchHost(self.allocator, &now.host_matches, now.elements, element, which, containers);
        return .{ .cascade = cascade, .matches = now.host_matches.items };
    }

    fn compute(self: *StyleResolver, element: usize, around: ?usize, input: Input) !void {
        const now = &self.current.?;
        const node = now.node_of[element];
        const parent: ?*Entry = if (around) |p| now.styles.getPtr(p) else null;

        var containers: std.ArrayList(css_mod.ContainerContext) = .empty;
        defer containers.deinit(self.allocator);
        try self.addContainers(&containers, around);

        const cascade = try self.cascadeFor(node, input);
        // The host of a slot around the element has a style already.
        const in_tree = now.elements[element].parent;
        const ancestors: css_mod.AncestorFilter = if (in_tree) |p| (if (now.styles.getPtr(p)) |entry| entry.ancestors.below(now.elements[p]) else .{}) else .{};
        try cascade.match(self.allocator, &now.matches, now.elements, element, null, &ancestors, containers.items);
        now.hints.clearRetainingCapacity();
        try css_mod.attribute_hints.write(self.allocator, &now.hints, now.elements, element);
        var style = try css_mod.cascade.computeStyle(
            self.allocator,
            cascade,
            now.matches.items,
            .{ .text = input.dom.styleText(node), .hints = now.hints.items, .host = try self.hostRules(element, null, containers.items, input) },
            if (parent) |p| &p.style else null,
            .of(now.elements, element),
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
            .around = around,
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

    fn uaSheet(self: *StyleResolver) !*Sheet {
        const name: css_mod.StyleCache.Name = .{ .owner = std.math.maxInt(u64), .version = 0 };
        var total: usize = 0;
        if (self.cache.acquireNamed(name, .{}, &total)) |sheet| return sheet;
        // The limits are for the style sheets of pages.
        const sheet = try self.cache.acquire(render_mod.ua_stylesheet, .{});
        errdefer self.cache.release(sheet);
        try self.cache.giveName(name, .{}, sheet);
        return sheet;
    }

    /// The rules that apply to an element: those of its shadow tree or of the document.
    fn cascadeFor(self: *StyleResolver, node: NodeId, input: Input) !*const Cascade {
        return self.cascadeOf(computed_style.enclosingShadowRoot(input.dom, node) orelse input.dom.root, input);
    }

    /// The rules in a shadow tree or in the document.
    fn cascadeOf(self: *StyleResolver, scope: NodeId, input: Input) !*const Cascade {
        const now = &self.current.?;
        if (now.cascades.get(scope)) |cascade| return cascade;

        const a = now.arena.allocator();
        var found: Sheets = try .of(&self.cache, self.allocator, input, scope);
        var is_kept = false;
        defer if (!is_kept) found.release(&self.cache, self.allocator);
        const sheets = &found.items;
        try sheets.ensureUnusedCapacity(self.allocator, 1);
        sheets.insertAssumeCapacity(0, try self.uaSheet());

        try now.cascades.ensureUnusedCapacity(a, 1);
        for (self.rules.items) |rules| {
            if (!std.mem.eql(*Sheet, rules.sheets, sheets.items) or
                !std.meta.eql(rules.cascade.media, input.media) or !std.meta.eql(rules.cascade.limits, input.limits)) continue;
            rules.used = true;
            now.cascades.putAssumeCapacity(scope, &rules.cascade);
            return &rules.cascade;
        }

        const sources = try a.alloc(css_mod.cascade.StyleSheetSource, sheets.items.len);
        for (sources, sheets.items, 0..) |*source, sheet, i| {
            source.* = .{ .sheet = &sheet.sheet, .origin = if (i == 0) .user_agent else .author };
        }
        try self.rules.ensureUnusedCapacity(self.allocator, 1);
        const kept = try self.allocator.dupe(*Sheet, sheets.items);
        errdefer self.allocator.free(kept);
        const rules = try self.allocator.create(Rules);
        errdefer self.allocator.destroy(rules);
        rules.* = .{ .cascade = try .init(self.allocator, sources, input.media, input.limits), .sheets = kept };
        // `rules` now holds the uses.
        is_kept = true;
        sheets.deinit(self.allocator);
        self.rules.appendAssumeCapacity(rules);
        now.cascades.putAssumeCapacity(scope, &rules.cascade);
        return &rules.cascade;
    }
};

/// The document for `text_direction.of`.
const DirectionView = struct {
    dom: *const Dom,

    pub fn get(self: DirectionView, id: NodeId) ?*const dom_runtime_mod.Node {
        return self.dom.get(id);
    }

    pub fn tagOf(self: DirectionView, id: NodeId) []const u8 {
        const n = self.dom.get(id) orelse return "";
        return if (n.kind == .element and dom_runtime_mod.names.isHtml(n)) n.tag else "";
    }

    pub fn attribute(self: DirectionView, id: NodeId, name: []const u8) ?[]const u8 {
        return self.dom.getAttribute(id, name);
    }

    pub fn ownValue(self: DirectionView, id: NodeId) ?[]const u8 {
        return self.dom.get(id).?.form_state.value;
    }
};

/// The elements of the document as selectors see them.
fn collectElements(now: anytype, dom: *const Dom) !void {
    const a = now.arena.allocator();
    const element_of = try dom.nodes.perNode(?usize, a, null);
    now.element_of = element_of;
    var node_of: std.ArrayList(NodeId) = .empty;
    var nodes = dom.nodes.iterator();
    while (nodes.next()) |entry| {
        if (entry.node.kind != .element) continue;
        element_of.ptr(entry.id).* = node_of.items.len;
        try node_of.append(a, entry.id);
    }
    now.node_of = node_of.items;
    now.elements = try a.alloc(css_mod.Element, now.node_of.len);
    var legends: css_mod.Ability.Legends = .{ .arena = a };

    for (now.node_of, now.elements) |id, *element| {
        const n = dom.get(id).?;
        element.* = .{
            .tag = n.tag,
            .namespace = dom_runtime_mod.names.namespaceOf(n) orelse "",
            .has_exact_names = n.in_xml,
            .is_document_element = dom.isDocument(n.parent),
            .state = .{ .hover = n.hover, .focus = n.focus, .ability = try dom_runtime_mod.forms.abilityInPass(dom, id, &legends) },
            .parent = elementAt(now.element_of, n.parent),
            .shadow_host = if (dom.get(n.parent)) |p| (if (p.isShadowRoot()) elementAt(now.element_of, p.shadow_host) else null) else null,
            .prev_sibling = sibling(dom, now.element_of, n.prev_sibling, .prev_sibling),
            .next_sibling = sibling(dom, now.element_of, n.next_sibling, .next_sibling),
        };
        const attrs = try a.alloc(css_mod.Attribute, n.attrs.items.len);
        for (n.attrs.items, attrs) |from, *to| {
            to.* = .{ .name = from.localName(), .namespace = from.uri() orelse "", .value = from.value };
            if (to.namespace.len > 0) continue;
            if (std.mem.eql(u8, to.name, "id")) {
                element.id = from.value;
            } else if (std.mem.eql(u8, to.name, "class")) {
                var classes: std.ArrayList([]const u8) = .empty;
                var words = std.mem.tokenizeAny(u8, from.value, " \t\r\n\x0c");
                while (words.next()) |word| try classes.append(a, word);
                element.classes = classes.items;
            } else if (std.mem.eql(u8, to.name, "checked")) {
                element.state.checked = true;
            }
        }
        element.attrs = attrs;
        element.direction = render_mod.text_direction.of(DirectionView{ .dom = dom }, id);
    }
    try css_mod.selector.numberSiblings(a, now.elements);
}

fn elementAt(element_of: ?dom_runtime_mod.NodeTable.PerNode(?usize), id: NodeId) ?usize {
    return (element_of orelse return null).get(id) orelse null;
}

fn sibling(dom: *const Dom, element_of: ?dom_runtime_mod.NodeTable.PerNode(?usize), start: NodeId, comptime direction: enum { prev_sibling, next_sibling }) ?usize {
    var id = start;
    while (id != dom_none) {
        if (elementAt(element_of, id)) |element| return element;
        id = @field((dom.get(id) orelse return null), @tagName(direction));
    }
    return null;
}
