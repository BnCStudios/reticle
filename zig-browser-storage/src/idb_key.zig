const std = @import("std");
const idb_types = @import("idb_types.zig");

const IdbError = idb_types.IdbError;

pub const max_key_depth: usize = 8;

/// W3C IndexedDB typed key with total ordering: `number < string < binary < array`.
pub const IdbKey = union(enum) {
    number: f64,
    string: []const u8,
    binary: []const u8,
    array: []const IdbKey,

    pub fn validate(self: IdbKey) IdbError!void {
        return self.validateDepth(0);
    }

    fn validateDepth(self: IdbKey, depth: usize) IdbError!void {
        if (depth > max_key_depth) return error.DataError;
        switch (self) {
            .number => |n| {
                if (std.math.isNan(n)) return error.DataError;
            },
            .string, .binary => {},
            .array => |items| {
                for (items) |item| {
                    try item.validateDepth(depth + 1);
                }
            },
        }
    }

    fn typeRank(self: IdbKey) u8 {
        return switch (self) {
            .number => 0,
            .string => 1,
            .binary => 2,
            .array => 3,
        };
    }

    pub fn compare(a: IdbKey, b: IdbKey) std.math.Order {
        const ra = a.typeRank();
        const rb = b.typeRank();
        if (ra != rb) return std.math.order(ra, rb);
        return switch (a) {
            .number => |na| blk: {
                const nb = b.number;
                if (na < nb) break :blk .lt;
                if (na > nb) break :blk .gt;
                break :blk .eq;
            },
            .string => |sa| std.mem.order(u8, sa, b.string),
            .binary => |ba| std.mem.order(u8, ba, b.binary),
            .array => |aa| blk: {
                const ab = b.array;
                const min_len = @min(aa.len, ab.len);
                for (0..min_len) |i| {
                    const ord = IdbKey.compare(aa[i], ab[i]);
                    if (ord != .eq) break :blk ord;
                }
                break :blk std.math.order(aa.len, ab.len);
            },
        };
    }

    pub fn eql(a: IdbKey, b: IdbKey) bool {
        return IdbKey.compare(a, b) == .eq;
    }

    pub fn clone(self: IdbKey, allocator: std.mem.Allocator) std.mem.Allocator.Error!IdbKey {
        return switch (self) {
            .number => |n| .{ .number = n },
            .string => |s| .{ .string = try allocator.dupe(u8, s) },
            .binary => |b| .{ .binary = try allocator.dupe(u8, b) },
            .array => |items| blk: {
                const dup = try allocator.alloc(IdbKey, items.len);
                var built: usize = 0;
                errdefer {
                    for (dup[0..built]) |*it| it.deinit(allocator);
                    allocator.free(dup);
                }
                for (items, 0..) |it, i| {
                    dup[i] = try it.clone(allocator);
                    built += 1;
                }
                break :blk .{ .array = dup };
            },
        };
    }

    pub fn deinit(self: *IdbKey, allocator: std.mem.Allocator) void {
        switch (self.*) {
            .number => {},
            .string => |s| allocator.free(s),
            .binary => |b| allocator.free(b),
            .array => |items| {
                for (items) |it| {
                    var copy = it;
                    copy.deinit(allocator);
                }
                allocator.free(items);
            },
        }
    }

    pub fn byteSize(self: IdbKey) usize {
        return switch (self) {
            .number => @sizeOf(f64),
            .string => |s| s.len,
            .binary => |b| b.len,
            .array => |items| blk: {
                var sum: usize = 0;
                for (items) |it| sum +|= it.byteSize();
                break :blk sum;
            },
        };
    }
};

/// W3C `IDBKeyRange` bounds predicate (`only`, `lowerBound`, `upperBound`, `bound`).
pub const IdbKeyRange = struct {
    lower: ?IdbKey = null,
    upper: ?IdbKey = null,
    lower_open: bool = false,
    upper_open: bool = false,

    pub fn only(val: IdbKey) IdbError!IdbKeyRange {
        try val.validate();
        return .{
            .lower = val,
            .upper = val,
            .lower_open = false,
            .upper_open = false,
        };
    }

    pub fn lowerBound(val: IdbKey, open: bool) IdbError!IdbKeyRange {
        try val.validate();
        return .{
            .lower = val,
            .upper = null,
            .lower_open = open,
            .upper_open = false,
        };
    }

    pub fn upperBound(val: IdbKey, open: bool) IdbError!IdbKeyRange {
        try val.validate();
        return .{
            .lower = null,
            .upper = val,
            .lower_open = false,
            .upper_open = open,
        };
    }

    pub fn bound(lower: IdbKey, upper: IdbKey, lower_open: bool, upper_open: bool) IdbError!IdbKeyRange {
        try lower.validate();
        try upper.validate();
        const ord = IdbKey.compare(lower, upper);
        if (ord == .gt) return error.DataError;
        if (ord == .eq and (lower_open or upper_open)) return error.DataError;
        return .{
            .lower = lower,
            .upper = upper,
            .lower_open = lower_open,
            .upper_open = upper_open,
        };
    }

    pub fn includes(self: IdbKeyRange, key: IdbKey) bool {
        if (self.lower) |lo| {
            const ord = IdbKey.compare(key, lo);
            if (ord == .lt) return false;
            if (ord == .eq and self.lower_open) return false;
        }
        if (self.upper) |hi| {
            const ord = IdbKey.compare(key, hi);
            if (ord == .gt) return false;
            if (ord == .eq and self.upper_open) return false;
        }
        return true;
    }
};

pub fn resolveJsonPath(root: std.json.Value, key_path: []const u8) ?std.json.Value {
    var cur = root;
    var it = std.mem.splitScalar(u8, key_path, '.');
    while (it.next()) |seg| {
        if (seg.len == 0) return null;
        switch (cur) {
            .object => |obj| {
                cur = obj.get(seg) orelse return null;
            },
            else => return null,
        }
    }
    return cur;
}

pub fn jsonValueToKey(allocator: std.mem.Allocator, val: std.json.Value, depth: usize) IdbError!?IdbKey {
    if (depth > max_key_depth) return null;
    return switch (val) {
        .integer => |i| .{ .number = @floatFromInt(i) },
        .float => |f| blk: {
            if (std.math.isNan(f)) break :blk null;
            break :blk .{ .number = f };
        },
        .string => |s| .{ .string = try allocator.dupe(u8, s) },
        .array => |arr| blk: {
            const items = try allocator.alloc(IdbKey, arr.items.len);
            var built: usize = 0;
            errdefer {
                for (items[0..built]) |*it| it.deinit(allocator);
                allocator.free(items);
            }
            for (arr.items, 0..) |elem, i| {
                const sub = (try jsonValueToKey(allocator, elem, depth + 1)) orelse {
                    for (items[0..built]) |*it| it.deinit(allocator);
                    allocator.free(items);
                    return null;
                };
                items[i] = sub;
                built += 1;
            }
            break :blk .{ .array = items };
        },
        else => null,
    };
}

pub fn extractSingleKeyFromJson(allocator: std.mem.Allocator, value_json: []const u8, key_path: []const u8) IdbError!?IdbKey {
    var parsed = std.json.parseFromSlice(std.json.Value, allocator, value_json, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
    defer parsed.deinit();

    const target = resolveJsonPath(parsed.value, key_path) orelse return null;
    return jsonValueToKey(allocator, target, 0);
}
