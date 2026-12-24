const std = @import("std");
const value = @import("../value.zig");

const Value = value.Value;

pub const Binding = struct {
    name: []const u8,
    val: Value,
    is_const: bool = false,
    /// Assigning to this constant is an error only in strict code.
    is_silent: bool = false,
    /// A property of the global object rather than a declared variable.
    is_deletable: bool = false,
    /// Declared by `let`, `const` or `class`, but not defined yet.
    is_uninit: bool = false,
};

pub const Env = struct {
    parent: ?*Env = null,
    bindings: std.ArrayListUnmanaged(Binding) = .empty,

    pub fn define(self: *Env, alloc: std.mem.Allocator, name: []const u8, val: Value, is_const: bool) !void {
        const owned = if (self.findOwn(name)) |b| b.name else try alloc.dupe(u8, name);
        try self.defineKept(alloc, owned, val, is_const);
    }

    /// `define` for a name that lives as long as this, as those in compiled code do.
    pub fn defineKept(self: *Env, alloc: std.mem.Allocator, name: []const u8, val: Value, is_const: bool) !void {
        for (self.bindings.items) |*b| {
            if (std.mem.eql(u8, b.name, name)) {
                b.val = val;
                b.is_const = is_const;
                b.is_deletable = false;
                b.is_uninit = false;
                return;
            }
        }
        try self.bindings.append(alloc, .{ .name = name, .val = val, .is_const = is_const });
    }

    /// Define what script sees as a property of the global object.
    pub fn defineDeletable(self: *Env, alloc: std.mem.Allocator, name: []const u8, val: Value) !void {
        try self.define(alloc, name, val, false);
        self.findOwn(name).?.is_deletable = true;
    }

    /// Declare a variable that cannot be used until it is defined.
    pub fn declareUninit(self: *Env, alloc: std.mem.Allocator, name: []const u8) !void {
        if (self.findOwn(name)) |b| {
            b.* = .{ .name = b.name, .val = .undefined, .is_uninit = true };
        } else {
            try self.bindings.append(alloc, .{ .name = name, .val = .undefined, .is_uninit = true });
        }
    }

    pub fn remove(self: *Env, name: []const u8) void {
        for (self.bindings.items, 0..) |b, i| {
            if (!std.mem.eql(u8, b.name, name)) continue;
            _ = self.bindings.orderedRemove(i);
            return;
        }
    }

    pub fn get(self: *const Env, name: []const u8) ?Value {
        var cur: ?*const Env = self;
        while (cur) |e| {
            for (e.bindings.items) |b| {
                if (std.mem.eql(u8, b.name, name)) return b.val;
            }
            cur = e.parent;
        }
        return null;
    }

    pub fn find(self: *Env, name: []const u8) ?*Binding {
        var cur: ?*Env = self;
        while (cur) |e| : (cur = e.parent) {
            if (e.findOwn(name)) |b| return b;
        }
        return null;
    }

    /// How many names `find` looks at.
    pub fn searchLength(self: *const Env, name: []const u8) usize {
        var count: usize = 0;
        var cur: ?*const Env = self;
        while (cur) |e| : (cur = e.parent) {
            for (e.bindings.items, 1..) |b, n| {
                if (std.mem.eql(u8, b.name, name)) return count + n;
            }
            count += e.bindings.items.len;
        }
        return count;
    }

    pub fn findOwn(self: *Env, name: []const u8) ?*Binding {
        for (self.bindings.items) |*b| {
            if (std.mem.eql(u8, b.name, name)) return b;
        }
        return null;
    }

    pub fn set(self: *Env, name: []const u8, val: Value) enum { ok, not_found, is_uninit, is_const_err, is_silent_const } {
        const b = self.find(name) orelse return .not_found;
        if (b.is_uninit) return .is_uninit;
        if (b.is_const) return if (b.is_silent) .is_silent_const else .is_const_err;
        b.val = val;
        return .ok;
    }
};
