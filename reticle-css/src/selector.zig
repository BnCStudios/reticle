const std = @import("std");

pub const html_namespace = "http://www.w3.org/1999/xhtml";

/// What the prefixes of a style sheet stand for.
pub const Namespaces = struct {
    /// Of elements without a prefix. Null when all namespaces are meant.
    default: ?[]const u8 = null,
    prefixes: std.StringHashMapUnmanaged([]const u8) = .empty,
};

pub const Combinator = enum {
    descendant,
    child,
    adjacent_sibling,
    general_sibling,
};

pub const AttrOp = enum {
    exists,
    eq,
    includes,
    dash_match,
    prefix,
    suffix,
    substring,
};

pub const AttrMatcher = struct {
    name: []const u8,
    /// Empty for none, null for any.
    namespace: ?[]const u8 = "",
    op: AttrOp = .exists,
    value: []const u8 = "",
    letter_case: LetterCase = .of_name,

    pub const LetterCase = enum {
        /// It counts, unless HTML says that it does not for this attribute.
        of_name,
        exact,
        ignored,
    };
};

pub const NthExpr = struct {
    a: i32,
    b: i32,

    pub fn matches(self: NthExpr, index_1based: usize) bool {
        if (index_1based == 0) return false;
        const idx: i64 = std.math.cast(i64, index_1based) orelse return false;
        const a64: i64 = self.a;
        const b64: i64 = self.b;
        if (a64 == 0) return idx == b64;
        const diff = idx - b64;
        if (@rem(diff, a64) != 0) return false;
        const n = @divExact(diff, a64);
        return n >= 0;
    }
};

pub const NthOfSelector = struct {
    expr: NthExpr,
    selectors: []const ComplexSelector,
};

pub const RelativeSelector = struct {
    leading_combinator: Combinator = .descendant,
    selector: ComplexSelector,

    pub fn specificity(self: RelativeSelector) Specificity {
        return self.selector.specificity();
    }
};

pub const Specificity = struct {
    a: u32 = 0,
    b: u32 = 0,
    c: u32 = 0,

    pub fn add(self: Specificity, other: Specificity) Specificity {
        return .{
            .a = self.a +| other.a,
            .b = self.b +| other.b,
            .c = self.c +| other.c,
        };
    }

    pub fn order(self: Specificity, other: Specificity) std.math.Order {
        if (self.a != other.a) return std.math.order(self.a, other.a);
        if (self.b != other.b) return std.math.order(self.b, other.b);
        return std.math.order(self.c, other.c);
    }

    pub fn eql(self: Specificity, other: Specificity) bool {
        return self.a == other.a and self.b == other.b and self.c == other.c;
    }
};

pub const PseudoClass = union(enum) {
    root,
    scope,
    first_child,
    last_child,
    only_child,
    first_of_type,
    last_of_type,
    only_of_type,
    nth_child: NthExpr,
    nth_last_child: NthExpr,
    nth_of_type: NthExpr,
    nth_last_of_type: NthExpr,
    nth_child_of: NthOfSelector,
    nth_last_child_of: NthOfSelector,
    not_selector: []const ComplexSelector,
    is_selector: []const ComplexSelector,
    where_selector: []const ComplexSelector,
    has_selector: []const RelativeSelector,
    hover,
    focus,
    enabled,
    disabled,
    checked,
    /// Null for a name that is no direction.
    dir: ?Direction,
};

/// The pseudo-classes that only selectors in style sheets have.
pub const SheetPseudo = union(enum) {
    focus_within,
    link,
    required,
    optional,
    read_only,
    read_write,
    placeholder_shown,
    indeterminate,
    open,
    /// Nothing tells which custom elements have a definition, so all have one.
    defined,
    /// Of a state that no element gets here, such as `:visited`.
    never,
    /// The language of the element is in one of these ranges.
    lang: []const []const u8,
    /// The host of the shadow tree that the style sheet is in, if it matches the argument.
    host: ?*const ComplexSelector,
};

pub const Direction = enum { ltr, rtl };

/// A box that an element has besides its own, with a style of its own.
pub const PseudoElement = enum { before, after };

