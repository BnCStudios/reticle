const std = @import("std");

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
    disabled,
    checked,
};

pub const CompoundSelector = struct {
    tag: ?[]const u8 = null,
    universal: bool = false,
    ids: []const []const u8 = &.{},
    classes: []const []const u8 = &.{},
    attrs: []const AttrMatcher = &.{},
    pseudos: []const PseudoClass = &.{},

    pub fn specificity(self: CompoundSelector) Specificity {
        var s = Specificity{
            .a = @intCast(self.ids.len),
            .b = @intCast(self.classes.len + self.attrs.len),
            .c = if (self.tag != null) 1 else 0,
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

    pub fn specificity(self: ComplexSelector) Specificity {
        var total = Specificity{};
        for (self.parts) |part| {
            total = total.add(part.compound.specificity());
        }
        return total;
    }
};

/// One bit for each name in a set. Two sets without a bit in common have no name in common.
pub const Names = struct {
    bits: u64 = 0,

    pub const any: Names = .{ .bits = std.math.maxInt(u64) };

    fn add(self: *Names, seed: u64, name: []const u8) void {
        var hash = seed;
        for (name) |c| hash = (hash ^ std.ascii.toLower(c)) *% 0x100000001b3;
        self.bits |= @as(u64, 1) << @truncate(hash >> 40);
    }

    pub fn meets(self: Names, other: Names) bool {
        return self.bits & other.bits != 0;
    }

    /// The tag, id and classes of an element.
    pub fn ofElement(element: Element) Names {
        var self: Names = .{};
        self.add(1, element.tag);
        if (element.id) |id| self.add(2, id);
        for (element.classes) |class| self.add(3, class);
        return self;
    }

    /// Names of which every element that one of the selectors matches has at least one.
    pub fn ofSubjects(selectors: []const ComplexSelector) Names {
        var self: Names = .{};
        for (selectors) |s| {
            if (s.parts.len == 0) continue;
            const subject = s.parts[s.parts.len - 1].compound;
            if (subject.ids.len > 0) {
                self.add(2, subject.ids[0]);
            } else if (subject.classes.len > 0) {
                self.add(3, subject.classes[0]);
            } else if (subject.tag) |tag| {
                self.add(1, tag);
            } else return any;
        }
        return self;
    }
};

pub const Attribute = struct {
    name: []const u8,
    value: []const u8,
};

pub const ElementState = struct {
    hover: bool = false,
    focus: bool = false,
    disabled: bool = false,
    checked: bool = false,
};

pub const Element = struct {
    tag: []const u8,
    id: ?[]const u8 = null,
    classes: []const []const u8 = &.{},
    attrs: []const Attribute = &.{},
    state: ElementState = .{},
    parent: ?usize = null,
    prev_sibling: ?usize = null,
    next_sibling: ?usize = null,
};

pub const SelectorError = error{
    InvalidSelector,
    NestingLimitExceeded,
    OutOfMemory,
};
