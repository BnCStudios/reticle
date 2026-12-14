//! Transaction-owned internal matcher records, deliberately separate from
//! ordinary property storage. A runtime creates the genuine wrapper and
//! owns its prototype and ordinary lastIndex descriptor.
const heap = @import("object_heap.zig");
const matcher = @import("regexp_ascii.zig");

pub const Error = matcher.Error || heap.Error || error{AlreadyInitialized, InvalidWrapperKind, MissingRegExpSlot};

pub const Original = struct {
    bytes: [matcher.max_pattern_bytes]u8 = undefined,
    len: usize,
    ignore_case: bool,
    multiline: bool,

    pub fn body(self: *const Original) []const u8 {
        return self.bytes[0..self.len];
    }

    pub fn flags(self: *const Original) []const u8 {
        if (self.multiline) return if (self.ignore_case) "im" else "m";
        return if (self.ignore_case) "i" else "";
    }
};

pub const Prepared = struct {
    original: Original,
    program: matcher.Program,
};

const Record = struct { ref: heap.Ref, value: Prepared };

/// Copy this store with its authoritative object heap in the same owning
/// realm/transaction. Ref epochs distinguish generations within that
/// ownership domain, not unrelated realms. No returned pointer can escape
/// the store or survive JS reentry.
pub fn Slots(comptime Heap: type) type {
    return struct {
        const Self = @This();
        records: [heap.max_objects]?Record = @splat(null),

        /// Charge before work, and create no heap object on parse failure.
        pub fn prepare(body: []const u8, flags: []const u8, work: *usize) Error!Prepared {
            if (body.len > matcher.max_pattern_bytes) return error.PatternLimit;
            // Byte admission, capture shape, reverse compiler and source copy.
            const cost = 1 + 4 * body.len;
            if (cost > work.*) return error.WorkLimit;
            work.* -= cost;
            const program = try matcher.compileOwned(body, flags, work);
            var source_record: Original = .{
                .len = body.len,
                .ignore_case = program.ignore_case,
                .multiline = program.multiline,
            };
            @memcpy(source_record.bytes[0..body.len], body);
            return .{ .original = source_record, .program = program };
        }

        /// Called on a newly created ordinary wrapper. Both records commit
        /// with the same transaction and are never attached by JS property APIs.
        pub fn installPrepared(self: *Self, objects: *const Heap, ref: heap.Ref, prepared: *const Prepared) Error!void {
            if (try objects.kind(ref) != .ordinary) return error.InvalidWrapperKind;
            if (self.records[ref.slot] != null) return error.AlreadyInitialized;
            self.records[ref.slot] = .{ .ref = ref, .value = prepared.* };
        }

        fn find(self: *const Self, objects: *const Heap, ref: heap.Ref) Error!?*const Record {
            if (try objects.kind(ref) != .ordinary) return null;
            if (self.records[ref.slot]) |*entry| {
                if (entry.ref.identity(ref)) return entry;
            }
            return null;
        }

        pub fn contains(self: *const Self, objects: *const Heap, ref: heap.Ref) Error!bool {
            return (try self.find(objects, ref)) != null;
        }

        /// Internal source/flags, not EscapeRegExpPattern or JS getters.
        pub fn original(self: *const Self, objects: *const Heap, ref: heap.Ref) Error!Original {
            return (try self.find(objects, ref) orelse return error.MissingRegExpSlot).value.original;
        }

        /// Resolve afresh after all observable calls; do not borrow a
        /// compiled program across Get, conversion, or arbitrary JS.
        pub fn findMatch(self: *const Self, objects: *const Heap, ref: heap.Ref, subject: []const u8, work: *usize) Error!?matcher.Match {
            const entry = try self.find(objects, ref) orelse return error.MissingRegExpSlot;
            return entry.value.program.findMatch(subject, work);
        }
    };
}