pub const CompoundSelector = struct {
    tag: ?[]const u8 = null,
    /// Empty for none, null for any.
    namespace: ?[]const u8 = null,
    universal: bool = false,
    ids: []const []const u8 = &.{},
    classes: []const []const u8 = &.{},
    attrs: []const AttrMatcher = &.{},
    pseudos: []const PseudoClass = &.{},
    sheet_pseudos: []const SheetPseudo = &.{},
    /// Only in the last part of a selector.
    pseudo_element: ?PseudoElement = null,

    pub fn specificity(self: CompoundSelector) Specificity {
        var s = Specificity{
            .a = @intCast(self.ids.len),
            .b = @intCast(self.classes.len + self.attrs.len),
            .c = @as(u32, @intFromBool(self.tag != null)) + @intFromBool(self.pseudo_element != null),
        };
        for (self.pseudos) |p| {
            switch (p) {
                .not_selector, .is_selector => |args| {
                    var best = Specificity{};
                    for (args) |arg| {
                        const cs = arg.specificity();
                        if (cs.order(best) == .gt) best = cs;
                    }
                    s = s.add(best);
                },
                .has_selector => |args| {
                    var best = Specificity{};
                    for (args) |arg| {
                        const cs = arg.specificity();
                        if (cs.order(best) == .gt) best = cs;
                    }
                    s = s.add(best);
                },
                .nth_child_of, .nth_last_child_of => |nth_of| {
                    s.b +|= 1;
                    var best = Specificity{};
                    for (nth_of.selectors) |arg| {
                        const cs = arg.specificity();
                        if (cs.order(best) == .gt) best = cs;
                    }
                    s = s.add(best);
                },
                .where_selector => {},
                else => s.b +|= 1,
            }
        }
        for (self.sheet_pseudos) |p| {
            s.b +|= 1;
            if (p == .host) if (p.host) |arg| {
                s = s.add(arg.specificity());
            };
        }
        return s;
    }

    /// Whether it can match the host of a shadow tree from inside, where the host has no name,
    /// attribute or state of its own.
    pub fn isHost(self: CompoundSelector) bool {
        if (self.tag != null or self.universal or self.ids.len + self.classes.len + self.attrs.len + self.pseudos.len > 0) return false;
        for (self.sheet_pseudos) |p| if (p != .host) return false;
        return self.sheet_pseudos.len > 0;
    }
};

pub const SelectorPart = struct {
    compound: CompoundSelector,
    combinator_after: ?Combinator = null,
};

pub const ComplexSelector = struct {
    parts: []const SelectorPart,

    pub fn pseudoElement(self: ComplexSelector) ?PseudoElement {
        return if (self.parts.len == 0) null else self.parts[self.parts.len - 1].compound.pseudo_element;
    }

    pub fn specificity(self: ComplexSelector) Specificity {
        var total = Specificity{};
        for (self.parts) |part| {
            total = total.add(part.compound.specificity());
        }
        return total;
    }
};

pub const NameKind = enum(u64) { tag = 1, id = 2, class = 3 };

/// Names that differ only in letter case have the same key.
pub fn nameKey(kind: NameKind, name: []const u8) u64 {
    var hash: u64 = @backingInt(kind);
    for (name) |c| hash = (hash ^ std.ascii.toLower(c)) *% 0x100000001b3;
    return hash;
}

/// The names of all ancestors of an element, as bits. It may hold more than those, but not less.
pub const AncestorFilter = struct {
    bits: [4]u64 = @splat(0),

    fn add(self: *AncestorFilter, kind: NameKind, name: []const u8) void {
        const at: u8 = @truncate(nameKey(kind, name) >> 40);
        self.bits[at >> 6] |= @as(u64, 1) << @truncate(at);
    }

    pub fn contains(self: *const AncestorFilter, needed: *const AncestorFilter) bool {
        for (self.bits, needed.bits) |have, want| if (want & ~have != 0) return false;
        return true;
    }

    /// The filter of the children of an element that has the filter `self`.
    pub fn below(self: AncestorFilter, element: Element) AncestorFilter {
        var out = self;
        out.add(.tag, element.tag);
        if (element.id) |id| out.add(.id, id);
        for (element.classes) |class| out.add(.class, class);
        return out;
    }

    /// What the ancestors of every element that `selector` matches have.
    pub fn neededBy(selector: ComplexSelector) AncestorFilter {
        var out: AncestorFilter = .{};
        for (selector.parts) |part| switch (part.combinator_after orelse break) {
            .child, .descendant => {
                if (part.compound.tag) |tag| out.add(.tag, tag);
                for (part.compound.ids) |id| out.add(.id, id);
                for (part.compound.classes) |class| out.add(.class, class);
            },
            .adjacent_sibling, .general_sibling => {},
        };
        return out;
    }
};

