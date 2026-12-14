//! CreateRegExpMatchIndicesArray for the existing bounded ASCII subject and
//! unnamed capture domain. Offsets are already absolute code unit boundaries.
const heap = @import("object_heap.zig");
const regex = @import("regexp_ascii.zig");

pub const Footprint = struct {
    objects: usize = 0,
    properties: usize = 0,
};

/// Each defined range owns a fresh [start, end] Array. The outer list owns
/// every capture index and groups; the caller owns the result's indices key.
pub fn footprint(match: *const regex.Match) Footprint {
    var defined: usize = 1;
    for (match.captures[0..match.capture_count]) |range| {
        if (range != null) defined += 1;
    }
    return .{
        .objects = 1 + defined,
        .properties = match.capture_count + 3 + 2 * defined,
    };
}

pub fn Array(comptime Value: type, comptime Fault: type) type {
    return struct {
        fn pair(objects: *heap.Store(Value), range: regex.Span) Fault!Value {
            const target = try objects.create(.array);
            try objects.put(target, .{ .index = 0 }, .{ .number = @floatFromInt(range.start) });
            try objects.put(target, .{ .index = 1 }, .{ .number = @floatFromInt(range.end) });
            return .{ .object = target };
        }

        /// Owner has verified spans and reserved the fixed object/property
        /// footprint and work budget; no user code runs during construction.
        pub fn create(objects: *heap.Store(Value), match: *const regex.Match) Fault!Value {
            const target = try objects.create(.array);
            try objects.put(target, .{ .index = 0 }, try pair(objects, match.overall));
            for (match.captures[0..match.capture_count], 1..) |capture, i| {
                const entry = if (capture) |range| try pair(objects, range) else .undefined;
                try objects.put(target, .{ .index = @intCast(i) }, entry);
            }
            // Named groups are not admitted. Preserve the own property with
            // an undefined value instead of omitting it or creating an object.
            try objects.put(target, try heap.Key.fromAscii("groups"), .undefined);
            return .{ .object = target };
        }
    };
}
