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
    case_insensitive: bool = false,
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
        return s;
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

    /// HTML "actually disabled", for both the live DOM and the tree being styled.
    /// Only a legend needs to know which legend comes first.
    pub fn of(tree: anytype, id: u32) Ability {
        const tag = tree.tagOf(id);
        if (tag.len < 5 or tag.len > 8) return .none;
        const Kind = enum { button, input, select, textarea, fieldset, option, optgroup };
        const kind = std.meta.stringToEnum(Kind, tag) orelse return .none;
        if (tree.marked(id)) return .disabled;
        switch (kind) {
            .optgroup => return .enabled,
            .option => {
                const group = tree.parent(id) orelse return .enabled;
                return if (std.mem.eql(u8, tree.tagOf(group), "optgroup") and tree.marked(group)) .disabled else .enabled;
            },
            .button, .input, .select, .textarea, .fieldset => {},
        }
        var below = id;
        while (tree.parent(below)) |above| : (below = above) {
            if (!std.mem.eql(u8, tree.tagOf(above), "fieldset") or !tree.marked(above)) continue;
            if (!std.mem.eql(u8, tree.tagOf(below), "legend")) return .disabled;
            var child = tree.first(above);
            while (child) |one| : (child = tree.next(one)) {
                if (one == below) break;
                if (std.mem.eql(u8, tree.tagOf(one), "legend")) return .disabled;
            }
        }
        return .enabled;
    }
};

pub const ElementState = struct {
    hover: bool = false,
    focus: bool = false,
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
    prev_sibling: ?usize = null,
    next_sibling: ?usize = null,
    /// The place among the siblings from 1, from the front and from the back. Zero when nobody
    /// called `numberSiblings`, and matching then counts.
    position: usize = 0,
    position_from_end: usize = 0,

    pub fn isHtml(self: Element) bool {
        return std.mem.eql(u8, self.namespace, html_namespace);
    }

    /// Whether `a`, a name in it, is the name `b` of a selector or of another element beside it.
    pub fn namesMatch(self: Element, a: []const u8, b: []const u8) bool {
        return if (self.has_exact_names) std.mem.eql(u8, a, b) else std.ascii.eqlIgnoreCase(a, b);
    }
};

pub fn numberSiblings(elements: []Element) void {
    for (elements, 0..) |first, start| {
        if (first.prev_sibling != null) continue;
        var last = start;
        var position: usize = 1;
        elements[start].position = 1;
        while (elements[last].next_sibling) |next| {
            if (position >= elements.len) break;
            position += 1;
            last = next;
            elements[last].position = position;
        }
        for (1..position + 1) |from_end| {
            elements[last].position_from_end = from_end;
            last = elements[last].prev_sibling orelse break;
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