pub const Attribute = struct {
    /// Without a prefix.
    name: []const u8,
    namespace: []const u8 = "",
    value: []const u8,
};

/// Whether people can use a control. Other elements are neither enabled nor disabled.
pub const Ability = enum {
    none,
    enabled,
    disabled,

    /// Shared by all controls described in one style pass or query.
    pub const Legends = struct {
        arena: std.mem.Allocator,
        first: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    };

    /// A single live DOM lookup needs no persistent state.
    pub fn of(tree: anytype, id: u32) Ability {
        return inPass(tree, id, null) catch unreachable;
    }

    pub fn inPass(tree: anytype, id: u32, legends: ?*Legends) error{OutOfMemory}!Ability {
        const tag = tree.tagOf(id);
        if (tag.len < 5 or tag.len > 8) return .none;
        const Kind = enum { button, input, select, textarea, fieldset, option, optgroup };
        const kind = std.meta.stringToEnum(Kind, tag) orelse return .none;
        if (tree.marked(id)) return .disabled;
        switch (kind) {
            .optgroup => return .enabled,
            .option => {
                // Options can be wrapped inside a group. Stop at the nearest
                // group or an element that cuts off inheritance from it.
                const Boundary = enum { optgroup, select, hr, datalist, option };
                var parent = tree.parent(id);
                while (parent) |above| : (parent = tree.parent(above)) {
                    const boundary = std.meta.stringToEnum(Boundary, tree.tagOf(above)) orelse continue;
                    return if (boundary == .optgroup and tree.marked(above)) .disabled else .enabled;
                }
                return .enabled;
            },
            .button, .input, .select, .textarea, .fieldset => {},
        }
        var below = id;
        while (tree.parent(below)) |above| : (below = above) {
            if (!std.mem.eql(u8, tree.tagOf(above), "fieldset") or !tree.marked(above)) continue;
            if (!std.mem.eql(u8, tree.tagOf(below), "legend")) return .disabled;
            const first = if (legends) |cache| known: {
                const entry = try cache.first.getOrPut(cache.arena, above);
                if (!entry.found_existing) entry.value_ptr.* = firstLegend(tree, above, below);
                break :known entry.value_ptr.*;
            } else firstLegend(tree, above, below);
            if (first != below) return .disabled;
        }
        return .enabled;
    }

    fn firstLegend(tree: anytype, fieldset: u32, legend: u32) u32 {
        var child = tree.first(fieldset);
        while (child) |one| : (child = tree.next(one)) {
            if (one == legend or std.mem.eql(u8, tree.tagOf(one), "legend")) return one;
        }
        return legend;
    }
};

pub const ElementState = struct {
    hover: bool = false,
    focus: bool = false,
    /// Whether it or something in it has the focus.
    focus_within: bool = false,
    ability: Ability = .none,
    checked: bool = false,
};

pub const Element = struct {
    /// Counts steps in the unnumbered sibling fallback in selector tests.
    pub threadlocal var predecessor_visits: usize = 0;

    tag: []const u8,
    id: ?[]const u8 = null,
    classes: []const []const u8 = &.{},
    attrs: []const Attribute = &.{},
    state: ElementState = .{},
    /// Null for that of the parent.
    direction: ?Direction = null,
    /// Empty for none.
    namespace: []const u8 = html_namespace,
    /// Whether letter case counts in its names, as it does in XML documents.
    has_exact_names: bool = false,
    /// Set for the root element of a document that is not `html`.
    is_document_element: bool = false,
    parent: ?usize = null,
    /// The host of the shadow tree that the element is at the top of. It has no parent then.
    shadow_host: ?usize = null,
    prev_sibling: ?usize = null,
    next_sibling: ?usize = null,
    /// The place among the siblings from 1, from the front and from the back. Zero when nobody
    /// called `numberSiblings`, and matching then counts.
    position: usize = 0,
    position_from_end: usize = 0,
    type_position: usize = 0,
    type_from_end: usize = 0,
    siblings: ?*SiblingGroup = null,

    pub fn isHtml(self: Element) bool {
        return std.mem.eql(u8, self.namespace, html_namespace);
    }

    /// Whether `a`, a name in it, is the name `b` of a selector or of another element beside it.
    pub fn namesMatch(self: Element, a: []const u8, b: []const u8) bool {
        return if (self.has_exact_names) std.mem.eql(u8, a, b) else std.ascii.eqlIgnoreCase(a, b);
    }
};

