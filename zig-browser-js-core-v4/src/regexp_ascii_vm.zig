//! Standalone ordinary VM boundary: exact flag refusal and real RegExp result
//! arrays. No syntax receiver shortcuts, JS calls, or hidden allocations.
const heap = @import("object_heap.zig");
const regex = @import("regexp_ascii.zig");

pub const Operation = enum {
    ctor,
    exec,
    @"test",
    source,
    flags,
    hasIndices,
    global,
    ignoreCase,
    multiline,
    dotAll,
    unicode,
    unicodeSets,
    sticky,
    toString,

    pub fn isAccessor(op: Operation) bool {
        return switch (op) {
            .ctor, .exec, .@"test", .toString => false,
            else => true,
        };
    }

    pub fn name(op: Operation) []const u8 {
        return switch (op) {
            .ctor => "RegExp",
            .source => "get source",
            .flags => "get flags",
            .hasIndices => "get hasIndices",
            .global => "get global",
            .ignoreCase => "get ignoreCase",
            .multiline => "get multiline",
            .dotAll => "get dotAll",
            .unicode => "get unicode",
            .unicodeSets => "get unicodeSets",
            .sticky => "get sticky",
            else => @tagName(op),
        };
    }

    pub fn arity(op: Operation) f64 {
        return switch (op) {
            .ctor => 2,
            .exec, .@"test" => 1,
            else => 0,
        };
    }
};


pub const FlagError = error{ InvalidFlags, UnsupportedFlags };

/// Distinguish invalid ASCII flags from valid but unimplemented behavior.
pub fn flagsSupported(flags: []const u8) FlagError!void {
    var seen: u8 = 0;
    for (flags) |byte| {
        const bit: u8 = switch (byte) {
            'd' => 1 << 0,
            'g' => 1 << 1,
            'i' => 1 << 2,
            'm' => 1 << 3,
            's' => 1 << 4,
            'u' => 1 << 5,
            'v' => 1 << 6,
            'y' => 1 << 7,
            else => return error.InvalidFlags,
        };
        if (seen & bit != 0) return error.InvalidFlags;
        seen |= bit;
    }
    if (seen & (1 << 5) != 0 and seen & (1 << 6) != 0) return error.InvalidFlags;
    if (seen & ~@as(u8, (1 << 2) | (1 << 3)) != 0) return error.UnsupportedFlags;
}

pub fn ResultArray(comptime Value: type, comptime Text: type, comptime Fault: type) type {
    return struct {
        // All spans come from the same checked ASCII source. Confirm bounds
        // and charge the whole result before creating any object or property.
        fn rangeLength(raw: []const u8, range: regex.Span) Fault!usize {
            if (range.start > range.end or range.end > raw.len) return error.InvalidSyntax;
            return range.end - range.start;
        }

        fn charge(total: *usize, increment: usize, remaining: usize) Fault!void {
            if (total.* > remaining or increment > remaining - total.*) return error.WorkLimit;
            total.* += increment;
        }

        pub fn create(objects: *heap.Store(Value), subject: *const Text, match: *const regex.Match, budget: *usize) Fault!Value {
            const raw = subject.slice();
            if (match.capture_count > regex.max_captures) return error.InvalidSyntax;
            if (objects.object_count == heap.max_objects) return error.ObjectLimit;
            const own_count = match.capture_count + 4; // [0], captures, index, input, groups
            if (own_count > heap.max_properties - objects.property_count) return error.PropertyLimit;
            var fuel: usize = 0;
            try charge(&fuel, own_count + 1, budget.*);
            try charge(&fuel, raw.len, budget.*);
            try charge(&fuel, try rangeLength(raw, match.overall), budget.*);
            for (match.captures[0..match.capture_count]) |capture| {
                if (capture) |range| {
                    if (range.start < match.overall.start or range.end > match.overall.end) return error.InvalidSyntax;
                    try charge(&fuel, try rangeLength(raw, range), budget.*);
                }
            }
            budget.* -= fuel;

            const result = try objects.create(.array);
            try objects.put(result, try heap.Key.fromAscii("index"), .{ .number = @floatFromInt(match.overall.start) });
            try objects.put(result, try heap.Key.fromAscii("input"), .{ .string = subject.* });
            try objects.put(result, .{ .index = 0 }, .{ .string = try Text.init(raw[match.overall.start..match.overall.end]) });
            try objects.put(result, try heap.Key.fromAscii("groups"), .undefined);
            for (match.captures[0..match.capture_count], 1..) |capture, i| {
                const value: Value = if (capture) |range|
                    .{ .string = try Text.init(raw[range.start..range.end]) }
                else
                    .undefined; // Explicit own element, not an array hole.
                try objects.put(result, .{ .index = @intCast(i) }, value);
            }
            return .{ .object = result };
        }
    };
}
