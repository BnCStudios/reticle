//! Styles of the elements of one document. Elements with the same parent style and the same
//! declarations share one, also when the document changes in between.

const std = @import("std");
const selector = @import("selector.zig");
const computed_style = @import("computed_style.zig");
const attribute_hints = @import("attribute_hints.zig");
const cascade_mod = @import("cascade.zig");
const rule_index = @import("rule_index.zig");

const Allocator = std.mem.Allocator;
const ComputedStyle = computed_style.ComputedStyle;

pub const StyleSet = struct {
    allocator: Allocator,
    cascade: rule_index.Cascade,
    /// By what the style depends on: the parent style, the matches and the element's own declarations.
    styles: std.StringHashMapUnmanaged(*Shared) = .empty,
    next_id: u64 = 0,
    pass: u64 = 0,
    used: usize = 0,
    matches: std.ArrayList(rule_index.Match) = .empty,
    key: std.ArrayList(u8) = .empty,
    hints: std.ArrayList(u8) = .empty,

    pub const Shared = struct {
        style: ComputedStyle,
        /// Never used again for another style.
        id: u64,
        last_pass: u64,
    };

    /// Styles that no element has any more are kept up to this many more than the used ones.
    const spare = 64;

    pub fn init(allocator: Allocator, cascade: rule_index.Cascade) StyleSet {
        return .{ .allocator = allocator, .cascade = cascade };
    }

    pub fn deinit(self: *StyleSet) void {
        var entries = self.styles.iterator();
        while (entries.next()) |entry| self.destroy(entry.key_ptr.*, entry.value_ptr.*);
        self.styles.deinit(self.allocator);
        self.matches.deinit(self.allocator);
        self.key.deinit(self.allocator);
        self.hints.deinit(self.allocator);
        self.cascade.deinit();
        self.* = undefined;
    }

    fn destroy(self: *StyleSet, key: []const u8, shared: *Shared) void {
        shared.style.deinit();
        self.allocator.destroy(shared);
        self.allocator.free(key);
    }

    /// Starts to style a document. Styles stay in place until the next pass.
    pub fn beginPass(self: *StyleSet) Allocator.Error!void {
        if (self.styles.count() > 2 * self.used + spare) try self.dropUnused();
        self.pass += 1;
        self.used = 0;
    }

    fn dropUnused(self: *StyleSet) Allocator.Error!void {
        var kept: std.StringHashMapUnmanaged(*Shared) = .empty;
        try kept.ensureTotalCapacity(self.allocator, @intCast(self.used));
        var entries = self.styles.iterator();
        while (entries.next()) |entry| {
            if (entry.value_ptr.*.last_pass == self.pass) {
                kept.putAssumeCapacity(entry.key_ptr.*, entry.value_ptr.*);
            } else self.destroy(entry.key_ptr.*, entry.value_ptr.*);
        }
        self.styles.deinit(self.allocator);
        self.styles = kept;
    }

    pub fn styleOf(
        self: *StyleSet,
        elements: []const selector.Element,
        index: usize,
        ancestors: ?*const selector.AncestorFilter,
        inline_style: ?[]const u8,
        parent: ?*const Shared,
    ) Allocator.Error!*const Shared {
        const a = self.allocator;
        try self.cascade.match(a, &self.matches, elements, index, null, ancestors, &.{});
        self.hints.clearRetainingCapacity();
        try attribute_hints.write(a, &self.hints, elements, index);
        return self.sharedStyle(inline_style, parent, .of(elements, index));
    }

    /// The style of a pseudo-element of an element with the style `owner`, or null without a rule for it.
    pub fn pseudoStyleOf(
        self: *StyleSet,
        elements: []const selector.Element,
        index: usize,
        which: selector.PseudoElement,
        ancestors: ?*const selector.AncestorFilter,
        owner: *const Shared,
    ) Allocator.Error!?*const Shared {
        if (!self.cascade.pseudo_elements.contains(which)) return null;
        try self.cascade.match(self.allocator, &self.matches, elements, index, which, ancestors, &.{});
        if (self.matches.items.len == 0) return null;
        self.hints.clearRetainingCapacity();
        return try self.sharedStyle(null, owner, .ordinary);
    }

    /// The style that follows from `matches` and `hints`.
    fn sharedStyle(self: *StyleSet, inline_style: ?[]const u8, parent: ?*const Shared, role: cascade_mod.Role) Allocator.Error!*const Shared {
        const a = self.allocator;
        self.key.clearRetainingCapacity();
        try self.key.append(a, @backingInt(role));
        const parent_id: u64 = if (parent) |p| p.id else std.math.maxInt(u64);
        try self.key.appendSlice(a, std.mem.asBytes(&parent_id));
        try self.key.appendSlice(a, std.mem.asBytes(&self.matches.items.len));
        for (self.matches.items) |m| {
            try self.key.appendSlice(a, std.mem.asBytes(&m.selector));
            // One more than the proximity, so that zero says that there is none.
            const proximity: u32 = if (m.scope_proximity) |p| p +| 1 else 0;
            try self.key.appendSlice(a, std.mem.asBytes(&proximity));
        }
        try self.key.appendSlice(a, std.mem.asBytes(&self.hints.items.len));
        try self.key.appendSlice(a, self.hints.items);
        if (inline_style) |text| try self.key.appendSlice(a, text);

        const known = try self.styles.getOrPutAdapted(a, self.key.items, std.hash_map.StringContext{});
        if (!known.found_existing) {
            errdefer self.styles.removeByPtr(known.key_ptr);
            // The entry needs a key that can be compared if this fails.
            known.key_ptr.* = "";
            const key = try a.dupe(u8, self.key.items);
            errdefer a.free(key);
            const shared = try a.create(Shared);
            errdefer a.destroy(shared);
            shared.* = .{
                .style = try cascade_mod.computeStyle(a, &self.cascade, self.matches.items, .{ .text = inline_style, .hints = self.hints.items }, if (parent) |p| &p.style else null, role),
                .id = self.next_id,
                .last_pass = 0,
            };
            self.next_id += 1;
            known.key_ptr.* = key;
            known.value_ptr.* = shared;
        }
        const shared = known.value_ptr.*;
        if (shared.last_pass != self.pass) {
            shared.last_pass = self.pass;
            self.used += 1;
        }
        return shared;
    }
};
