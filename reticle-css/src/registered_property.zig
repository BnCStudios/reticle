//! Custom properties that `@property` gives a type, an initial value and whether they are inherited.

const std = @import("std");
const component = @import("specified/component.zig");
const grammar = @import("properties/grammar.zig");
const media_query = @import("media_query.zig");
const rule_parser = @import("cssom/rule_parser.zig");
const specified = @import("specified/specified.zig");
const syntax_node = @import("specified/syntax.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Component = component.Component;
const Node = syntax_node.Node;

pub const Registration = struct {
    name: []const u8,
    syntax: Syntax,
    inherits: bool,
    /// Only one that can be anything may have none.
    initial: ?[]const u8,
    media_queries: []const media_query.MediaQuery = &.{},

    /// Null for a rule that says nothing, as something in it is wrong or missing.
    pub fn parse(a: Allocator, text: []const u8) Error!?Registration {
        const rule = try rule_parser.parseRule(a, text, .top, .{}) orelse return null;
        if (rule.head.kind != .property) return null;
        var syntax: ?Syntax = null;
        var inherits: ?bool = null;
        var initial: ?[]const u8 = null;
        for (rule.items) |item| {
            if (std.mem.eql(u8, item.name, "syntax")) {
                const items = try component.parse(a, item.value) orelse return null;
                if (items.len != 1 or items[0].kind != .string) return null;
                syntax = try Syntax.parse(a, items[0].text) orelse return null;
            } else if (std.mem.eql(u8, item.name, "inherits")) {
                inherits = std.ascii.eqlIgnoreCase(item.value, "true");
            } else if (std.mem.eql(u8, item.name, "initial-value")) initial = item.value;
        }
        const known = syntax orelse return null;
        if (initial) |value| {
            const items = try component.parse(a, value) orelse return null;
            if (!standsAlone(items) or !try known.accepts(a, value)) return null;
        } else if (known.alternatives.len > 0) return null;
        return .{ .name = rule.head.text, .syntax = known, .inherits = inherits orelse return null, .initial = initial };
    }

    pub fn matchesMedia(self: Registration, media: media_query.MediaContext) bool {
        for (self.media_queries) |query| if (!query.matches(media)) return false;
        return true;
    }
};

/// Whether the value is the same for every element.
fn standsAlone(items: []const Component) bool {
    for (items) |item| {
        if (!standsAlone(item.children)) return false;
        if (item.kind == .function) for ([_][]const u8{ "var", "env", "attr" }) |name| if (std.mem.eql(u8, item.text, name)) return false;
        if (item.kind != .dimension) continue;
        for ([_][]const u8{ "px", "cm", "mm", "q", "in", "pt", "pc", "deg", "rad", "grad", "turn", "s", "ms", "dpi", "dpcm", "dppx", "x" }) |unit| {
            if (std.mem.eql(u8, item.text, unit)) break;
        } else return false;
    }
    return true;
}

/// What a value has to look like (CSS Properties and Values 1, 5).
pub const Syntax = struct {
    /// None for `*`, which takes everything.
    alternatives: []const Alternative,

    const Alternative = struct {
        what: union(enum) { node: *const Node, keyword: []const u8 },
        list: enum { one, spaces, commas } = .one,
    };

    const types = std.StaticStringMap(*const Node).initComptime(.{
        .{ "<length>", syntax_node.parse("<length>") },
        .{ "<number>", syntax_node.parse("<number>") },
        .{ "<percentage>", syntax_node.parse("<percentage>") },
        .{ "<length-percentage>", syntax_node.parse("<length-percentage>") },
        .{ "<string>", syntax_node.parse("<string>") },
        .{ "<color>", syntax_node.parse("<color>") },
        .{ "<image>", syntax_node.parse("<image>") },
        .{ "<url>", syntax_node.parse("<url>") },
        .{ "<integer>", syntax_node.parse("<integer>") },
        .{ "<angle>", syntax_node.parse("<angle>") },
        .{ "<time>", syntax_node.parse("<time>") },
        .{ "<custom-ident>", syntax_node.parse("<custom-ident>") },
    });

    pub fn parse(a: Allocator, raw: []const u8) Error!?Syntax {
        const text = std.mem.trim(u8, raw, " \t\r\n\x0c");
        if (std.mem.eql(u8, text, "*")) return .{ .alternatives = &.{} };
        var out: std.ArrayList(Alternative) = .empty;
        var parts = std.mem.splitScalar(u8, text, '|');
        while (parts.next()) |part| {
            var name = std.mem.trim(u8, part, " \t\r\n\x0c");
            if (name.len == 0) return null;
            var one: Alternative = .{ .what = undefined };
            if (name[name.len - 1] == '+' or name[name.len - 1] == '#') {
                one.list = if (name[name.len - 1] == '+') .spaces else .commas;
                name = name[0 .. name.len - 1];
            }
            if (types.get(name)) |node| {
                one.what = .{ .node = node };
            } else if (std.mem.eql(u8, name, "<transform-function>") or std.mem.eql(u8, name, "<transform-list>")) {
                // A list cannot be repeated.
                if (name.len == "<transform-list>".len and one.list != .one) return null;
                one.what = .{ .keyword = name };
                if (name.len == "<transform-list>".len) one.list = .spaces;
            } else {
                const items = try component.parse(a, name) orelse return null;
                if (items.len != 1 or items[0].kind != .ident or grammar.isCssWideKeyword(items[0].text) or items[0].is("default")) return null;
                one.what = .{ .keyword = items[0].text };
            }
            try out.append(a, one);
        }
        return .{ .alternatives = out.items };
    }

    pub fn isInteger(self: Syntax) bool {
        for (self.alternatives) |one| if (one.what != .node or one.what.node != types.get("<integer>").?) return false;
        return self.alternatives.len > 0;
    }

    pub fn accepts(self: Syntax, a: Allocator, value: []const u8) Error!bool {
        if (self.alternatives.len == 0) return true;
        const items = try component.parse(a, value) orelse return false;
        for (self.alternatives) |one| if (try matches(a, one, items)) return true;
        return false;
    }

    fn matches(a: Allocator, one: Alternative, items: []const Component) Error!bool {
        if (items.len == 0 or (one.list == .one and items.len != 1)) return false;
        const step: usize = if (one.list == .commas) 2 else 1;
        if (step == 2 and items.len % 2 == 0) return false;
        for (items, 0..) |item, i| {
            if (i % step == 1) {
                if (item.kind != .comma) return false;
                continue;
            }
            const fits = switch (one.what) {
                .node => |node| try syntax_node.match(a, node, items[i .. i + 1]) != null,
                .keyword => |name| if (name[0] == '<')
                    item.kind == .function and try specified.accepts(a, "transform", item.source)
                else
                    item.kind == .ident and std.mem.eql(u8, item.text, name),
            };
            if (!fits) return false;
        }
        return true;
    }
};
