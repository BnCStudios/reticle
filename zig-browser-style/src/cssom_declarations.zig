//! Native, bounded CSSStyleDeclaration storage. The value grammar belongs to
//! the specified adapter; this layer handles state, priorities and shorthands.
const std = @import("std");
const BorderGrammar = @import("cssom_border_shorthand.zig");
const BorderSyntax = BorderGrammar.Owner(V.Serial, V.Fault);
const css = @import("cascade.zig");
const V = @import("cssom_values.zig");

const max_entries = 96;
const max_name = 96;
const max_block = 8192;
const ws = " \n\r\t\x0c";
const wide = "initial inherit unset revert revert-layer";
pub const Fault = error{ Invalid, Unsupported, NoSpace };
const Source = enum { css_text, setter };
const grid_declaration_order = [_]usize{ 0, 1, 2, 5, 3, 4 };

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, ws);
}
fn same(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
fn equal(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
fn token(value: []const u8, terms: []const u8) ?[]const u8 {
    var it = std.mem.tokenizeScalar(u8, terms, ' ');
    while (it.next()) |t| if (same(t, value)) return t;
    return null;
}
fn custom(name: []const u8) bool {
    return name.len >= 3 and std.mem.startsWith(u8, name, "--");
}
fn excludedByAll(name: []const u8) bool {
    return custom(name) or token(name, "direction unicode-bidi") != null;
}
fn known(name: []const u8) bool {
    if (same(name, "all") or mixed(name) != null or css.specifiedValue(name, "initial") == .valid) return true;
    for (mixed_shorthands) |group| if (hasMember(group.members, name)) return true;
    return false;
}
fn normalizedName(raw: []const u8, out: *[max_name]u8) Fault![]const u8 {
    if (raw.len > max_name or !std.unicode.utf8ValidateSlice(raw)) return error.Unsupported;
    if (raw.len == 0 or equal(raw, "-") or equal(raw, "--")) return error.Invalid;
    if (std.mem.indexOfScalar(u8, raw, '\\') != null) return error.Unsupported;
    for (raw, 0..) |byte, i| {
        if (std.ascii.isAlphabetic(byte) or byte == '-' or byte == '_' or byte >= 0x80) continue;
        if (i > 0 and !(i == 1 and raw[0] == '-') and std.ascii.isDigit(byte)) continue;
        return error.Invalid;
    }
    if (custom(raw)) {
        @memcpy(out[0..raw.len], raw);
    } else _ = std.ascii.lowerString(out[0..raw.len], raw);
    const normalized = out[0..raw.len];
    if (same(normalized, "grid-gap")) return "gap";
    if (same(normalized, "grid-row-gap")) return "row-gap";
    if (same(normalized, "grid-column-gap")) return "column-gap";
    return normalized;
}

const Entry = struct {
    name_bytes: [max_name]u8 = undefined,
    name_len: usize = 0,
    value: V.Serial,
    important: bool,
    implicit_initial: bool = false,

    fn init(property: []const u8, value: V.Serial, important: bool) Entry {
        var e: Entry = .{ .value = value, .important = important, .name_len = property.len };
        @memcpy(e.name_bytes[0..e.name_len], property);
        return e;
    }
    fn name(e: *const Entry) []const u8 {
        return e.name_bytes[0..e.name_len];
    }
};
const Family = struct { name: []const u8, members: []const []const u8, group: u8 };
const families = [_]Family{
    .{ .name = "margin", .members = &.{ "margin-top", "margin-right", "margin-bottom", "margin-left" }, .group = 1 },
    .{ .name = "margin-inline", .members = &.{ "margin-inline-start", "margin-inline-end" }, .group = 1 },
    .{ .name = "margin-block", .members = &.{ "margin-block-start", "margin-block-end" }, .group = 1 },
    .{ .name = "padding", .members = &.{ "padding-top", "padding-right", "padding-bottom", "padding-left" }, .group = 2 },
    .{ .name = "padding-inline", .members = &.{ "padding-inline-start", "padding-inline-end" }, .group = 2 },
    .{ .name = "padding-block", .members = &.{ "padding-block-start", "padding-block-end" }, .group = 2 },
    .{ .name = "inset", .members = &.{ "top", "right", "bottom", "left" }, .group = 3 },
    .{ .name = "inset-inline", .members = &.{ "inset-inline-start", "inset-inline-end" }, .group = 3 },
    .{ .name = "inset-block", .members = &.{ "inset-block-start", "inset-block-end" }, .group = 3 },
    .{ .name = "border-style", .members = &.{ "border-top-style", "border-right-style", "border-bottom-style", "border-left-style" }, .group = 4 },
    .{ .name = "border-width", .members = &.{ "border-top-width", "border-right-width", "border-bottom-width", "border-left-width" }, .group = 5 },
    .{ .name = "border-color", .members = &.{ "border-top-color", "border-right-color", "border-bottom-color", "border-left-color" }, .group = 6 },
    .{ .name = "border-inline-style", .members = &.{ "border-inline-start-style", "border-inline-end-style" }, .group = 4 },
    .{ .name = "border-block-style", .members = &.{ "border-block-start-style", "border-block-end-style" }, .group = 4 },
    .{ .name = "border-inline-width", .members = &.{ "border-inline-start-width", "border-inline-end-width" }, .group = 5 },
    .{ .name = "border-block-width", .members = &.{ "border-block-start-width", "border-block-end-width" }, .group = 5 },
    .{ .name = "border-inline-color", .members = &.{ "border-inline-start-color", "border-inline-end-color" }, .group = 6 },
    .{ .name = "border-block-color", .members = &.{ "border-block-start-color", "border-block-end-color" }, .group = 6 },
    .{ .name = "overflow", .members = &.{ "overflow-x", "overflow-y" }, .group = 7 },
    .{ .name = "overscroll-behavior", .members = &.{ "overscroll-behavior-x", "overscroll-behavior-y" }, .group = 11 },
    .{ .name = "gap", .members = &.{ "row-gap", "column-gap" }, .group = 8 },
    .{ .name = "scroll-margin", .members = &.{ "scroll-margin-top", "scroll-margin-right", "scroll-margin-bottom", "scroll-margin-left" }, .group = 9 },
    .{ .name = "scroll-margin-inline", .members = &.{ "scroll-margin-inline-start", "scroll-margin-inline-end" }, .group = 9 },
    .{ .name = "scroll-margin-block", .members = &.{ "scroll-margin-block-start", "scroll-margin-block-end" }, .group = 9 },
    .{ .name = "scroll-padding", .members = &.{ "scroll-padding-top", "scroll-padding-right", "scroll-padding-bottom", "scroll-padding-left" }, .group = 10 },
    .{ .name = "scroll-padding-inline", .members = &.{ "scroll-padding-inline-start", "scroll-padding-inline-end" }, .group = 10 },
    .{ .name = "scroll-padding-block", .members = &.{ "scroll-padding-block-start", "scroll-padding-block-end" }, .group = 10 },
};
fn shorthand(name: []const u8) ?Family {
    for (families) |f| if (same(name, f.name)) return f;
    return null;
}
fn familyMember(f: Family, name: []const u8) bool {
    for (f.members) |n| if (same(n, name)) return true;
    return false;
}

// These shorthands have heterogeneous components. CSS-wide values can
// expand without guessing the ordinary value grammar of a constituent.
const Mixed = BorderGrammar.Group;
const mixed_shorthands = [_]Mixed{
    .{ .name = "border", .members = &.{
        "border-top-width",    "border-right-width", "border-bottom-width", "border-left-width",
        "border-top-style",    "border-right-style", "border-bottom-style", "border-left-style",
        "border-top-color",    "border-right-color", "border-bottom-color", "border-left-color",
        "border-image-source", "border-image-slice", "border-image-width",  "border-image-outset",
        "border-image-repeat",
    } },
    .{ .name = "background", .members = &.{
        "background-image",      "background-position-x", "background-position-y", "background-size",  "background-repeat",
        "background-attachment", "background-origin",     "background-clip",       "background-color",
    } },
    .{ .name = "font", .members = &.{
        "font-style",              "font-variant-ligatures", "font-variant-caps",       "font-variant-alternates", "font-variant-numeric",
        "font-variant-east-asian", "font-variant-position",  "font-variant-emoji",      "font-weight",             "font-stretch",
        "font-size",               "line-height",            "font-family",             "font-size-adjust",        "font-feature-settings",
        "font-kerning",            "font-language-override", "font-variation-settings", "font-optical-sizing",     "font-palette",
    } },
    .{ .name = "border-top", .members = &.{ "border-top-width", "border-top-style", "border-top-color" } },
    .{ .name = "border-right", .members = &.{ "border-right-width", "border-right-style", "border-right-color" } },
    .{ .name = "border-bottom", .members = &.{ "border-bottom-width", "border-bottom-style", "border-bottom-color" } },
    .{ .name = "border-left", .members = &.{ "border-left-width", "border-left-style", "border-left-color" } },
    .{ .name = "outline", .members = &.{ "outline-width", "outline-style", "outline-color" } },
    .{ .name = "list-style", .members = &.{ "list-style-position", "list-style-image", "list-style-type" } },
    .{ .name = "border-radius", .members = &.{ "border-top-left-radius", "border-top-right-radius", "border-bottom-right-radius", "border-bottom-left-radius" } },
    .{ .name = "background-position", .members = &.{ "background-position-x", "background-position-y" } },
    .{ .name = "border-image", .members = &.{ "border-image-source", "border-image-slice", "border-image-width", "border-image-outset", "border-image-repeat" } },
    .{ .name = "flex", .members = &.{ "flex-grow", "flex-shrink", "flex-basis" } },
    .{ .name = "flex-flow", .members = &.{ "flex-direction", "flex-wrap" } },
    .{ .name = "container", .members = &.{ "container-name", "container-type" } },
    .{ .name = "grid", .members = &.{ "grid-template-rows", "grid-template-columns", "grid-template-areas", "grid-auto-rows", "grid-auto-columns", "grid-auto-flow" } },
    .{ .name = "grid-template", .members = &.{ "grid-template-rows", "grid-template-columns", "grid-template-areas" } },
    .{ .name = "grid-area", .members = &.{ "grid-row-start", "grid-column-start", "grid-row-end", "grid-column-end" } },
    .{ .name = "grid-row", .members = &.{ "grid-row-start", "grid-row-end" } },
    .{ .name = "grid-column", .members = &.{ "grid-column-start", "grid-column-end" } },
    .{ .name = "column-rule", .members = &.{ "column-rule-width", "column-rule-style", "column-rule-color" } },
    .{ .name = "row-rule", .members = &.{ "row-rule-width", "row-rule-style", "row-rule-color" } },
    .{ .name = "rule", .members = &.{ "column-rule-width", "column-rule-style", "column-rule-color", "row-rule-width", "row-rule-style", "row-rule-color" } },
    .{ .name = "rule-width", .members = &.{ "column-rule-width", "row-rule-width" } },
    .{ .name = "rule-style", .members = &.{ "column-rule-style", "row-rule-style" } },
    .{ .name = "rule-color", .members = &.{ "column-rule-color", "row-rule-color" } },
    .{ .name = "animation", .members = &V.animation_longhands },
    .{ .name = "transition", .members = &V.transition_longhands },
    .{ .name = "place-content", .members = &.{ "align-content", "justify-content" } },
    .{ .name = "place-items", .members = &.{ "align-items", "justify-items" } },
    .{ .name = "place-self", .members = &.{ "align-self", "justify-self" } },
    .{ .name = "position-try", .members = &.{ "position-try-order", "position-try-fallbacks" } },
    .{ .name = "text-decoration", .members = &V.text_decoration_longhands },
    .{ .name = "offset", .members = &V.offset_longhands },
} ++ BorderGrammar.groups;
fn mixed(name: []const u8) ?Mixed {
    for (mixed_shorthands) |group| if (same(name, group.name)) return group;
    return null;
}
fn hasMember(names: []const []const u8, name: []const u8) bool {
    for (names) |member| if (same(member, name)) return true;
    return false;
}

fn hasPhysicalBorder(entries: []const Entry) bool {
    for (entries) |*entry| {
        for (families) |f| {
            if (f.group >= 4 and f.group <= 6 and f.members.len == 4 and familyMember(f, entry.name())) return true;
        }
    }
    return false;
}

const LogicalKind = enum { physical, logical };
const LogicalGroup = struct { category: u8, kind: LogicalKind };
fn logicalGroup(name: []const u8) ?LogicalGroup {
    if (token(name, "overscroll-behavior-x overscroll-behavior-y") != null) return .{ .category = 11, .kind = .physical };
    if (token(name, "overscroll-behavior-inline overscroll-behavior-block") != null) return .{ .category = 11, .kind = .logical };
    for (families) |f| if ((f.group <= 3 or f.group == 9 or f.group == 10) and familyMember(f, name)) {
        return .{ .category = f.group, .kind = if (f.members.len == 4) .physical else .logical };
    };
    return null;
}
fn sameLogicalSide(a: LogicalGroup, b: LogicalGroup) bool {
    return a.category != b.category or a.kind == b.kind;
}
fn moveAfterCollision(s: *const Block, name: []const u8, index: usize) bool {
    if (s.lookup("all")) |slot| {
        if (slot > index and !excludedByAll(name)) return true;
    }
    const g = logicalGroup(name) orelse return false;
    for (s.entries[index + 1 .. s.len]) |*other| {
        if (logicalGroup(other.name())) |h| if (!sameLogicalSide(g, h)) return true;
    }
    return false;
}

/// Delimits CSS top-level tokens without treating a protected semicolon,
/// colon, or priority mark as outer syntax.
const Scan = struct {
    raw: []const u8,
    i: usize = 0,
    open: [20]u8 = undefined,
    depth: usize = 0,

    fn next(self: *Scan, delimiters: []const u8) Fault!?usize {
        while (self.i < self.raw.len) {
            const at = self.i;
            const b = self.raw[at];
            self.i += 1;
            if (b == '\\') {
                if (self.i == self.raw.len) return error.Invalid;
                self.i += 1;
                continue;
            }
            if (b == '\'' or b == '"') {
                while (self.i < self.raw.len and self.raw[self.i] != b) {
                    const inside = self.raw[self.i];
                    self.i += 1;
                    if (inside == '\\') {
                        if (self.i == self.raw.len) return error.Invalid;
                        if (self.raw[self.i] == '\r' and self.i + 1 < self.raw.len and self.raw[self.i + 1] == '\n') self.i += 1;
                        self.i += 1;
                    } else if (inside == '\r' or inside == '\n' or inside == '\x0c') return error.Invalid;
                }
                if (self.i == self.raw.len) return error.Invalid;
                self.i += 1;
                continue;
            }
            if (b == '/' and self.i < self.raw.len and self.raw[self.i] == '*') {
                const n = std.mem.indexOf(u8, self.raw[self.i + 1 ..], "*/") orelse return error.Invalid;
                self.i += n + 3;
                continue;
            }
            if (self.depth == 0 and std.mem.indexOfScalar(u8, delimiters, b) != null) return at;
            switch (b) {
                '(', '[', '{' => {
                    if (self.depth == self.open.len) return error.Unsupported;
                    self.open[self.depth] = switch (b) {
                        '(' => ')',
                        '[' => ']',
                        else => '}',
                    };
                    self.depth += 1;
                },
                ')', ']', '}' => {
                    if (self.depth == 0 or b != self.open[self.depth - 1]) return error.Invalid;
                    self.depth -= 1;
                },
                else => {},
            }
        }
        if (self.depth != 0) return error.Invalid;
        return null;
    }
};

fn skipTrivia(raw: []const u8, start: usize) Fault!usize {
    var i = start;
    while (i < raw.len) {
        if (std.mem.indexOfScalar(u8, ws, raw[i]) != null) {
            i += 1;
        } else if (std.mem.startsWith(u8, raw[i..], "/*")) {
            const n = std.mem.indexOf(u8, raw[i + 2 ..], "*/") orelse return error.Invalid;
            i += n + 4;
        } else break;
    }
    return i;
}

fn declarationName(raw: []const u8, out: *[max_name]u8) Fault![]const u8 {
    const first = try skipTrivia(raw, 0);
    var i = first;
    while (i < raw.len and std.mem.indexOfScalar(u8, ws, raw[i]) == null and !std.mem.startsWith(u8, raw[i..], "/*")) : (i += 1) {}
    if (try skipTrivia(raw, i) != raw.len) return error.Invalid;
    return normalizedName(raw[first..i], out);
}

fn declarationPriority(raw: []const u8) bool {
    const first = skipTrivia(raw, 0) catch return false;
    const key = "important";
    if (!std.ascii.startsWithIgnoreCase(raw[first..], key)) return false;
    const last = skipTrivia(raw, first + key.len) catch return false;
    return last == raw.len;
}

fn skipAtRule(stream: *Scan, start: usize) Fault!usize {
    stream.i = start;
    const end = (try stream.next("{;")) orelse return stream.raw.len;
    if (stream.raw[end] == ';') return end + 1;
    const close = (try stream.next("}")) orelse return stream.raw.len;
    return close + 1;
}

fn sizeFamily(f: Family, value: []const u8) Fault![4]V.Serial {
    var t = @import("visual_values.zig").Tokens{ .raw = value };
    var slots: [4]V.Serial = undefined;
    var n: usize = 0;
    while (t.next() catch return error.Unsupported) |part| {
        if (n == f.members.len) return error.Invalid;
        slots[n] = V.one(part) catch return error.Unsupported;
        n += 1;
    }
    if (n == 0) return error.Invalid;
    if (n == 1) slots[1] = slots[0];
    if (n <= 2) slots[2] = slots[0];
    if (n <= 3) slots[3] = slots[1];
    return slots;
}

const border_default = [_][]const u8{ "medium", "none", "currentcolor" };
fn isBorderSide(name: []const u8) bool {
    return token(name, "border-top border-right border-bottom border-left") != null;
}
fn isGridPlacement(name: []const u8) bool {
    return token(name, "grid-area grid-row grid-column") != null;
}
fn serial(text: []const u8) V.Serial {
    return V.one(text) catch unreachable; // bounded internal CSS keywords
}
fn accepted(name: []const u8, raw: []const u8) Fault!V.Serial {
    return switch (css.specifiedValue(name, raw)) {
        .valid => |v| v,
        .invalid => error.Invalid,
        .unsupported => error.Unsupported,
    };
}
fn addPart(out: *V.Serial, part: []const u8, delimiter: []const u8) Fault!void {
    if (out.len != 0) out.add(delimiter) catch return error.Unsupported;
    out.add(part) catch return error.Unsupported;
}
fn compactQuad(slices: [4][]const u8) Fault!V.Serial {
    const n: usize = if (!equal(slices[1], slices[3])) 4 else if (!equal(slices[0], slices[2])) 3 else if (!equal(slices[0], slices[1])) 2 else 1;
    var out: V.Serial = .{};
    for (slices[0..n]) |s| try addPart(&out, s, " ");
    return out;
}

// Single-layer CSSOM background transaction. Source image tokens are inert:
// they are parsed/serialized, never resolved or loaded here.
fn parseBackground(raw: []const u8) Fault![9]?V.Serial {
    var out: [9]?V.Serial = @splat(null);
    if (same(raw, "none")) {
        out[0] = serial("none");
        return out;
    }
    if (accepted("background-color", raw)) |color| {
        out[8] = color;
        return out;
    } else |_| {}
    var scan: Scan = .{ .raw = raw };
    if (try scan.next(",") != null) return error.Unsupported;
    scan = .{ .raw = raw };
    const slash = try scan.next("/");
    var tokens: @import("visual_values.zig").Tokens = .{ .raw = raw[0 .. slash orelse raw.len] };
    var position: V.Serial = .{};
    var started_position = false;
    var ended_position = false;
    while (tokens.next() catch return error.Unsupported) |part| {
        if (same(part, "none") or std.ascii.startsWithIgnoreCase(part, "linear-gradient(") or
            std.ascii.startsWithIgnoreCase(part, "radial-gradient(") or std.ascii.startsWithIgnoreCase(part, "conic-gradient(") or
            std.ascii.startsWithIgnoreCase(part, "url("))
        {
            if (out[0] != null) return error.Invalid;
            if (std.ascii.startsWithIgnoreCase(part, "url(")) {
                if (part.len <= 5 or part[part.len - 1] != ')') return error.Invalid;
                const arg = trim(part[4 .. part.len - 1]);
                if (arg.len == 0 or std.mem.indexOfAny(u8, arg, "\"'() \t\n\r") != null) return error.Unsupported;
                for (arg) |byte| if (byte < 0x20 or byte == 0x7f or byte == 0x5c) return error.Unsupported;
                var url = serial("url(\"");
                url.add(arg) catch return error.Unsupported;
                url.add("\")") catch return error.Unsupported;
                out[0] = url;
            } else out[0] = try accepted("background-image", part);
            ended_position = started_position;
        } else if (token(part, "repeat repeat-x repeat-y no-repeat space round") != null) {
            if (out[4] != null) return error.Unsupported;
            out[4] = try accepted("background-repeat", part);
            ended_position = started_position;
        } else if (accepted("background-color", part)) |color| {
            if (out[8] != null) return error.Invalid;
            out[8] = color;
            ended_position = started_position;
        } else |_| {
            if (ended_position) return error.Unsupported;
            started_position = true;
            try addPart(&position, part, " ");
        }
    }
    if (position.len != 0) {
        const axes = try V.splitBackgroundPosition(position.slice());
        out[1], out[2] = .{ axes[0], axes[1] };
    }
    if (slash) |at| {
        if (position.len == 0) return error.Invalid;
        var suffix: @import("visual_values.zig").Tokens = .{ .raw = raw[at + 1 ..] };
        var size: V.Serial = .{};
        while (suffix.next() catch return error.Unsupported) |component| {
            if (token(component, "repeat repeat-x repeat-y no-repeat space round") != null) {
                if (out[4] != null) return error.Unsupported;
                out[4] = try accepted("background-repeat", component);
            } else if (out[4] == null) try addPart(&size, component, " ") else return error.Unsupported;
        }
        out[3] = try accepted("background-size", size.slice());
    }
    return out;
}

pub const Block = struct {
    entries: [max_entries]Entry = undefined,
    len: usize = 0,

    fn lookup(self: *const Block, name: []const u8) ?usize {
        for (self.entries[0..self.len], 0..) |*e, i| if (equal(e.name(), name)) return i;
        return null;
    }
    fn erase(self: *Block, slot: usize) void {
        std.mem.copyForwards(Entry, self.entries[slot .. self.len - 1], self.entries[slot + 1 .. self.len]);
        self.len -= 1;
    }
    fn put(self: *Block, name: []const u8, value: V.Serial, important: bool, source: Source) Fault!void {
        return self.putComponent(name, value, important, source, false);
    }
    fn putComponent(self: *Block, name: []const u8, value: V.Serial, important: bool, source: Source, implicit: bool) Fault!void {
        var entry = Entry.init(name, value, important);
        entry.implicit_initial = implicit;
        const found = self.lookup(name);
        if (found) |i| {
            if (source == .css_text) {
                if (self.entries[i].important and !important) return;
                self.erase(i);
            } else if (!same(name, "all") and !moveAfterCollision(self, name, i)) {
                self.entries[i] = entry;
                return;
            } else self.erase(i);
        }
        if (same(name, "all")) {
            var i: usize = 0;
            while (i < self.len) {
                const e = &self.entries[i];
                if (!excludedByAll(e.name()) and (source == .setter or important or !e.important))
                    self.erase(i)
                else
                    i += 1;
            }
        } else if (source == .css_text and !excludedByAll(name) and !important) {
            if (self.lookup("all")) |i| if (self.entries[i].important) return;
        }
        if (self.len == self.entries.len) return error.Unsupported;
        self.entries[self.len] = entry;
        self.len += 1;
    }

    fn putOne(self: *Block, name: []const u8, raw: []const u8, important: bool, source: Source) Fault!void {
        var lexical: Scan = .{ .raw = raw };
        if (try lexical.next(";!") != null) return error.Invalid;
        if (mixed(name)) |group| {
            if (token(raw, wide)) |keyword| {
                const v = V.one(keyword) catch return error.Unsupported;
                if (same(group.name, "grid")) {
                    // CSS Grid longhands are inserted in observable CSSOM order,
                    // independent of the typed shorthand projection order.
                    for (grid_declaration_order) |i| try self.put(group.members[i], v, important, source);
                } else for (group.members) |member| try self.put(member, v, important, source);
                return;
            }
            if (try self.putOrdinaryMixed(group, raw, important, source)) return;
        }
        if (same(name, "background-image")) {
            try self.put(name, try V.specifiedBackgroundImages(raw), important, source);
            return;
        }
        const value = if (same(name, "all")) blk: {
            break :blk V.one(token(raw, wide) orelse return error.Invalid) catch return error.Unsupported;
        } else if (custom(name)) blk: {
            break :blk V.one(raw) catch return error.Unsupported;
        } else switch (css.specifiedValue(name, raw)) {
            .valid => |v| v,
            .invalid => return error.Invalid,
            .unsupported => return if (!known(name)) error.Invalid else error.Unsupported,
        };
        if (shorthand(name)) |f| {
            const parts = try sizeFamily(f, value.slice());
            for (f.members, parts[0..f.members.len]) |member, part| try self.put(member, part, important, source);
        } else if (mixed(name)) |group| {
            try self.putMixed(group, value, important, source);
        } else try self.put(name, value, important, source);
    }

    fn putOrdinaryMixed(self: *Block, group: Mixed, raw: []const u8, important: bool, source: Source) Fault!bool {
        const name = group.name;
        if (raw.len == 0) return error.Invalid;
        if (token(name, "grid grid-template") != null) {
            const parts = try V.gridTemplateComponents(name, raw);
            if (same(name, "grid")) {
                for (grid_declaration_order) |i| try self.put(group.members[i], parts[i], important, source);
            } else {
                for (group.members, parts[0..group.members.len]) |member, part|
                    try self.put(member, part, important, source);
            }
            return true;
        }
        if (V.isGapPaintRule(name)) {
            if (token(name, "rule-width rule-style rule-color") != null) {
                const value = try V.gapRuleValue(name, raw, null);
                for (group.members) |member| try self.put(member, value, important, source);
            } else {
                const parts = try V.gapShorthandComponents(raw);
                for (group.members, 0..) |member, i| try self.put(member, parts[i % parts.len], important, source);
            }
            return true;
        }
        if (token(name, "animation transition") != null) {
            _ = try accepted(name, raw);
            const list = try V.timelineComponents(name, raw);
            for (group.members, list[0..group.members.len]) |member, part|
                try self.put(member, part, important, source);
            return true;
        }
        if (token(name, "place-content place-items place-self") != null) {
            // Preserve the same support/bounds policy as all other cssText setters.
            _ = try accepted(name, raw);
            const parts = try V.alignmentShorthandComponents(name, raw);
            for (group.members, parts) |member, part| try self.put(member, part, important, source);
            return true;
        }
        if (same(name, "position-try")) {
            const canonical = try accepted(name, raw);
            var scanner = @import("visual_values.zig").Tokens{ .raw = canonical.slice() };
            const first = (scanner.next() catch return error.Unsupported) orelse return error.Invalid;
            const order = token(first, "most-width most-height most-block-size most-inline-size");
            const fallbacks = if (order != null) trim(canonical.slice()[scanner.index..]) else canonical.slice();
            try self.put(group.members[0], serial(order orelse "normal"), important, source);
            try self.put(group.members[1], try accepted(group.members[1], fallbacks), important, source);
            return true;
        }
        if (same(name, "text-decoration")) {
            _ = try accepted(name, raw);
            const parts = try V.textDecorationComponents(raw);
            for (group.members, parts) |member, part| try self.put(member, part, important, source);
            return true;
        }
        if (same(name, "offset")) {
            const components = try V.offsetComponents(raw);
            for (group.members, components) |member, part| try self.put(member, part, important, source);
            return true;
        }
        if (same(name, "border-image") and same(raw, "none")) {
            for (group.members, [_][]const u8{ "none", "100%", "1", "0", "stretch" }) |member, v|
                try self.put(member, serial(v), important, source);
            return true;
        }
        if (same(name, "background-position")) {
            const xy = try V.splitBackgroundPosition(raw);
            for (group.members, xy) |member, value| try self.put(member, value, important, source);
            return true;
        }
        if (same(name, "background")) {
            const components = try parseBackground(raw);
            for (group.members, components) |member, supplied|
                try self.putComponent(member, supplied orelse serial("initial"), important, source, supplied == null);
            return true;
        }
        if (same(name, "border-radius")) {
            const v = try accepted(name, raw);
            var split: Scan = .{ .raw = v.slice() };
            const slash = try split.next("/");
            const f: Family = .{ .name = name, .members = group.members, .group = 0 };
            const horizontal = try sizeFamily(f, trim(v.slice()[0 .. slash orelse v.len]));
            const vertical = if (slash) |idx| try sizeFamily(f, trim(v.slice()[idx + 1 ..])) else horizontal;
            for (group.members, horizontal, vertical) |member, h, vert| {
                var pair = h;
                if (!equal(h.slice(), vert.slice())) try addPart(&pair, vert.slice(), " ");
                try self.put(member, pair, important, source);
            }
            return true;
        }
        if (same(name, "list-style")) {
            // The declared order can differ from the serialized order.
            // A lone none selects marker type; a second none can set image.
            var pos: ?V.Serial = null;
            var image: ?V.Serial = null;
            var style: ?V.Serial = null;
            var nones: usize = 0;
            var pieces = @import("visual_values.zig").Tokens{ .raw = raw };
            while (pieces.next() catch return error.Unsupported) |piece| {
                if (same(piece, "none")) {
                    nones += 1;
                } else if (pos == null and token(piece, "inside outside") != null) {
                    pos = try accepted("list-style-position", piece);
                } else if (V.listMarkerImage(piece, null)) |v| {
                    if (image != null) return error.Invalid;
                    image = v;
                } else |_| {
                    if (style != null) return error.Invalid;
                    style = try accepted("list-style-type", piece);
                }
            }
            if (nones > 0 and style == null) {
                style = serial("none");
                nones -= 1;
            }
            if (nones > 0 and image == null) {
                image = serial("none");
                nones -= 1;
            }
            if (nones != 0 or (pos == null and image == null and style == null)) return error.Invalid;
            for (group.members, [_]?V.Serial{ pos, image, style }) |member, val|
                try self.putComponent(member, val orelse serial("initial"), important, source, val == null);
            return true;
        }
        if (BorderGrammar.members(name) != null) {
            const parts = try V.borderShorthandParts(raw);
            for (group.members, 0..) |member, i|
                try self.put(member, parts[i % 3], important, source);
            return true;
        }
        if (same(name, "border") or same(name, "outline") or isBorderSide(name)) {
            const is_outline = same(name, "outline");
            const w = if (is_outline) "outline-width" else "border-top-width";
            const t = if (is_outline) "outline-style" else "border-top-style";
            const c = if (is_outline) "outline-color" else "border-top-color";
            var parts: [3]?V.Serial = @splat(null);
            var scanner = @import("visual_values.zig").Tokens{ .raw = raw };
            while (scanner.next() catch return error.Unsupported) |piece| {
                const idx, const val = if (accepted(t, piece)) |v| .{ @as(usize, 1), v } else |_| if (accepted(w, piece)) |v| .{ @as(usize, 0), v } else |_| .{ @as(usize, 2), try accepted(c, piece) };
                if (parts[idx] != null or token(val.slice(), wide) != null) return error.Invalid;
                parts[idx] = val;
            }
            if (parts[0] == null and parts[1] == null and parts[2] == null) return error.Invalid;
            if (same(name, "border")) {
                for (group.members[0..12], 0..) |member, i|
                    try self.put(member, parts[i / 4] orelse serial(border_default[i / 4]), important, source);
                for (group.members[12..17], [_][]const u8{ "none", "100%", "1", "0", "stretch" }) |member, v|
                    try self.put(member, serial(v), important, source);
            } else {
                for (group.members, parts, border_default) |member, val, fallback| {
                    const implicit = is_outline and val == null;
                    try self.putComponent(member, val orelse serial(if (implicit) "initial" else fallback), important, source, implicit);
                }
            }
            return true;
        }
        return false;
    }

    fn putMixed(self: *Block, group: Mixed, value: V.Serial, important: bool, source: Source) Fault!void {
        const name = group.name;
        if (same(name, "flex-flow")) {
            var p = @import("visual_values.zig").Tokens{ .raw = value.slice() };
            var direction: []const u8 = "row";
            var wrapping: V.Serial = .{};
            while (p.next() catch return error.Unsupported) |part| {
                if (token(part, "row row-reverse column column-reverse")) |t| direction = t else try addPart(&wrapping, part, " ");
            }
            try self.put("flex-direction", serial(direction), important, source);
            try self.put("flex-wrap", if (wrapping.len == 0) serial("nowrap") else try accepted("flex-wrap", wrapping.slice()), important, source);
            return;
        }
        if (same(name, "flex")) {
            var p = @import("visual_values.zig").Tokens{ .raw = value.slice() };
            for (group.members) |member| {
                const part = (p.next() catch return error.Unsupported) orelse return error.Invalid;
                try self.put(member, try accepted(member, part), important, source);
            }
            if ((p.next() catch return error.Unsupported) != null) return error.Invalid;
            return;
        }
        if (isGridPlacement(name)) {
            const pieces = try V.gridPlacementComponents(name, value.slice());
            for (group.members, pieces[0..group.members.len]) |member, part|
                try self.put(member, part, important, source);
            return;
        }
        if (same(name, "container")) {
            // CSSOM's canonical container shorthand separates the type with
            // a top-level slash. An escaped slash still belongs to a name.
            var scan: Scan = .{ .raw = value.slice() };
            const slash = try scan.next("/");
            const name_list = trim(value.slice()[0 .. slash orelse value.len]);
            const type_list = if (slash) |at| trim(value.slice()[at + 1 ..]) else "normal";
            try self.put("container-name", V.one(name_list) catch return error.Unsupported, important, source);
            try self.put("container-type", V.one(type_list) catch return error.Unsupported, important, source);
            return;
        }
        return error.Unsupported;
    }

    pub fn set(self: *Block, name_raw: []const u8, raw: []const u8, priority: []const u8) Fault!void {
        var name_buf: [max_name]u8 = undefined;
        const name = normalizedName(name_raw, &name_buf) catch |failure| if (failure == error.Invalid) return else return failure;
        if (raw.len == 0) {
            _ = try self.remove(name);
            return;
        }
        const important = if (priority.len == 0) false else if (same(priority, "important")) true else return;
        var next = self.*;
        next.putOne(name, trim(raw), important, .setter) catch |failure| if (failure == error.Invalid) return else return failure;
        self.* = next;
    }

    /// Rebuild from the ordered declaration stream. An unsupported recognized
    /// value leaves the old block untouched; certified invalid declarations
    /// are dropped in the usual CSS recovery lane.
    pub fn setText(self: *Block, raw: []const u8) Fault!void {
        if (raw.len > max_block or !std.unicode.utf8ValidateSlice(raw)) return error.Unsupported;
        var next: Block = .{};
        var stream: Scan = .{ .raw = raw };
        var at: usize = 0;
        while (at < raw.len) {
            const start = skipTrivia(raw, at) catch break;
            if (start == raw.len) break;
            if (raw[start] == '@') {
                // A top-level at-rule in a declaration list is consumed and
                // ignored as one complete token stream. A qualified block
                // under an invalid declaration does not get this recovery.
                at = skipAtRule(&stream, start) catch |failure| switch (failure) {
                    error.Invalid => break,
                    else => return failure,
                };
                stream.i = at;
                continue;
            }
            stream.i = start;
            const delimiter = stream.next(";") catch |failure| switch (failure) {
                error.Invalid => break,
                else => return failure,
            };
            const end = delimiter orelse raw.len;
            const line = trim(raw[start..end]);
            at = if (delimiter == null) raw.len else end + 1;
            var header: Scan = .{ .raw = line };
            const marker = (try header.next(":")) orelse continue;
            var name_buf: [max_name]u8 = undefined;
            const name = declarationName(line[0..marker], &name_buf) catch |failure| switch (failure) {
                error.Invalid => continue,
                else => return failure,
            };
            const value = trim(line[marker + 1 ..]);
            var tail: Scan = .{ .raw = value };
            const bang = try tail.next("!");
            const important = if (bang) |idx| declarationPriority(value[idx + 1 ..]) else false;
            if (bang != null and !important) continue;
            next.putOne(name, trim(value[0 .. bang orelse value.len]), important, .css_text) catch |failure| switch (failure) {
                error.Invalid => continue,
                else => return failure,
            };
        }
        // Chromium's parsed declaration list visits the surviving normal
        // entries first, then important, preserving order inside each bucket.
        // Direct setProperty writes retain their existing mutation order.
        var ordered: Block = .{};
        for ([_]bool{ false, true }) |priority| {
            for (next.entries[0..next.len]) |e| {
                if (e.important != priority) continue;
                ordered.entries[ordered.len] = e;
                ordered.len += 1;
            }
        }
        self.* = ordered;
    }

    fn selected(self: *const Block, name: []const u8, allow_all: bool) ?*const Entry {
        const own = self.lookup(name);
        const all = if (allow_all and !excludedByAll(name) and known(name)) self.lookup("all") else null;
        if (all) |i| {
            if (own) |j| {
                const a = self.entries[i].important;
                const b = self.entries[j].important;
                if (a == b and j > i or b and !a) return &self.entries[j];
            }
            return &self.entries[i];
        }
        return if (own) |i| &self.entries[i] else null;
    }

    const View = struct { value: V.Serial = .{}, important: bool = false };

    fn view(self: *const Block, name: []const u8, allow_all: bool) Fault!View {
        if (same(name, "all")) {
            const i = self.lookup("all") orelse return .{};
            const base = &self.entries[i];
            for (self.entries[0..self.len], 0..) |*e, j| {
                if (i == j or excludedByAll(e.name())) continue;
                if ((j > i and e.important == base.important or e.important and !base.important) and
                    (!equal(e.value.slice(), base.value.slice()) or e.important != base.important)) return .{};
            }
            return .{ .value = base.value, .important = base.important };
        }
        if (mixed(name)) |group| {
            const first = self.selected(group.members[0], allow_all) orelse return .{};
            if (!first.implicit_initial and token(first.value.slice(), wide) != null) {
                for (group.members[1..]) |member| {
                    const e = self.selected(member, allow_all) orelse return .{};
                    if (e.implicit_initial or e.important != first.important or !equal(e.value.slice(), first.value.slice())) return .{};
                }
                return .{ .value = first.value, .important = first.important };
            }
            if (same(name, "container") or same(name, "flex-flow")) {
                const second = self.selected(group.members[1], allow_all) orelse return .{};
                if (first.important != second.important or token(second.value.slice(), wide) != null) return .{};
                var pair_text = first.value;
                if (same(name, "container")) {
                    if (!same(second.value.slice(), "normal")) {
                        pair_text.add(" / ") catch return error.Unsupported;
                        pair_text.add(second.value.slice()) catch return error.Unsupported;
                    }
                } else {
                    var value: V.Serial = .{};
                    if (!same(first.value.slice(), "row") or same(second.value.slice(), "nowrap")) {
                        value.add(first.value.slice()) catch return error.Unsupported;
                    }
                    if (!same(second.value.slice(), "nowrap")) {
                        if (value.len != 0) value.add(" ") catch return error.Unsupported;
                        value.add(second.value.slice()) catch return error.Unsupported;
                    }
                    pair_text = value;
                }
                return .{ .value = pair_text, .important = first.important };
            }
            return self.mixedView(group, allow_all);
        }
        if (shorthand(name)) |f| {
            var vals: [4]*const Entry = undefined;
            for (f.members, 0..) |member, i| vals[i] = self.selected(member, allow_all) orelse return .{};
            const base = vals[0];
            var eq_all = true;
            var has_wide = false;
            for (vals[0..f.members.len]) |e| {
                if (e.important != base.important) return .{};
                if (!equal(e.value.slice(), base.value.slice())) eq_all = false;
                if (token(e.value.slice(), wide) != null) has_wide = true;
            }
            if (eq_all) return .{ .value = base.value, .important = base.important };
            if (has_wide) return .{};
            var n = f.members.len;
            if (n == 4 and equal(vals[1].value.slice(), vals[3].value.slice())) n = if (equal(vals[0].value.slice(), vals[2].value.slice())) 2 else 3;
            var text: V.Serial = .{};
            for (vals[0..n], 0..) |e, i| {
                if (i != 0) text.add(" ") catch return error.Unsupported;
                text.add(e.value.slice()) catch return error.Unsupported;
            }
            return .{ .value = text, .important = base.important };
        }
        const selected_entry = self.selected(name, allow_all) orelse return .{};
        return .{ .value = selected_entry.value, .important = selected_entry.important };
    }

    fn mixedView(self: *const Block, group: Mixed, allow_all: bool) Fault!View {
        var vals: [24]*const Entry = undefined;
        for (group.members, 0..) |member, i| vals[i] = self.selected(member, allow_all) orelse return .{};
        const important = vals[0].important;
        for (vals[0..group.members.len]) |val| {
            if (val.important != important or (!val.implicit_initial and token(val.value.slice(), wide) != null)) return .{};
        }
        const name = group.name;
        var result: V.Serial = .{};
        if (same(name, "background-position")) {
            if (vals[0].implicit_initial or vals[1].implicit_initial) return .{};
            result = try V.serializeBackgroundPosition(vals[0].value.slice(), vals[1].value.slice());
        } else if (same(name, "background")) {
            if (!vals[0].implicit_initial) try addPart(&result, vals[0].value.slice(), " ");
            if (!vals[1].implicit_initial or !vals[2].implicit_initial or !vals[3].implicit_initial) {
                const x = if (vals[1].implicit_initial) "0%" else vals[1].value.slice();
                const y = if (vals[2].implicit_initial) "0%" else vals[2].value.slice();
                const pair = (try V.joinBackgroundPosition(x, y)) orelse return .{};
                if (std.mem.indexOfScalar(u8, pair.slice(), ',') != null) return .{};
                try addPart(&result, pair.slice(), " ");
                if (!vals[3].implicit_initial) {
                    result.add(" / ") catch return error.Unsupported;
                    result.add(vals[3].value.slice()) catch return error.Unsupported;
                }
            }
            for (vals[4..group.members.len]) |v| if (!v.implicit_initial) try addPart(&result, v.value.slice(), " ");
        } else if (same(name, "border-image")) {
            for (vals[0..5], [_][]const u8{ "none", "100%", "1", "0", "stretch" }) |v, d| if (!equal(v.value.slice(), d)) return .{};
            result = serial("none");
        } else if (same(name, "list-style")) {
            for (vals[0..3]) |v| if (!v.implicit_initial) try addPart(&result, v.value.slice(), " ");
        } else if (BorderGrammar.members(name) != null) {
            const first = [3][]const u8{ vals[0].value.slice(), vals[1].value.slice(), vals[2].value.slice() };
            const second = if (group.members.len == 6)
                [3][]const u8{ vals[3].value.slice(), vals[4].value.slice(), vals[5].value.slice() }
            else
                null;
            result = try BorderSyntax.specifiedLogical(first, second);
        } else if (same(name, "border") or isBorderSide(name)) {
            const full = same(name, "border");
            if (full) {
                for (0..3) |i| {
                    for (1..4) |j| if (!equal(vals[i * 4].value.slice(), vals[i * 4 + j].value.slice())) return .{};
                }
                for (vals[12..17], [_][]const u8{ "none", "100%", "1", "0", "stretch" }) |v, d| if (!equal(v.value.slice(), d)) return .{};
            }
            for (border_default, 0..) |d, i| {
                const v = vals[i * @as(usize, if (full) 4 else 1)].value.slice();
                if (!same(v, d)) try addPart(&result, v, " ");
            }
        } else if (token(name, "animation transition") != null) {
            var inputs: [11][]const u8 = undefined;
            for (vals[0..group.members.len], 0..) |part, i| inputs[i] = part.value.slice();
            result = (try V.timelineFromComponents(name, inputs[0..group.members.len])) orelse return .{};
        } else if (token(name, "place-content place-items place-self") != null) {
            try addPart(&result, vals[0].value.slice(), " ");
            if (!equal(vals[0].value.slice(), vals[1].value.slice())) try addPart(&result, vals[1].value.slice(), " ");
        } else if (same(name, "position-try")) {
            if (!same(vals[0].value.slice(), "normal")) try addPart(&result, vals[0].value.slice(), " ");
            try addPart(&result, vals[1].value.slice(), " ");
        } else if (same(name, "text-decoration")) {
            for (vals[0..4], [_][]const u8{ "none", "auto", "solid", "currentcolor" }) |part, initial| {
                if (!same(part.value.slice(), initial)) try addPart(&result, part.value.slice(), " ");
            }
            if (result.len == 0) result = serial("none");
        } else if (same(name, "offset")) {
            var parts: [5]V.Serial = undefined;
            for (vals[0..5], 0..) |value, i| parts[i] = value.value;
            result = (try V.offsetFromComponents(parts)) orelse return .{};
        } else if (token(name, "grid grid-template") != null) {
            var parts: [6][]const u8 = undefined;
            for (vals[0..group.members.len], 0..) |v, i| parts[i] = v.value.slice();
            result = (try V.gridTemplateFromComponents(name, parts[0..group.members.len])) orelse return .{};
        } else if (V.isGapPaintRule(name)) {
            if (token(name, "rule-width rule-style rule-color") != null) {
                if (!equal(vals[0].value.slice(), vals[1].value.slice())) return .{};
                result = vals[0].value;
            } else {
                const parts = [3][]const u8{ vals[0].value.slice(), vals[1].value.slice(), vals[2].value.slice() };
                if (same(name, "rule")) {
                    for (parts, 0..) |part, i| if (!equal(part, vals[i + 3].value.slice())) return .{};
                }
                result = (try V.gapShorthandFromLonghands(parts, null)) orelse return .{};
            }
        } else if (same(name, "flex")) {
            for (vals[0..group.members.len]) |v| try addPart(&result, v.value.slice(), " ");
        } else if (isGridPlacement(name)) {
            for (vals[0..group.members.len]) |v| try addPart(&result, v.value.slice(), " / ");
            result = try V.gridPlacement(name, result.slice(), null);
        } else if (same(name, "outline")) {
            for ([_]usize{ 2, 1, 0 }) |i| if (!vals[i].implicit_initial) try addPart(&result, vals[i].value.slice(), " ");
        } else if (same(name, "border-radius")) {
            var a: [4][]const u8 = undefined;
            var b: [4][]const u8 = undefined;
            var same_axes = true;
            for (vals[0..4], 0..) |v, i| {
                var tokens = @import("visual_values.zig").Tokens{ .raw = v.value.slice() };
                a[i] = (tokens.next() catch return error.Unsupported) orelse return error.Invalid;
                b[i] = (tokens.next() catch return error.Unsupported) orelse a[i];
                if ((tokens.next() catch return error.Unsupported) != null) return error.Unsupported;
                if (!equal(a[i], b[i])) same_axes = false;
            }
            result = try compactQuad(a);
            if (!same_axes) {
                const second = try compactQuad(b);
                try addPart(&result, second.slice(), " / ");
            }
        } else return .{};
        return .{ .value = result, .important = important };
    }

    /// Resolve position within a single proven declaration block. Inherit and
    /// layer rollback cannot be resolved without a parent/cascade snapshot.
    pub fn computeBackgroundPosition(self: *const Block, context: V.LengthContext) Fault!V.Serial {
        var sides: [2][]const u8 = undefined;
        for ([_][]const u8{ "background-position-x", "background-position-y" }, &sides) |name, *side| {
            if (self.selected(name, true)) |entry| {
                const raw = entry.value.slice();
                if (entry.implicit_initial or token(raw, "initial unset") != null) {
                    side.* = "0%";
                } else if (token(raw, wide) != null) return error.Unsupported else side.* = raw;
            } else side.* = "0%";
        }
        const count: usize = if (self.selected("background-image", true)) |image| blk: {
            const raw = image.value.slice();
            if (image.implicit_initial or token(raw, "initial unset") != null) break :blk 1;
            if (token(raw, wide) != null) return error.Unsupported;
            break :blk try V.backgroundImageLayerCount(raw);
        } else 1;
        return V.computeBackgroundAxes(sides[0], sides[1], count, context);
    }

    pub fn get(self: *const Block, raw: []const u8) Fault!View {
        var bytes: [max_name]u8 = undefined;
        const name = normalizedName(raw, &bytes) catch |failure| if (failure == error.Invalid) return .{} else return failure;
        return self.view(name, true);
    }

    pub fn item(self: *const Block, idx: usize) []const u8 {
        return if (idx < self.len) self.entries[idx].name() else "";
    }

    pub fn remove(self: *Block, raw: []const u8) Fault!V.Serial {
        var bytes: [max_name]u8 = undefined;
        const name = normalizedName(raw, &bytes) catch |failure| if (failure == error.Invalid) return .{} else return failure;
        const prior = try self.view(name, false);
        const group = shorthand(name);
        var i: usize = 0;
        while (i < self.len) {
            const e = &self.entries[i];
            const owns = equal(e.name(), name) or same(name, "all") and !excludedByAll(e.name()) or
                (if (group) |f| familyMember(f, e.name()) else false) or
                (if (mixed(name)) |f| hasMember(f.members, e.name()) else false);
            if (owns) self.erase(i) else i += 1;
        }
        return prior.value;
    }

    pub fn serialize(self: *const Block, out: []u8) Fault![]const u8 {
        // Keep the established spill order when a new logical shorthand
        // could coalesce across a competing physical border declaration.
        const skip_logical_border_compaction = hasPhysicalBorder(self.entries[0..self.len]);
        // Serializing an overriding declaration after 'all' requires the
        // full exposed property registry, not the subset this adapter owns.
        if (self.lookup("all") != null and (try self.view("all", true)).value.len == 0) return error.Unsupported;
        var at: usize = 0;
        var seen: [max_entries]bool = @splat(false);
        outer: for (self.entries[0..self.len], 0..) |*e, i| {
            if (seen[i] or !e.important and self.lookup("all") != null and !same(e.name(), "all") and !excludedByAll(e.name())) continue;
            for (mixed_shorthands) |m| {
                if (skip_logical_border_compaction and BorderGrammar.members(m.name) != null) continue;
                if (!hasMember(m.members, e.name())) continue;
                const value = try self.view(m.name, false);
                if (value.value.len == 0) continue;
                var first: usize = self.len;
                var ok = true;
                for (m.members) |member| {
                    const slot = self.lookup(member) orelse {
                        ok = false;
                        break;
                    };
                    if (seen[slot]) {
                        ok = false;
                        break;
                    }
                    first = @min(first, slot);
                }
                if (!ok or first != i) continue;
                for (m.members) |member| seen[self.lookup(member).?] = true;
                try declaration(out, &at, m.name, value.value.slice(), value.important);
                continue :outer;
            }
            for (families) |f| {
                if (!familyMember(f, e.name())) continue;
                const serialized = try self.view(f.name, false);
                if (serialized.value.len == 0) continue;
                var min: usize = i;
                var max: usize = i;
                for (f.members) |member| {
                    const slot = self.lookup(member) orelse continue :outer;
                    min = @min(min, slot);
                    max = @max(max, slot);
                }
                if (min != i) continue;
                var blocked = false;
                for (self.entries[min .. max + 1]) |*between| {
                    for (families) |other| {
                        if (other.group == f.group and !equal(other.name, f.name) and familyMember(other, between.name())) blocked = true;
                    }
                }
                if (blocked) continue;
                for (f.members) |member| seen[self.lookup(member).?] = true;
                try declaration(out, &at, f.name, serialized.value.slice(), serialized.important);
                continue :outer;
            }
            try declaration(out, &at, e.name(), e.value.slice(), e.important);
        }
        return out[0..at];
    }
};

fn append(out: []u8, at: *usize, data: []const u8) Fault!void {
    if (data.len > out.len - at.*) return error.NoSpace;
    @memcpy(out[at.*..][0..data.len], data);
    at.* += data.len;
}
fn declaration(out: []u8, at: *usize, name: []const u8, text: []const u8, important: bool) Fault!void {
    if (at.* != 0) try append(out, at, " ");
    try append(out, at, name);
    try append(out, at, ": ");
    try append(out, at, text);
    if (important) try append(out, at, " !important");
    try append(out, at, ";");
}

test "declaration setter differs from duplicate declaration importance and preserves custom case" {
    var s: Block = .{};
    try s.setText("width: 20px!important; width: 1px; --Face: 'a;b'; --face: sky;");
    try std.testing.expectEqualStrings("20px", (try s.get("width")).value.slice());
    try std.testing.expectEqualStrings("'a;b'", (try s.get("--Face")).value.slice());
    try s.set("WIDTH", "4px", "");
    try std.testing.expectEqualStrings("4px", (try s.get("width")).value.slice());
    try std.testing.expect(!(try s.get("width")).important);
    try s.set("width", "pink", "");
    try std.testing.expectEqualStrings("4px", (try s.get("width")).value.slice());
    try std.testing.expectEqualStrings("sky", (try s.remove("--face")).slice());
    try std.testing.expectEqualStrings("'a;b'", (try s.get("--Face")).value.slice());
}

test "all masks only covered properties and preserves the mixed shorthand guard" {
    var s: Block = .{};
    try s.setText("margin:10px; all:revert; margin-bottom:17px; direction:rtl; --user:keep");
    try std.testing.expectEqualStrings("", (try s.get("margin")).value.slice());
    try std.testing.expectEqualStrings("", (try s.get("all")).value.slice());
    try std.testing.expectEqualStrings("revert", (try s.get("font")).value.slice());
    try std.testing.expectEqualStrings("17px", (try s.get("margin-bottom")).value.slice());
    _ = try s.remove("all");
    try std.testing.expectEqualStrings("rtl", (try s.get("direction")).value.slice());
    try std.testing.expectEqualStrings("keep", (try s.get("--user")).value.slice());
    try std.testing.expectEqualStrings("", (try s.get("margin-bottom")).value.slice());
}

test "shorthand cssText cannot move across a different logical group" {
    var s: Block = .{};
    var out: [512]u8 = undefined;
    try s.setText("margin:10px; margin-inline:10px; margin-block:10px; margin-inline-end:10px; margin-bottom:10px");
    const want = "margin-top: 10px; margin-right: 10px; margin-left: 10px; margin-inline-start: 10px; margin-block: 10px; margin-inline-end: 10px; margin-bottom: 10px;";
    try std.testing.expectEqualStrings(want, try s.serialize(&out));
}

test "inline equal-value setters relocate only physical or logical peers that could overlap" {
    var s: Block = .{};
    try s.setText("padding-top:0; padding-right:1px; padding-bottom:2px; padding-left:3px; padding-block-start:4px; padding-block-end:5px; padding-inline-start:6px; padding-inline-end:7px");
    try s.set("padding-top", "0px", "");
    try std.testing.expectEqualStrings("padding-right", s.item(0));
    try std.testing.expectEqualStrings("padding-inline-end", s.item(6));
    try std.testing.expectEqualStrings("padding-top", s.item(7));
    try s.set("padding", "0px 1px 2px 3px", "");
    try std.testing.expectEqualStrings("padding-block-start", s.item(0));
    try std.testing.expectEqualStrings("padding-top", s.item(4));
    try std.testing.expectEqualStrings("padding-left", s.item(7));
}

test "heterogeneous CSS-wide shorthands reset and remove their actual constituent slots" {
    var s: Block = .{};
    try s.set("border", "initial", "important");
    try std.testing.expectEqualStrings("initial", (try s.get("border-top-color")).value.slice());
    try std.testing.expect((try s.get("border-image-slice")).important);
    try s.set("border-top", "inherit", "");
    try std.testing.expectEqualStrings("", (try s.get("border")).value.slice());
    try std.testing.expectEqualStrings("inherit", (try s.get("border-top")).value.slice());
    _ = try s.remove("border");
    try std.testing.expectEqual(@as(usize, 0), s.len);
    try s.set("container", "Card/inline-size", "");
    try std.testing.expectEqualStrings("Card", (try s.get("container-name")).value.slice());
    try std.testing.expectEqualStrings("Card / inline-size", (try s.get("container")).value.slice());
    try s.set("flex-flow", "column wrap", "");
    try std.testing.expectEqualStrings("wrap", (try s.get("flex-wrap")).value.slice());
}

test "ordinary mixed declarations retain typed components and implicit reset provenance" {
    var s: Block = .{};
    try s.setText("border:1px solid red;background:blue;outline:blue dotted 2px;list-style:inside circle;border-radius:1px 2px / 3px 4px");
    var out: [1024]u8 = undefined;
    try std.testing.expectEqualStrings("border: 1px solid red; background: blue; outline: blue dotted 2px; list-style: inside circle; border-radius: 1px 2px / 3px 4px;", try s.serialize(&out));
    try std.testing.expectEqualStrings("initial", (try s.get("background-image")).value.slice());
    try std.testing.expectEqualStrings("2px 4px", (try s.get("border-top-right-radius")).value.slice());
    try s.set("border-top-color", "green", "");
    try std.testing.expectEqualStrings("", (try s.get("border")).value.slice());
    try std.testing.expectEqualStrings("green red red", (try s.get("border-color")).value.slice());
}

test "cssText recovery consumes whole at-rules but not following declarations" {
    var s: Block = .{};
    try s.setText("/* prefix */ color /* trivia */ : green ! /* prio */ important ; @media (width:16px) {a { color: red;}} width:5px; &.bad { width:0; } width:6px; color:red;");
    try std.testing.expectEqualStrings("green", (try s.get("color")).value.slice());
    try std.testing.expect((try s.get("color")).important);
    try std.testing.expectEqualStrings("5px", (try s.get("width")).value.slice());
}

test "background positions preserve axis slots and roll back invalid mutation" {
    var b: Block = .{};
    try b.setText("background-image:none, none; background-position:right 2rem top 20%, 12px bottom");
    try std.testing.expectEqualStrings("right 2rem, 12px", (try b.get("background-position-x")).value.slice());
    try std.testing.expectEqualStrings("top 20%, bottom", (try b.get("background-position-y")).value.slice());
    try b.set("background-position", "left right top", "");
    try std.testing.expectEqualStrings("right 2rem top 20%, 12px bottom", (try b.get("background-position")).value.slice());
    try std.testing.expectEqualStrings("calc(100% - 32px) 20%, 12px 100%", (try b.computeBackgroundPosition(.{})).slice());
    try b.set("background-position-y", "top 10px", "important");
    try std.testing.expectEqualStrings("", (try b.get("background-position")).value.slice());
    try std.testing.expectEqualStrings("calc(100% - 32px) 10px, 12px 10px", (try b.computeBackgroundPosition(.{})).slice());
}

test "background shorthand writes isolated components and resolves mixed reset axes" {
    var b: Block = .{};
    try b.setText("background:linear-gradient(red, blue) bottom right / 20px 30% repeat-x; background-position-x: 8px");
    try std.testing.expectEqualStrings("8px bottom", (try b.get("background-position")).value.slice());
    try std.testing.expectEqualStrings("8px 100%", (try b.computeBackgroundPosition(.{})).slice());
    try std.testing.expectEqualStrings("20px 30%", (try b.get("background-size")).value.slice());
    try b.setText("background: red; background-position-y: 80%");
    try std.testing.expectEqualStrings("", (try b.get("background-position")).value.slice());
    try std.testing.expectEqualStrings("0% 80%", (try b.computeBackgroundPosition(.{})).slice());
}

test "overscroll declaration shorthand preserves axis state and priority" {
    var block: Block = .{};
    try block.setText("overscroll-behavior: contain none; overscroll-behavior-inline: chain;");
    try std.testing.expectEqualStrings("contain", (try block.get("overscroll-behavior-x")).value.slice());
    try std.testing.expectEqualStrings("none", (try block.get("overscroll-behavior-y")).value.slice());
    try std.testing.expectEqualStrings("chain", (try block.get("overscroll-behavior-inline")).value.slice());
    try block.set("overscroll-behavior-x", "auto", "");
    try std.testing.expectEqualStrings("overscroll-behavior-x", block.item(2));
    try std.testing.expectEqualStrings("auto none", (try block.get("overscroll-behavior")).value.slice());
    try block.set("overscroll-behavior-y", "chain", "important");
    try std.testing.expectEqualStrings("", (try block.get("overscroll-behavior")).value.slice());
    try std.testing.expectEqualStrings("chain", (try block.get("overscroll-behavior-y")).value.slice());
    _ = try block.remove("overscroll-behavior");
    try std.testing.expectEqualStrings("chain", (try block.get("overscroll-behavior-inline")).value.slice());
}

test "place alignment atomically expands and reconstitutes both axes" {
    var decl: Block = .{};
    try decl.setText("place-content:first baseline; place-items:stretch right legacy; place-self:unsafe self-start stretch");
    try std.testing.expectEqualStrings("baseline", (try decl.get("align-content")).value.slice());
    try std.testing.expectEqualStrings("start", (try decl.get("justify-content")).value.slice());
    try std.testing.expectEqualStrings("legacy right", (try decl.get("justify-items")).value.slice());
    try std.testing.expectEqualStrings("unsafe self-start", (try decl.get("align-self")).value.slice());
    try std.testing.expectEqualStrings("stretch", (try decl.get("justify-self")).value.slice());
    try std.testing.expectEqualStrings("baseline start", (try decl.get("place-content")).value.slice());
    try decl.set("place-content", "too many values more", "");
    try std.testing.expectEqualStrings("baseline start", (try decl.get("place-content")).value.slice());
    try decl.set("align-content", "center", "important");
    try std.testing.expectEqualStrings("", (try decl.get("place-content")).value.slice());
    try decl.set("place-items", "inherit", "important");
    try std.testing.expectEqualStrings("inherit", (try decl.get("place-items")).value.slice());
    try std.testing.expect((try decl.get("justify-items")).important);
    _ = try decl.remove("place-items");
    try std.testing.expectEqualStrings("", (try decl.get("justify-items")).value.slice());
    try std.testing.expectEqualStrings("center", (try decl.get("align-content")).value.slice());
}

test "gap shorthand state projects only matching list and repeat topology" {
    var b: Block = .{};
    try b.set("rule", "5px solid red, repeat(auto, 8px dotted blue, 3px double green)", "");
    try std.testing.expectEqualStrings("repeat(auto, dotted, double)", (try b.get("row-rule-style")).value.slice()["solid, ".len..]);
    const before = (try b.get("rule")).value;
    try std.testing.expectEqualStrings("5px solid red, repeat(auto, 8px dotted blue, 3px double green)", before.slice());
    try b.set("row-rule-width", "5px, repeat(auto, 8px)", "");
    try std.testing.expectEqualStrings("", (try b.get("row-rule")).value.slice());
    try std.testing.expectEqualStrings("", (try b.get("rule")).value.slice());
    try std.testing.expectEqualStrings(before.slice(), (try b.get("column-rule")).value.slice());
    try b.set("rule-color", "red", "");
    try std.testing.expectEqualStrings("red", (try b.get("row-rule-color")).value.slice());
    try std.testing.expectEqualStrings("", (try b.get("column-rule")).value.slice());
}

test "grid shorthand transactions set only owned typed slots and can reproject them" {
    var b: Block = .{};
    try b.set("grid-auto-columns", "79px", "");
    try b.set("grid-template", "[head] \"a a\" [aside] [main] \"b b\" 1fr [end] / 10px 30px", "");
    try std.testing.expectEqualStrings("[head] auto [aside main] 1fr [end]", (try b.get("grid-template-rows")).value.slice());
    try std.testing.expectEqualStrings("\"a a\" \"b b\"", (try b.get("grid-template-areas")).value.slice());
    try std.testing.expectEqualStrings("79px", (try b.get("grid-auto-columns")).value.slice());
    try std.testing.expectEqualStrings("[head] \"a a\" [aside main] \"b b\" 1fr [end] / 10px 30px", (try b.get("grid-template")).value.slice());
    try b.set("grid", "10px / auto-flow dense 20px", "");
    try std.testing.expectEqualStrings("column dense", (try b.get("grid-auto-flow")).value.slice());
    try std.testing.expectEqualStrings("20px", (try b.get("grid-auto-columns")).value.slice());
    try std.testing.expectEqualStrings("none", (try b.get("grid-template-areas")).value.slice());
    try std.testing.expectEqualStrings("10px / auto-flow dense 20px", (try b.get("grid")).value.slice());
    try b.set("grid", "auto-flow / auto-flow", "");
    try std.testing.expectEqualStrings("column dense", (try b.get("grid-auto-flow")).value.slice());
    try b.set("grid", "none / 10px", "");
    try std.testing.expectEqualStrings("auto", (try b.get("grid-auto-columns")).value.slice());
    try std.testing.expectEqualStrings("none / 10px", (try b.get("grid")).value.slice());
    _ = try b.remove("grid-template");
    try std.testing.expectEqualStrings("", (try b.get("grid")).value.slice());
    try std.testing.expectEqualStrings("row", (try b.get("grid-auto-flow")).value.slice());
}

test "grid specified shorthand may fit when its typed expansion has no space" {
    const area_grid = "[xxxxxxx0] \"a\" [xxxxxxx1] \"a\" [xxxxxxx2] \"a\" [xxxxxxx3] \"a\" [xxxxxxx4] \"a\" [xxxxxxx5] \"a\" [xxxxxxx6] \"a\" [xxxxxxx7] \"a\" [xxxxxxx8] \"a\" [xxxxxxx9] \"a\" [xxxxxxx10] \"a\" [xxxxxxx11] \"a\" [xxxxxxx12] \"a\" [xxxxxxx13] \"a\" [xxxxxxx14] \"a\" [xxxxxxx15] \"a\"";
    const specified = V.specified("grid-template", area_grid);
    try std.testing.expect(specified == .valid);
    try std.testing.expectEqualStrings(area_grid, specified.valid.slice());
    var b: Block = .{};
    try b.set("grid-template-rows", "14px", "");
    try std.testing.expectError(error.Unsupported, b.set("grid-template", area_grid, ""));
    try std.testing.expectEqualStrings("14px", (try b.get("grid-template-rows")).value.slice());
    try std.testing.expectEqualStrings("", (try b.get("grid-template-columns")).value.slice());
}

test "Grid CSS-wide shorthand getter preserves exact same-priority keyword only" {
    var block: Block = .{};
    try block.setText("grid: inherit !important;");
    try std.testing.expectEqualStrings("inherit", (try block.get("grid")).value.slice());
    try std.testing.expect((try block.get("grid")).important);
    try std.testing.expectEqualStrings("inherit", (try block.get("grid-template")).value.slice());
    var text: [256]u8 = undefined;
    try std.testing.expectEqualStrings("grid: inherit !important;", try block.serialize(&text));
    try block.set("grid-template-columns", "inherit", "");
    try std.testing.expectEqualStrings("", (try block.get("grid")).value.slice());
    try std.testing.expectEqualStrings("", (try block.get("grid-template")).value.slice());
    try block.setText("grid: inherit; grid-template-columns: inherit !important");
    try std.testing.expectEqualStrings("grid-template-rows: inherit; grid-template-areas: inherit; grid-auto-flow: inherit; grid-auto-rows: inherit; grid-auto-columns: inherit; grid-template-columns: inherit !important;", try block.serialize(&text));
    try block.setText("grid: inherit; grid-template-columns: 10px;");
    try std.testing.expectEqualStrings("", (try block.get("grid")).value.slice());
}
