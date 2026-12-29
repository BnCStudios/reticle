//! What a module asks for and offers, as its `import` and `export` declarations say.

const std = @import("std");

/// The variable that holds what `export default` gave.
pub const default_name = "*default*";

pub const Attribute = struct { key: []const u8, value: []const u8 };

pub const Request = struct {
    specifier: []const u8,
    attributes: []const Attribute = &.{},

    pub fn eql(a: Request, b: Request) bool {
        if (!std.mem.eql(u8, a.specifier, b.specifier) or a.attributes.len != b.attributes.len) return false;
        for (a.attributes) |x| {
            const y = find(b.attributes, x.key) orelse return false;
            if (!std.mem.eql(u8, x.value, y)) return false;
        }
        return true;
    }

    /// The value of the attribute `type`, the only one there is.
    pub fn kind(self: Request) ?[]const u8 {
        return find(self.attributes, "type");
    }

    pub fn isSupported(self: Request) bool {
        for (self.attributes) |a| if (!std.mem.eql(u8, a.key, "type")) return false;
        return true;
    }
};

pub fn find(attributes: []const Attribute, key: []const u8) ?[]const u8 {
    for (attributes) |a| if (std.mem.eql(u8, a.key, key)) return a.value;
    return null;
}

/// What is taken from another module: one of its exports, or its namespace when
/// there is no name.
pub const Source = struct { request: u32, name: ?[]const u8 };

pub const Import = struct { from: Source, local: []const u8 };

pub const Export = struct {
    name: []const u8,
    what: union(enum) { local: []const u8, other: Source },
};

pub const Entries = struct {
    requests: []const Request = &.{},
    imports: []const Import = &.{},
    exports: []const Export = &.{},
    /// Requests of `export * from`.
    stars: []const u32 = &.{},
    /// Has an `await` outside functions.
    is_async: bool = false,

    /// A copy that shares no memory with this.
    pub fn clone(self: Entries, alloc: std.mem.Allocator) std.mem.Allocator.Error!Entries {
        return try copy(Entries, alloc, self);
    }
};

fn copy(comptime T: type, alloc: std.mem.Allocator, from: T) std.mem.Allocator.Error!T {
    if (T == []const u8) return try alloc.dupe(u8, from);
    switch (@typeInfo(T)) {
        .pointer => |p| {
            const to = try alloc.alloc(p.child, from.len);
            for (to, from) |*dst, src| dst.* = try copy(p.child, alloc, src);
            return to;
        },
        .optional => |o| return if (from) |x| try copy(o.child, alloc, x) else null,
        .@"struct" => {
            var to = from;
            inline for (comptime std.meta.fieldNames(T)) |name| {
                @field(to, name) = try copy(@FieldType(T, name), alloc, @field(from, name));
            }
            return to;
        },
        .@"union" => switch (from) {
            inline else => |x, tag| return @unionInit(T, @tagName(tag), try copy(@TypeOf(x), alloc, x)),
        },
        else => return from,
    }
}
