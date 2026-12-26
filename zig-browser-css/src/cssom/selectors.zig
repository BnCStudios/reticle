//! Selectors as scripts read them: whether a list is valid, and how it is written. The rules of a
//! page are matched with those of `selector_parser.zig`, which knows fewer.

const std = @import("std");
const component = @import("../specified/component.zig");
const serialize = @import("../serialize.zig");
const tokenizer = @import("../tokenizer.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Component = component.Component;
const eql = std.mem.eql;

/// Where a list of selectors stands.
pub const Place = enum {
    top,
    /// In a style rule. What does not say `&` is below it.
    nested,
    /// In `@scope`, outside style rules.
    scoped,
};

/// The namespaces that a style sheet declares.
pub const Namespaces = struct {
    prefixes: std.StringHashMapUnmanaged(void) = .empty,
    has_default: bool = false,

    /// Adds what a rule declares. Without a prefix it is the default namespace.
    pub fn add(self: *Namespaces, a: Allocator, prefix: []const u8) Error!void {
        if (prefix.len == 0) self.has_default = true else try self.prefixes.put(a, prefix, {});
    }
};

/// The list as it is written, or null when a selector in it is not valid.
pub fn parse(a: Allocator, text: []const u8, place: Place, namespaces: Namespaces) Error!?[]const u8 {
    const items = try component.parse(a, text) orelse return null;
    return parseItems(a, items, place, namespaces);
}

pub fn parseItems(a: Allocator, items: []const Component, place: Place, namespaces: Namespaces) Error!?[]const u8 {
    var parser: Parser = .{ .a = a, .namespaces = namespaces };
    return parser.list(items, .{ .place = place });
}

/// The kinds of pseudo-elements by what may follow them.
const After = enum { nothing, part, slotted, box, column, vendor, selection, other };

const Context = struct {
    place: Place = .top,
    /// Whether combinators can begin a selector.
    is_relative: bool = false,
    is_forgiving: bool = false,
    has_elements: bool = true,
    in_has: bool = false,
    only_compound: bool = false,
    after: After = .nothing,
};

const Pseudo = enum {
    is,
    not,
    has,
    nth,
    nth_type,
    /// One identifier.
    ident,
    idents,
    compound,
};

const functions = std.StaticStringMap(Pseudo).initComptime(.{
    .{ "is", .is },                              .{ "where", .is },             .{ "-webkit-any", .is },
    .{ "not", .not },                            .{ "has", .has },              .{ "nth-child", .nth },
    .{ "nth-last-child", .nth },                 .{ "nth-of-type", .nth_type }, .{ "nth-last-of-type", .nth_type },
    .{ "lang", .ident },                         .{ "dir", .ident },            .{ "state", .ident },
    .{ "active-view-transition-type", .idents }, .{ "host", .compound },        .{ "host-context", .compound },
});

fn setOf(comptime names: []const []const u8) std.StaticStringMap(void) {
    var out: [names.len]struct { []const u8 } = undefined;
    for (names, &out) |name, *entry| entry.* = .{name};
    return .initComptime(out);
}

const structural = setOf(&.{ "first-child", "last-child", "only-child", "first-of-type", "last-of-type", "only-of-type", "empty", "root", "scope", "host" });
const by_user = setOf(&.{ "hover", "active", "focus", "focus-visible", "focus-within", "enabled", "disabled", "window-inactive" });
const of_scrollbars = setOf(&.{ "horizontal", "vertical", "decrement", "increment", "start", "end", "double-button", "single-button", "no-button", "corner-present" });
const classes = setOf(&.{
    "active-view-transition", "any-link",        "-webkit-any-link", "autofill",     "-webkit-autofill",             "buffering",               "checked",
    "current",                "default",         "defined",          "future",       "fullscreen",                   "-webkit-full-screen",     "in-range",
    "indeterminate",          "interest-source", "interest-target",  "invalid",      "link",                         "modal",                   "muted",
    "open",                   "optional",        "out-of-range",     "past",         "paused",                       "picture-in-picture",      "placeholder-shown",
    "playing",                "popover-open",    "read-only",        "read-write",   "required",                     "seeking",                 "stalled",
    "target",                 "target-current",  "target-before",    "target-after", "user-invalid",                 "user-valid",              "valid",
    "visited",                "volume-locked",   "xr-overlay",       "-webkit-drag", "-webkit-full-screen-ancestor", "-webkit-full-page-media",
});

const elements = std.StaticStringMap(After).initComptime(.{
    .{ "before", .box },         .{ "after", .box },               .{ "first-line", .other },
    .{ "first-letter", .other }, .{ "selection", .selection },     .{ "marker", .other },
    .{ "placeholder", .other },  .{ "backdrop", .other },          .{ "file-selector-button", .other },
    .{ "target-text", .other },  .{ "spelling-error", .other },    .{ "grammar-error", .other },
    .{ "cue", .other },          .{ "details-content", .slotted }, .{ "picker-icon", .other },
    .{ "checkmark", .other },    .{ "scroll-marker", .other },     .{ "scroll-marker-group", .other },
    .{ "column", .column },      .{ "search-text", .other },       .{ "view-transition", .other },
});

const ElementArguments = enum { ident, idents, compound, selectors, direction, transition };

const element_functions = std.StaticStringMap(struct { ElementArguments, After }).initComptime(.{
    .{ "highlight", .{ .ident, .other } },                  .{ "part", .{ .idents, .part } },
    .{ "slotted", .{ .compound, .slotted } },               .{ "cue", .{ .selectors, .other } },
    .{ "picker", .{ .ident, .other } },                     .{ "scroll-button", .{ .direction, .other } },
    .{ "view-transition-group", .{ .transition, .other } }, .{ "view-transition-image-pair", .{ .transition, .other } },
    .{ "view-transition-old", .{ .transition, .other } },   .{ "view-transition-new", .{ .transition, .other } },
});

/// Whether pseudo-element `name` can be of what `after` is.
fn canFollow(after: After, name: []const u8) bool {
    const is_box = eql(u8, name, "before") or eql(u8, name, "after");
    return switch (after) {
        .nothing => true,
        .part => !eql(u8, name, "part") and !eql(u8, name, "slotted"),
        .slotted => is_box,
        .box => eql(u8, name, "marker"),
        .column => eql(u8, name, "scroll-marker"),
        .vendor, .selection, .other => false,
    };
}

/// Whether pseudo-class `name` can say more about a pseudo-element.
fn canDescribe(after: After, name: []const u8, function: ?Pseudo) bool {
    if (function == .is) return true;
    return switch (after) {
        .nothing => true,
        .part => !structural.has(name) and function != .nth and function != .nth_type and function != .has and function != .compound,
        .vendor => function == null and (by_user.has(name) or of_scrollbars.has(name)),
        .selection => eql(u8, name, "window-inactive"),
        .slotted, .box, .column, .other => false,
    };
}

const Parser = struct {
    a: Allocator,
    namespaces: Namespaces,
    has_parent: bool = false,

    fn list(self: *Parser, items: []const Component, context: Context) Error!?[]const u8 {
        var out: std.ArrayList(u8) = .empty;
        var start: usize = 0;
        while (start <= items.len) {
            const end = for (items[start..], start..) |item, i| {
                if (item.kind == .comma) break i;
            } else items.len;
            defer start = end + 1;
            const text = try self.complex(items[start..end], context) orelse {
                if (context.is_forgiving) continue;
                return null;
            };
            if (out.items.len > 0) try out.appendSlice(self.a, ", ");
            try out.appendSlice(self.a, text);
        }
        return out.items;
    }

    fn complex(self: *Parser, items: []const Component, context: Context) Error!?[]const u8 {
        if (items.len == 0) return null;
        const outer_parent = self.has_parent;
        self.has_parent = false;
        defer self.has_parent = self.has_parent or outer_parent;

        var out: std.ArrayList(u8) = .empty;
        var i: usize = 0;
        const leads = isCombinator(items[0]);
        if (leads) {
            if (!context.is_relative and context.place == .top) return null;
            try out.appendSlice(self.a, items[0].source);
            try out.append(self.a, ' ');
            i = 1;
        }
        while (true) {
            const after = try self.compound(items, &i, &out, context) orelse return null;
            if (i == items.len) break;
            if (after != .nothing or context.after != .nothing or context.only_compound) return null;
            if (isCombinator(items[i])) {
                try out.print(self.a, " {s} ", .{items[i].source});
                i += 1;
            } else if (items[i].space_before) {
                try out.append(self.a, ' ');
            } else return null;
        }
        if (context.place == .nested and (leads or !self.has_parent)) try out.insertSlice(self.a, 0, "& ");
        if (context.place == .scoped and leads) try out.insertSlice(self.a, 0, ":scope ");
        return out.items;
    }

    /// Appends the compound selector at `at`, and says which pseudo-element it ends with.
    fn compound(self: *Parser, items: []const Component, at: *usize, out: *std.ArrayList(u8), context: Context) Error!?After {
        const start = at.*;
        if (start < items.len and context.after == .nothing and !try self.typeSelector(items, at, out)) return null;
        var after = context.after;
        while (at.* < items.len) {
            const item = items[at.*];
            if (at.* > start and item.space_before) break;
            const next: ?Component = if (at.* + 1 < items.len and !items[at.* + 1].space_before) items[at.* + 1] else null;
            if (item.isDelim(':')) {
                at.* += 1;
                if (!try self.pseudo(items, at, out, context, &after)) return null;
                continue;
            }
            if (isCombinator(item)) break;
            if (after != .nothing) return null;
            if (item.kind == .hash) {
                if (!tokenizer.isIdentStart(item.source, 1)) return null;
                try out.append(self.a, '#');
                try component.appendIdent(self.a, out, item.text);
            } else if (item.isDelim('.')) {
                const name = next orelse return null;
                if (name.kind != .ident) return null;
                try out.append(self.a, '.');
                try component.appendIdent(self.a, out, name.text);
                at.* += 1;
            } else if (item.isDelim('&')) {
                self.has_parent = true;
                try out.append(self.a, '&');
            } else if (item.kind == .brackets) {
                if (!try self.attribute(item.children, out)) return null;
            } else return null;
            at.* += 1;
        }
        if (at.* == start) return null;
        return if (context.after == .nothing) after else .nothing;
    }

    /// Whether what stands at `at` is a valid type selector or none.
    fn typeSelector(self: *Parser, items: []const Component, at: *usize, out: *std.ArrayList(u8)) Error!bool {
        var i = at.*;
        const first = items[i];
        var prefix: ?[]const u8 = null;
        if (isName(first) and i + 2 < items.len and items[i + 1].isDelim('|') and !items[i + 1].space_before and
            isName(items[i + 2]) and !items[i + 2].space_before)
        {
            prefix = if (first.kind == .ident) first.text else "*";
            i += 2;
        } else if (first.isDelim('|')) {
            if (i + 1 == items.len or items[i + 1].space_before) return false;
            prefix = "";
            i += 1;
        }
        const name = items[i];
        if (!isName(name)) return prefix == null;
        i += 1;
        at.* = i;
        const any_namespace = prefix != null and eql(u8, prefix.?, "*");
        if (any_namespace and !self.namespaces.has_default) prefix = null;
        // As in Chrome, `*` is only there when it says something.
        if (name.kind == .delim and prefix == null and i < items.len and !items[i].space_before and !isCombinator(items[i])) return true;
        if (prefix) |text| {
            if (text.len > 0 and !eql(u8, text, "*")) {
                if (!self.namespaces.prefixes.contains(text)) return false;
                try component.appendIdent(self.a, out, text);
            } else try out.appendSlice(self.a, text);
            try out.append(self.a, '|');
        }
        if (name.kind == .ident) {
            try component.appendIdent(self.a, out, try std.ascii.allocLowerString(self.a, name.text));
        } else try out.append(self.a, '*');
        return true;
    }

    fn attribute(self: *Parser, items: []const Component, out: *std.ArrayList(u8)) Error!bool {
        var i: usize = 0;
        if (items.len == 0) return false;
        try out.append(self.a, '[');
        const is_pair = items.len > 2 and items[1].isDelim('|') and items[2].kind == .ident;
        if (is_pair and isName(items[0])) {
            if (items[0].kind == .ident) {
                if (!self.namespaces.prefixes.contains(items[0].text)) return false;
                try component.appendIdent(self.a, out, items[0].text);
            } else try out.append(self.a, '*');
            try out.append(self.a, '|');
            i = 2;
        } else if (items[0].isDelim('|')) i = 1;
        if (i == items.len or items[i].kind != .ident) return false;
        try component.appendIdent(self.a, out, try std.ascii.allocLowerString(self.a, items[i].text));
        i += 1;
        if (i < items.len) {
            const operator = items[i].source;
            if (items[i].kind != .delim) return false;
            if (!eql(u8, operator, "=")) {
                if (operator.len != 1 or std.mem.findScalar(u8, "~|^$*", operator[0]) == null) return false;
                i += 1;
                if (i == items.len or !items[i].isDelim('=') or items[i].space_before) return false;
                try out.appendSlice(self.a, operator);
            }
            i += 1;
            if (i == items.len or (items[i].kind != .ident and items[i].kind != .string)) return false;
            try out.append(self.a, '=');
            try serialize.appendString(self.a, out, items[i].text);
            i += 1;
            if (i < items.len) {
                if (!items[i].is("i")) return false;
                try out.appendSlice(self.a, " i");
                i += 1;
            }
        }
        try out.append(self.a, ']');
        return i == items.len;
    }

    /// Goes on after the first `:`.
    fn pseudo(self: *Parser, items: []const Component, at: *usize, out: *std.ArrayList(u8), context: Context, after: *After) Error!bool {
        if (at.* == items.len or items[at.*].space_before) return false;
        var is_element = false;
        if (items[at.*].isDelim(':')) {
            is_element = true;
            at.* += 1;
            if (at.* == items.len or items[at.*].space_before) return false;
        }
        const item = items[at.*];
        at.* += 1;
        if (item.kind != .ident and item.kind != .function) return false;
        const name = try std.ascii.allocLowerString(self.a, item.text);
        if (item.kind == .ident) for ([_][]const u8{ "before", "after", "first-line", "first-letter" }) |old| {
            is_element = is_element or eql(u8, name, old);
        };
        if (is_element) return self.pseudoElement(item, name, out, context, after);

        const function: ?Pseudo = if (item.kind == .function) functions.get(name) orelse return false else null;
        if (!canDescribe(after.*, name, function)) return false;
        if (function == null) {
            if (!classes.has(name) and !structural.has(name) and !by_user.has(name) and !of_scrollbars.has(name)) return false;
            try out.append(self.a, ':');
            try out.appendSlice(self.a, name);
            return true;
        }
        const inner: Context = .{ .has_elements = false, .in_has = context.in_has, .after = after.* };
        const args = switch (function.?) {
            .is => try self.list(item.children, with(inner, .{ .is_forgiving = true })),
            .not => if (item.children.len == 0) null else try self.list(item.children, inner),
            .has => if (context.in_has) null else try self.list(item.children, with(inner, .{ .is_relative = true, .in_has = true })),
            .nth, .nth_type => try self.nth(item.children, function.? == .nth, inner),
            .ident => try self.idents(item.children, .one),
            .idents => try self.idents(item.children, .commas),
            .compound => try self.complex(item.children, with(inner, .{ .only_compound = true })),
        };
        try out.print(self.a, ":{s}({s})", .{ name, args orelse return false });
        return true;
    }

    fn pseudoElement(self: *Parser, item: Component, name: []const u8, out: *std.ArrayList(u8), context: Context, after: *After) Error!bool {
        if (!context.has_elements or !canFollow(after.*, name)) return false;
        if (item.kind == .ident) {
            after.* = elements.get(name) orelse if (std.mem.startsWith(u8, name, "-webkit-") and name.len > 8) .vendor else return false;
            try out.appendSlice(self.a, "::");
            try out.appendSlice(self.a, name);
            return true;
        }
        const arguments, after.* = element_functions.get(name) orelse return false;
        const inner: Context = .{ .has_elements = false };
        const args = switch (arguments) {
            .ident => try self.idents(item.children, .one),
            .idents => try self.idents(item.children, .spaces),
            .compound => try self.complex(item.children, with(inner, .{ .only_compound = true })),
            .selectors => if (item.children.len == 0) null else try self.list(item.children, inner),
            .direction => if (item.children.len == 1 and item.children[0].isDelim('*')) "*" else try self.idents(item.children, .one),
            .transition => try self.transitionName(item.children),
        };
        try out.print(self.a, "::{s}({s})", .{ name, args orelse return false });
        return true;
    }

    fn idents(self: *Parser, items: []const Component, how: enum { one, spaces, commas }) Error!?[]const u8 {
        if (items.len == 0 or (how == .one and items.len != 1) or (how == .commas and items.len % 2 == 0)) return null;
        var out: std.ArrayList(u8) = .empty;
        for (items, 0..) |item, i| {
            if (how == .commas and i % 2 == 1) {
                if (item.kind != .comma) return null;
                try out.appendSlice(self.a, ", ");
                continue;
            }
            if (item.kind != .ident) return null;
            if (how == .spaces and i > 0) try out.append(self.a, ' ');
            try component.appendIdent(self.a, &out, item.text);
        }
        return out.items;
    }

    /// `*` or a name, and classes.
    fn transitionName(self: *Parser, items: []const Component) Error!?[]const u8 {
        if (items.len == 0) return null;
        var out: std.ArrayList(u8) = .empty;
        var i: usize = 0;
        if (isName(items[0])) {
            if (items[0].kind == .ident) try component.appendIdent(self.a, &out, items[0].text) else try out.append(self.a, '*');
            i = 1;
        }
        while (i < items.len) : (i += 2) {
            if (!items[i].isDelim('.') or (i > 0 and items[i].space_before) or i + 1 == items.len) return null;
            if (items[i + 1].kind != .ident or items[i + 1].space_before) return null;
            try out.append(self.a, '.');
            try component.appendIdent(self.a, &out, items[i + 1].text);
        }
        return out.items;
    }

    fn nth(self: *Parser, items: []const Component, can_select: bool, context: Context) Error!?[]const u8 {
        const of = for (items, 0..) |item, i| {
            // As in Chrome, only in small letters.
            if (item.kind == .ident and eql(u8, item.text, "of")) break i;
        } else items.len;
        var formula: std.ArrayList(u8) = .empty;
        for (items[0..of], 0..) |item, i| {
            if (i > 0 and item.space_before) try formula.append(self.a, ' ');
            try formula.appendSlice(self.a, item.source);
        }
        const text = try nthText(self.a, formula.items) orelse return null;
        if (of == items.len) return text;
        if (!can_select) return null;
        const selected = try self.list(items[of + 1 ..], context) orelse return null;
        return try std.fmt.allocPrint(self.a, "{s} of {s}", .{ text, selected });
    }
};

fn with(context: Context, comptime changes: anytype) Context {
    var out = context;
    inline for (comptime std.meta.fieldNames(@TypeOf(changes))) |name| @field(out, name) = @field(changes, name);
    return out;
}

fn isName(item: Component) bool {
    return item.kind == .ident or item.isDelim('*');
}

fn isCombinator(item: Component) bool {
    return item.isDelim('>') or item.isDelim('+') or item.isDelim('~');
}

/// `An+B` as it is written, or null for anything else.
fn nthText(a: Allocator, text: []const u8) Error!?[]const u8 {
    if (std.ascii.eqlIgnoreCase(text, "odd")) return "2n+1";
    if (std.ascii.eqlIgnoreCase(text, "even")) return "2n";
    var i: usize = 0;
    const step_sign = signAt(text, &i);
    const step_digits = digitsAt(text, &i);
    if (i == text.len or std.ascii.toLower(text[i]) != 'n') {
        if (step_digits.len == 0 or i != text.len) return null;
        return try std.fmt.allocPrint(a, "{d}", .{integer(step_digits, step_sign)});
    }
    i += 1;
    const step = if (step_digits.len == 0) integer("1", step_sign) else integer(step_digits, step_sign);
    var offset: i32 = 0;
    if (i < text.len) {
        while (i < text.len and text[i] == ' ') i += 1;
        if (i == text.len or (text[i] != '+' and text[i] != '-')) return null;
        const sign = signAt(text, &i);
        while (i < text.len and text[i] == ' ') i += 1;
        const digits = digitsAt(text, &i);
        if (digits.len == 0 or i != text.len) return null;
        offset = integer(digits, sign);
    }
    if (step == 0) return try std.fmt.allocPrint(a, "{d}", .{offset});
    var out: std.ArrayList(u8) = .empty;
    if (step == -1) try out.append(a, '-') else if (step != 1) try out.print(a, "{d}", .{step});
    try out.append(a, 'n');
    if (offset != 0) {
        if (offset > 0) try out.append(a, '+');
        try out.print(a, "{d}", .{offset});
    }
    return out.items;
}

fn signAt(text: []const u8, i: *usize) i2 {
    if (i.* == text.len or (text[i.*] != '+' and text[i.*] != '-')) return 1;
    defer i.* += 1;
    return if (text[i.*] == '-') -1 else 1;
}

fn digitsAt(text: []const u8, i: *usize) []const u8 {
    const start = i.*;
    while (i.* < text.len and std.ascii.isDigit(text[i.*])) i.* += 1;
    return text[start..i.*];
}

fn integer(digits: []const u8, sign: i2) i32 {
    const size = std.fmt.parseInt(i32, digits, 10) catch std.math.maxInt(i32);
    return size * sign;
}
