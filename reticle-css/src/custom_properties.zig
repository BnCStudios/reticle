//! The custom properties of one element. Each can be made of others, and a length with a type is in the units of the
//! font, which can come from a custom property itself. So all are nodes of a graph, and those that are part of
//! themselves have no value (CSS Variables 1, 2.3, and CSS Properties and Values 1, 3.3).

const std = @import("std");
const cascade_mod = @import("cascade.zig");
const component = @import("specified/component.zig");
const computed_math = @import("computed_math.zig");
const computed_style = @import("computed_style.zig");
const computed_values = @import("computed_values.zig");
const length_value = @import("length_value.zig");
const rule_index = @import("rule_index.zig");
const variables = @import("variables.zig");
const Registration = @import("registered_property.zig").Registration;

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const ComputedStyle = computed_style.ComputedStyle;
const Declared = cascade_mod.Declared;
const Measure = computed_math.Measure;
const keywordOf = cascade_mod.keywordOf;

/// The other properties in the graph, as far as a font follows from them: the size, what else chooses it, and the
/// height of its lines.
const of_font = [_][]const u8{ "font-size", "font-family", "font-weight", "font-style", "line-height" };

const Node = struct {
    name: []const u8,
    /// With variables. Empty for a property of the font without any.
    text: []const u8 = "",
    is_custom: bool,
    registration: ?*const Registration = null,
    references: std.ArrayList(variables.Reference) = .empty,
    /// The reference to look at next.
    next: usize = 0,
    /// When it was found, from one on.
    found: usize = 0,
    /// The first found one of those that it is known to lead back to.
    earliest: usize = 0,
    /// Whether it may still turn out to be in a cycle with an earlier one.
    is_open: bool = false,
    refers_to_itself: bool = false,
    /// Set for one with a type once its value is known but for the units.
    parsed: ?Parsed = null,

    const Parsed = struct { text: []const u8, items: []const component.Component, measure: Measure };
};

