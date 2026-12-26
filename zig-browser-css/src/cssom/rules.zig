//! The rules of a style sheet as scripts see them, and their text.

const std = @import("std");
const block = @import("../specified/block.zig");
const component = @import("../specified/component.zig");
const conditions = @import("conditions.zig");
const serialize = @import("../serialize.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;

pub const Kind = enum {
    style,
    /// Declarations that stand after a rule of the same block, or in a group in a style rule.
    declarations,
    import,
    namespace,
    media,
    supports,
    container,
    layer_block,
    layer_statement,
    scope,
    starting_style,
    keyframes,
    keyframe,
    font_face,
    font_feature_values,
    /// `@styleset` and the like in `@font-feature-values`.
    feature_names,
    font_palette_values,
    page,
    /// `@top-left` and the like in `@page`.
    margin,
    property,
    counter_style,
    position_try,
    view_transition,

    /// Whether it has other rules between its braces, each on a line.
    pub fn isGroup(self: Kind) bool {
        return switch (self) {
            .media, .supports, .container, .layer_block, .scope, .starting_style => true,
            else => false,
        };
    }

    /// Whether what it declares are descriptors and not properties.
    pub fn hasDescriptors(self: Kind) bool {
        return switch (self) {
            .font_face, .font_palette_values, .property, .counter_style, .view_transition, .feature_names => true,
            else => false,
        };
    }
};

/// What a rule says before its block.
pub const Head = struct {
    kind: Kind,
    /// The selectors, the name, the keys of a keyframe, the condition, or the address of an import
    /// or a namespace.
    text: []const u8 = "",
    /// The name of a container, or the prefix of a namespace.
    name: []const u8 = "",
    /// Media queries, or the names of layers.
    list: []const []const u8 = &.{},
    /// The layer of an import. Empty for one without a name.
    layer: ?[]const u8 = null,
    supports: ?[]const u8 = null,
    scope_start: ?[]const u8 = null,
    scope_end: ?[]const u8 = null,
    has_vendor_name: bool = false,

    /// The condition of a group.
    pub fn condition(self: Head, a: Allocator) Error![]const u8 {
        if (self.kind == .media) return std.mem.join(a, ", ", self.list);
        const space = if (self.name.len > 0 and self.text.len > 0) " " else "";
        return std.mem.concat(a, u8, &.{ self.name, space, self.text });
    }
};

pub const Rule = struct {
    head: Head,
    items: []const block.Item = &.{},
    rules: []const Rule = &.{},
};

pub const How = enum {
    /// As scripts read it.
    shown,
    /// So that it sets the same when it is parsed again.
    effective,
};

/// The text of a rule. `inner` has the texts of the rules in it.
pub fn text(a: Allocator, head: Head, items: []const block.Item, inner: []const []const u8, how: How) Error![]const u8 {
    const declared = if (how == .effective and try block.hasBrokenShorthand(a, items)) try block.effective(a, items) else try block.serialize(a, items);
    var out: std.ArrayList(u8) = .empty;
    switch (head.kind) {
        .style => {
            try out.appendSlice(a, head.text);
            if (inner.len == 0) {
                try inBraces(a, &out, declared);
            } else {
                try out.appendSlice(a, " {\n");
                if (declared.len > 0) try out.print(a, "  {s}\n", .{declared});
                try lines(a, &out, inner);
            }
        },
        .declarations => return declared,
        .import => {
            try out.appendSlice(a, "@import ");
            try address(a, &out, head.text);
            if (head.layer) |layer| if (layer.len > 0) try out.print(a, " layer({s})", .{layer}) else try out.appendSlice(a, " layer");
            if (head.supports) |condition| try out.print(a, " supports({s})", .{condition});
            if (head.list.len > 0) try out.print(a, " {s}", .{try std.mem.join(a, ", ", head.list)});
            try out.append(a, ';');
        },
        .namespace => {
            try out.appendSlice(a, "@namespace ");
            if (head.name.len > 0) {
                try component.appendIdent(a, &out, head.name);
                try out.append(a, ' ');
            }
            try address(a, &out, head.text);
            try out.append(a, ';');
        },
        .layer_statement => try out.print(a, "@layer {s};", .{try std.mem.join(a, ", ", head.list)}),
        .media, .supports, .container => {
            try out.print(a, "@{s} {s} {{\n", .{ @tagName(head.kind), try head.condition(a) });
            try lines(a, &out, inner);
        },
        .layer_block => {
            try out.appendSlice(a, "@layer ");
            if (head.text.len > 0) try out.print(a, "{s} ", .{head.text});
            try out.appendSlice(a, "{\n");
            try lines(a, &out, inner);
        },
        .scope => {
            try out.appendSlice(a, "@scope ");
            if (head.scope_start) |start| try out.print(a, "({s}) ", .{start});
            if (head.scope_end) |end| try out.print(a, "to ({s}) ", .{end});
            try out.appendSlice(a, "{\n");
            try lines(a, &out, inner);
        },
        .starting_style => {
            try out.appendSlice(a, "@starting-style {\n");
            try lines(a, &out, inner);
        },
        .keyframes => {
            try out.appendSlice(a, if (head.has_vendor_name) "@-webkit-keyframes " else "@keyframes ");
            try component.appendIdent(a, &out, head.text);
            try out.appendSlice(a, " { \n");
            try lines(a, &out, inner);
        },
        .keyframe => {
            try out.appendSlice(a, head.text);
            try inBraces(a, &out, declared);
        },
        .page, .font_feature_values => {
            try out.appendSlice(a, if (head.kind == .page) "@page" else "@font-feature-values");
            if (head.text.len > 0) try out.print(a, " {s}", .{head.text});
            var all: std.ArrayList([]const u8) = .empty;
            if (declared.len > 0) try all.append(a, declared);
            try all.appendSlice(a, inner);
            try inBraces(a, &out, try std.mem.join(a, " ", all.items));
        },
        .margin, .feature_names => {
            try out.print(a, "@{s}", .{head.text});
            try inBraces(a, &out, declared);
        },
        .font_face, .view_transition => {
            try out.appendSlice(a, if (head.kind == .font_face) "@font-face" else "@view-transition");
            try inBraces(a, &out, declared);
        },
        .property, .counter_style, .position_try, .font_palette_values => {
            try out.appendSlice(a, switch (head.kind) {
                .property => "@property ",
                .counter_style => "@counter-style ",
                .position_try => "@position-try ",
                else => "@font-palette-values ",
            });
            try component.appendIdent(a, &out, head.text);
            try inBraces(a, &out, declared);
        },
    }
    return out.items;
}

fn inBraces(a: Allocator, out: *std.ArrayList(u8), declared: []const u8) Error!void {
    try out.appendSlice(a, " { ");
    if (declared.len > 0) try out.print(a, "{s} ", .{declared});
    try out.append(a, '}');
}

fn lines(a: Allocator, out: *std.ArrayList(u8), inner: []const []const u8) Error!void {
    for (inner) |one| try out.print(a, "  {s}\n", .{one});
    try out.append(a, '}');
}

fn address(a: Allocator, out: *std.ArrayList(u8), url: []const u8) Error!void {
    try out.appendSlice(a, "url(");
    try serialize.appendString(a, out, url);
    try out.append(a, ')');
}

/// The text of a rule and all that is in it.
pub fn fullText(a: Allocator, rule: Rule, how: How) Error![]const u8 {
    const inner = try a.alloc([]const u8, rule.rules.len);
    for (inner, rule.rules) |*one, below| one.* = try fullText(a, below, how);
    return text(a, rule.head, rule.items, inner, how);
}