/// One immutable sibling list during a style pass or DOM query. Filtered
/// positions are filled on demand, once for a selector list and its scope.
pub const SiblingGroup = struct {
    arena: std.mem.Allocator,
    first: usize,
    filtered: ?*Ranks = null,
    work_left: u32,

    pub const Ranks = struct {
        selectors: []const ComplexSelector,
        scope: ?usize,
        positions: []u32,
        total: u32,
        next: ?*Ranks,
    };
};

const TypeKey = struct {
    tag: []const u8,
    namespace: []const u8,
    exact: bool,

    fn of(element: Element) TypeKey {
        return .{ .tag = element.tag, .namespace = element.namespace, .exact = element.has_exact_names };
    }
};

const TypeContext = struct {
    pub fn hash(_: TypeContext, key: TypeKey) u64 {
        const tag = if (key.exact) std.hash_map.hashString(key.tag) else nameKey(.tag, key.tag);
        return tag ^ std.hash_map.hashString(key.namespace);
    }

    pub fn eql(_: TypeContext, a: TypeKey, b: TypeKey) bool {
        if (a.exact != b.exact or !std.mem.eql(u8, a.namespace, b.namespace)) return false;
        return if (a.exact) std.mem.eql(u8, a.tag, b.tag) else std.ascii.eqlIgnoreCase(a.tag, b.tag);
    }
};

/// Says of each element what follows from those around it: its places among its siblings and whether
/// the focus is in it. The arena lives as long as the snapshot and the selectors matched against it.
pub fn numberSiblings(arena: std.mem.Allocator, elements: []Element) !void {
    for (elements, 0..) |element, i| {
        if (!element.state.focus) continue;
        var cur: ?usize = i;
        while (cur) |at| : (cur = elements[at].parent orelse elements[at].shadow_host) {
            if (at >= elements.len or elements[at].state.focus_within) break;
            elements[at].state.focus_within = true;
        }
    }
    const Count = struct { first: usize, total: usize };

    var counts: std.HashMapUnmanaged(TypeKey, Count, TypeContext, 80) = .empty;
    for (elements, 0..) |first, start| {
        if (first.prev_sibling != null) continue;
        var last = start;
        var position: usize = 0;
        while (true) {
            const element = &elements[last];
            position += 1;
            element.position = position;
            const entry = try counts.getOrPut(arena, .of(element.*));
            const count = entry.value_ptr;
            // Reuse the table without clearing its full capacity between lists.
            if (!entry.found_existing or count.first != start) count.* = .{ .first = start, .total = 0 };
            count.total += 1;
            element.type_position = count.total;
            const next = element.next_sibling orelse break;
            if (position >= elements.len or next >= elements.len) break;
            last = next;
        }
        const group = if (position >= 32) make: {
            const g = try arena.create(SiblingGroup);
            g.* = .{ .arena = arena, .first = start, .work_left = std.math.lossyCast(u32, position) *| 128 };
            break :make g;
        } else null;
        for (1..position + 1) |from_end| {
            const element = &elements[last];
            element.siblings = group;
            element.position_from_end = from_end;
            element.type_from_end = counts.get(.of(element.*)).?.total + 1 - element.type_position;
            last = element.prev_sibling orelse break;
        }
    }
}

pub const SelectorError = error{
    InvalidSelector,
    /// The style sheet declares no such prefix.
    UnknownPrefix,
    NestingLimitExceeded,
    OutOfMemory,
};