pub const Resolver = struct {
    /// Of the style.
    aa: Allocator,
    /// For what is not needed after the style is done.
    sa: Allocator,
    result: *ComputedStyle,
    parent: ?*const ComputedStyle,
    cascade: *const rule_index.Cascade,
    /// By property. One of the font that is in a cycle is unset here.
    winners: *std.StringHashMapUnmanaged(Declared),
    rollback: *cascade_mod.Rollback,
    /// The values that are known, without variables.
    values: std.StringHashMap([]const u8),
    nodes: std.ArrayList(Node) = .empty,
    places: std.StringHashMapUnmanaged(usize) = .empty,
    /// From the first node to the one that is looked at.
    path: std.ArrayList(usize) = .empty,
    open: std.ArrayList(usize) = .empty,
    found: usize = 0,
    units: std.EnumMap(Measure, length_value.LengthContext) = .{},

    /// Gives the style its custom properties: those of the parent, what this element says of them, and the initial
    /// values of those that `@property` defines.
    pub fn settle(self: *Resolver) Error!void {
        try self.reserve();
        if (self.parent) |parent| {
            var inherited = parent.custom_props.iterator();
            while (inherited.next()) |entry| {
                if (self.cascade.registered.get(entry.key_ptr.*)) |r| if (!r.inherits) continue;
                try self.give(entry.key_ptr.*, entry.value_ptr.*);
            }
        }
        var has_types = false;
        var each = self.winners.iterator();
        while (each.next()) |entry| {
            const name = entry.key_ptr.*;
            if (!std.mem.startsWith(u8, name, "--")) continue;
            const text = (try self.rolledBack(entry.value_ptr.*)).text();
            const registration = self.cascade.registered.get(name);
            if (keywordOf(text)) |keyword| {
                const of_parent = keyword == .inherit or (keyword == .unset and (if (registration) |r| r.inherits else true));
                try self.give(name, if (of_parent) self.inheritedValue(name) else null);
                continue;
            }
            has_types = has_types or isTyped(registration);
            _ = self.values.remove(name);
            try self.add(.{ .name = name, .text = text, .is_custom = true, .registration = registration });
        }
        var definitions = self.cascade.registered.iterator();
        while (definitions.next()) |entry| {
            const name = entry.key_ptr.*;
            if (!self.values.contains(name) and !self.places.contains(name)) try self.give(name, entry.value_ptr.*.initial);
        }

        const customs = self.nodes.items.len;
        if (has_types) for (of_font) |name| {
            const declared: ?Declared = if (self.winners.get(name)) |winner| try self.rolledBack(winner) else null;
            const text = if (declared) |d| (if (d.setting.has_var) d.text() else "") else "";
            try self.add(.{ .name = name, .text = text, .is_custom = false });
        };
        for (0..customs) |i| try self.visit(i);

        // The style outlives the rest, so it has room for those with a value and no more.
        try self.result.custom_props.ensureTotalCapacity(self.aa, self.values.count());
        var known = self.values.iterator();
        while (known.next()) |entry| self.result.custom_props.putAssumeCapacityNoClobber(entry.key_ptr.*, entry.value_ptr.*);
    }

    /// Makes room for all at once. What comes out of one hash map in its order piles up in a smaller one, so a map that
    /// grows meanwhile takes quadratic time.
    fn reserve(self: *Resolver) Error!void {
        var declared: u32 = 0;
        var names = self.winners.keyIterator();
        while (names.next()) |name| declared += @intFromBool(std.mem.startsWith(u8, name.*, "--"));
        var before: u32 = if (self.parent) |parent| parent.custom_props.count() else 0;
        // Most parents have those that `@property` defines already. One outside of a shadow tree can have others.
        var definitions = self.cascade.registered.iterator();
        while (definitions.next()) |entry| {
            before += @intFromBool(entry.value_ptr.*.initial != null and self.inheritedValue(entry.key_ptr.*) == null);
        }
        try self.values.ensureTotalCapacity(before + declared);
        if (declared == 0) return;
        const most = declared + @as(u32, of_font.len);
        try self.places.ensureTotalCapacity(self.sa, most);
        try self.nodes.ensureTotalCapacity(self.sa, most);
    }

    fn add(self: *Resolver, new: Node) Error!void {
        var node = new;
        try variables.appendReferences(self.sa, &node.references, node.text, self.cascade.limits);
        if (!node.is_custom) for (computedBefore(node.name)) |name| try self.refer(&node, name);
        try self.places.put(self.sa, node.name, self.nodes.items.len);
        try self.nodes.append(self.sa, node);
    }

    fn refer(self: *Resolver, node: *Node, name: []const u8) Error!void {
        try node.references.append(self.sa, .{ .name = name, .after = node.references.items.len + 1 });
    }

    /// The family changes what the keywords for sizes are, and the lines follow the size.
    fn computedBefore(name: []const u8) []const []const u8 {
        if (std.mem.eql(u8, name, "font-size")) return &.{"font-family"};
        return if (std.mem.eql(u8, name, "line-height")) &.{"font-size"} else &.{};
    }

    fn rolledBack(self: *Resolver, winner: Declared) Error!Declared {
        var declared = winner;
        while (keywordOf(declared.text())) |keyword| {
            if (keyword != .revert and keyword != .revert_layer) break;
            declared = try self.rollback.before(declared, keyword) orelse .{ .setting = &cascade_mod.unset_setting, .key = declared.key };
        }
        return declared;
    }

    fn inheritedValue(self: *const Resolver, name: []const u8) ?[]const u8 {
        return if (self.parent) |parent| parent.custom_props.get(name) else null;
    }

    fn give(self: *Resolver, name: []const u8, value: ?[]const u8) Error!void {
        const text = value orelse {
            _ = self.values.remove(name);
            return;
        };
        try self.values.put(try self.aa.dupe(u8, name), try self.aa.dupe(u8, text));
    }

    /// Finds the values of `first` and of all that it needs (Tarjan's algorithm). A style sheet decides how long the
    /// path is, so it is not on the stack.
    fn visit(self: *Resolver, first: usize) Error!void {
        if (self.nodes.items[first].found > 0) return;
        try self.enter(first);
        while (self.path.items.len > 0) {
            const at = self.path.items[self.path.items.len - 1];
            const node = &self.nodes.items[at];
            if (node.next < node.references.items.len) {
                const reference = node.references.items[node.next];
                if (self.places.get(reference.name)) |target| {
                    const other = &self.nodes.items[target];
                    if (other.found == 0) {
                        // This reference is looked at again when that is known.
                        try self.enter(target);
                        continue;
                    }
                    if (other.is_open) {
                        node.earliest = @min(node.earliest, other.earliest);
                        node.refers_to_itself = node.refers_to_itself or target == at;
                    }
                }
                node.next = if (self.values.contains(reference.name)) reference.after else node.next + 1;
                continue;
            }
            if (isTyped(node.registration) and node.parsed == null and !self.isInCycle(at) and try self.parseTyped(node)) continue;
            _ = self.path.pop();
            if (node.earliest == node.found) try self.close(at);
        }
    }

    fn enter(self: *Resolver, at: usize) Error!void {
        self.found += 1;
        const node = &self.nodes.items[at];
        node.found = self.found;
        node.earliest = self.found;
        node.is_open = true;
        try self.open.append(self.sa, at);
        try self.path.append(self.sa, at);
    }

    /// Of a node with nothing left to look at.
    fn isInCycle(self: *const Resolver, at: usize) bool {
        const node = &self.nodes.items[at];
        return node.refers_to_itself or node.earliest != node.found or self.open.items[self.open.items.len - 1] != at;
    }

    /// Whether the value has units that need something else first.
    fn parseTyped(self: *Resolver, node: *Node) Error!bool {
        const text = try self.withoutVariables(node.text) orelse return false;
        if (!try node.registration.?.syntax.accepts(self.sa, text)) return false;
        const items = try component.parse(self.sa, text) orelse return false;
        const measure = computed_math.measureOf(items, self.parent == null);
        node.parsed = .{ .text = text, .items = items, .measure = measure };
        const needed: []const []const u8 = switch (measure) {
            .nothing => &.{},
            .font_size => of_font[0..1],
            .glyphs => of_font[0..4],
            .line => &of_font,
        };
        for (needed) |name| try self.refer(node, name);
        return needed.len > 0;
    }

    /// Gives values to a node and those after it, which are a cycle when there are any.
    fn close(self: *Resolver, at: usize) Error!void {
        const in_cycle = self.isInCycle(at);
        while (true) {
            const last = self.open.pop().?;
            const node = &self.nodes.items[last];
            node.is_open = false;
            if (node.is_custom) {
                try self.give(node.name, if (in_cycle) self.valueWithout(node) else try self.valueOf(node));
            } else if (in_cycle) if (self.winners.getPtr(node.name)) |winner| {
                winner.setting = &cascade_mod.unset_setting;
            };
            if (last == at) return;
        }
    }

    fn valueOf(self: *Resolver, node: *const Node) Error!?[]const u8 {
        if (!isTyped(node.registration)) return try self.withoutVariables(node.text) orelse self.valueWithout(node);
        const parsed = node.parsed orelse return self.valueWithout(node);
        return try computed_math.absolute(self.sa, parsed.text, parsed.items, node.registration.?.syntax.isInteger(), try self.unitsFor(parsed.measure));
    }

    /// The value of one whose own is not valid. Without a definition it has none.
    fn valueWithout(self: *const Resolver, node: *const Node) ?[]const u8 {
        const r = node.registration orelse return null;
        return (if (r.inherits) self.inheritedValue(node.name) else null) orelse r.initial;
    }

    fn withoutVariables(self: *Resolver, text: []const u8) Error!?[]const u8 {
        return variables.resolveVars(self.sa, text, &self.values, self.cascade.limits) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => null,
        };
    }

    /// The units of this element. The properties of the font that `measure` needs must have their variables.
    fn unitsFor(self: *Resolver, measure: Measure) Error!length_value.LengthContext {
        if (self.units.get(measure)) |known| return known;
        const media = self.cascade.media;
        const units = if (measure != .nothing)
            try self.unitsOfFont(measure)
        else if (self.parent) |parent|
            computed_values.unitsOf(parent, parent, media, false)
        else
            length_value.LengthContext{ .viewport_width = media.viewport_width, .viewport_height = media.viewport_height };
        self.units.put(measure, units);
        return units;
    }

    /// What the properties of the font alone make of a style like this one.
    fn unitsOfFont(self: *Resolver, measure: Measure) Error!length_value.LengthContext {
        const media = self.cascade.media;
        var style: ComputedStyle = .init(self.sa);
        style.color_scheme = media.color_scheme;
        const a = style.arena.allocator();
        const names = if (measure == .line) &of_font else of_font[0..4];
        if (self.parent) |parent| for (names) |name| {
            if (parent.properties.get(name)) |value| try style.properties.put(a, name, value);
        };
        const inherited_size = style.properties.get("font-size");
        var settling: cascade_mod.Settling = .{
            .aa = a,
            .scratch = self.sa,
            .rollback = self.rollback,
            .result = &style,
            .parent = self.parent,
            .vars = &self.values,
            .limits = self.cascade.limits,
        };
        for (names) |name| if (self.winners.get(name)) |winner| try settling.settle(name, winner);
        try computed_values.finish(a, &style, .{ .parent = self.parent, .font_size = inherited_size, .role = .ordinary }, .{ .scratch = self.sa, .names = settling.functions.items }, media);
        return computed_values.unitsOf(&style, self.parent, media, measure != .font_size);
    }
};

fn isTyped(registration: ?*const Registration) bool {
    return if (registration) |r| r.syntax.alternatives.len > 0 else false;
}
