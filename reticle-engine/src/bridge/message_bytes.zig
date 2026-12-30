//! A value as bytes, for a page with a heap of its own.
//!
//! `write` takes what `structured_clone.clone` made: plain data without accessors, so nothing here runs
//! script of the page. Each object is written once and then named by its number.

const std = @import("std");
const js_mod = @import("js");

const Allocator = std.mem.Allocator;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;

/// Longer messages are not sent.
pub const max_bytes = 64 << 20;

const Tag = enum(u8) { undefined, null, false, true, number, bigint, string, seen, wrapper, date, object, array, hole, map, set, regexp, buffer, view, typed, @"error" };

pub fn write(vm: *Vm, allocator: Allocator, val: Value) ![]u8 {
    var self: Writer = .{ .vm = vm, .allocator = allocator };
    defer self.seen.deinit(allocator);
    errdefer self.out.deinit(allocator);
    try self.put(val);
    return self.out.toOwnedSlice(allocator);
}

const Writer = struct {
    vm: *Vm,
    allocator: Allocator,
    out: std.ArrayList(u8) = .empty,
    seen: std.AutoHashMapUnmanaged(usize, u32) = .empty,

    fn bytes(self: *Writer, given: []const u8) !void {
        if (given.len > max_bytes - self.out.items.len) return self.vm.throwJsError("DataCloneError", "The message is too large.");
        try self.vm.chargeBytes(given.len);
        try self.out.appendSlice(self.allocator, given);
    }

    fn tag(self: *Writer, which: Tag) !void {
        try self.bytes(&.{@backingInt(which)});
    }

    fn int(self: *Writer, number: u64) !void {
        try self.bytes(std.mem.asBytes(&number));
    }

    fn text(self: *Writer, given: []const u8) !void {
        try self.int(given.len);
        try self.bytes(given);
    }

    /// Whether the other page has the object already.
    fn isSeen(self: *Writer, object: *const anyopaque) !bool {
        const found = try self.seen.getOrPut(self.allocator, @intFromPtr(object));
        if (!found.found_existing) {
            found.value_ptr.* = self.seen.count() - 1;
            return false;
        }
        try self.tag(.seen);
        try self.int(found.value_ptr.*);
        return true;
    }

    fn begin(self: *Writer, object: *const anyopaque, which: Tag) !bool {
        if (try self.isSeen(object)) return false;
        try self.tag(which);
        return true;
    }

    fn view(self: *Writer, of: anytype) !void {
        try self.put(.{ .array_buffer = of.buffer });
        try self.int(of.byte_offset);
        try self.int(if (of.fixed_length) |len| len + 1 else 0);
    }

    /// The copy that this is made of is not deeper than its limit.
    fn put(self: *Writer, val: Value) anyerror!void {
        switch (val) {
            .undefined => try self.tag(.undefined),
            .null_val => try self.tag(.null),
            .bool_val => |is_set| try self.tag(if (is_set) .true else .false),
            .number => |number| {
                try self.tag(.number);
                try self.int(@bitCast(number));
            },
            .bigint => |big| {
                try self.tag(.bigint);
                try self.int(@intFromBool(big.negative));
                try self.text(std.mem.sliceAsBytes(big.limbs));
            },
            .string => |string| {
                try self.tag(.string);
                try self.text(string.bytes);
            },
            .object => |object| {
                if (object.primitive()) |inner| {
                    if (try self.begin(object, .wrapper)) try self.put(inner);
                } else if (js_mod.DateSlot.of(val)) |date| {
                    if (try self.begin(object, .date)) try self.int(@bitCast(date.time));
                } else if (try self.begin(object, .object)) {
                    const keys = try js_mod.objects.orderedKeys(self.vm, object);
                    defer self.vm.backing.free(keys);
                    try self.int(keys.len);
                    for (keys, 0..) |key, i| {
                        const property = try self.vm.findOwnNear(object, i, key);
                        try self.text(key);
                        try self.put(if (property) |known| known.val else .undefined);
                    }
                }
            },
            .array => |array| if (try self.begin(array, .array)) {
                try self.int(array.items.items.len);
                for (array.items.items, 0..) |item, i| if (array.isHole(i)) try self.tag(.hole) else try self.put(item);
            },
            .map => |map| if (try self.begin(map, .map)) {
                const entries = try map.entries.toSlice(self.allocator);
                defer self.allocator.free(entries);
                try self.int(entries.len);
                for (entries) |entry| {
                    try self.put(entry.key);
                    try self.put(entry.val);
                }
            },
            .set => |set| if (try self.begin(set, .set)) {
                const items = try set.items.toSlice(self.allocator);
                defer self.allocator.free(items);
                try self.int(items.len);
                for (items) |item| try self.put(item);
            },
            .regexp => |regexp| if (try self.begin(regexp, .regexp)) {
                try self.text(regexp.source);
                try self.text(regexp.flags_str);
            },
            .array_buffer => |buffer| if (try self.begin(buffer, .buffer)) {
                try self.int(if (buffer.max_len) |len| len + 1 else 0);
                try self.text(buffer.bytes);
            },
            .data_view => |of| if (try self.begin(of, .view)) try self.view(of),
            .typed_array => |of| if (try self.begin(of, .typed)) {
                try self.int(@backingInt(of.kind));
                try self.view(of);
            },
            .err => |failure| if (try self.begin(failure, .@"error")) {
                try self.text(failure.name);
                try self.text(failure.message);
                try self.put(if (failure.errors) |errors| .{ .array = errors } else .null_val);
                // `cause` can be there and undefined.
                try self.int(@intFromBool(failure.cause != null));
                try self.put(failure.cause orelse .undefined);
            },
            else => return self.vm.throwJsError("DataCloneError", "Value cannot be cloned"),
        }
    }
};

/// The value in the present realm of `vm`. `given` is from `write`.
pub fn read(vm: *Vm, allocator: Allocator, given: []const u8) !Value {
    try vm.chargeBytes(given.len);
    var self: Reader = .{ .vm = vm, .allocator = allocator, .left = given };
    defer self.made.deinit(allocator);
    return self.take();
}

const Reader = struct {
    vm: *Vm,
    allocator: Allocator,
    left: []const u8,
    /// Objects of the collector. It does not run before the message is whole.
    made: std.ArrayList(Value) = .empty,

    fn bytes(self: *Reader, len: usize) ![]const u8 {
        if (len > self.left.len) return error.InvalidMessage;
        defer self.left = self.left[len..];
        return self.left[0..len];
    }

    fn int(self: *Reader) !u64 {
        return std.mem.readInt(u64, (try self.bytes(8))[0..8], .native);
    }

    /// Of what follows and takes at least a byte each.
    fn count(self: *Reader) !usize {
        const number = std.math.cast(usize, try self.int()) orelse return error.InvalidMessage;
        return if (number <= self.left.len) number else error.InvalidMessage;
    }

    fn text(self: *Reader) ![]const u8 {
        return self.bytes(try self.count());
    }

    fn note(self: *Reader, val: Value) !Value {
        try self.made.append(self.allocator, val);
        return val;
    }

    /// Keeps the number of an object whose parts are read before it.
    fn reserve(self: *Reader) !usize {
        try self.made.append(self.allocator, .undefined);
        return self.made.items.len - 1;
    }

    fn view(self: *Reader) !struct { buffer: *js_mod.value.JsArrayBuffer, offset: usize, len: ?usize } {
        const buffer = try self.take();
        if (buffer != .array_buffer) return error.InvalidMessage;
        const offset = std.math.cast(usize, try self.int()) orelse return error.InvalidMessage;
        const len = std.math.cast(usize, try self.int()) orelse return error.InvalidMessage;
        return .{ .buffer = buffer.array_buffer, .offset = offset, .len = if (len == 0) null else len - 1 };
    }

    fn take(self: *Reader) anyerror!Value {
        const vm = self.vm;
        const heap = &vm.heap;
        try vm.chargeElements(1);
        switch (std.enums.fromInt(Tag, (try self.bytes(1))[0]) orelse return error.InvalidMessage) {
            .undefined, .hole => return .undefined,
            .null => return .null_val,
            .false => return .{ .bool_val = false },
            .true => return .{ .bool_val = true },
            .number => return .{ .number = @bitCast(try self.int()) },
            .bigint => {
                const is_negative = try self.int() != 0;
                const raw = try self.text();
                const limbs = try self.allocator.alloc(u64, raw.len / 8);
                defer self.allocator.free(limbs);
                @memcpy(std.mem.sliceAsBytes(limbs), raw[0 .. limbs.len * 8]);
                return .{ .bigint = try js_mod.bigint.makeFromSlice(heap.alloc(), is_negative, limbs, js_mod.bigint.default_max_limbs) };
            },
            .string => return .{ .string = try heap.newString(try self.text()) },
            .seen => {
                const number = try self.int();
                return if (number < self.made.items.len) self.made.items[@intCast(number)] else error.InvalidMessage;
            },
            .wrapper => {
                const place = try self.reserve();
                self.made.items[place] = try vm.toObject(try self.take());
                return self.made.items[place];
            },
            .date => return self.note(try js_mod.DateSlot.create(vm, try js_mod.lazy.proto(vm, .date_proto), .{ .time = @bitCast(try self.int()) })),
            .object => {
                const object = try heap.newObject(vm.realm.object_proto);
                const val = try self.note(.{ .object = object });
                for (0..try self.count()) |_| {
                    const key = try self.text();
                    try vm.storeProp(object, key, try self.take());
                }
                return val;
            },
            .array => {
                const array = try heap.newArray();
                const val = try self.note(.{ .array = array });
                for (0..try self.count()) |i| {
                    if (self.left.len > 0 and self.left[0] == @backingInt(Tag.hole)) {
                        _ = try self.take();
                        try array.grow(heap.alloc(), i + 1);
                    } else try array.items.append(heap.alloc(), try self.take());
                }
                return val;
            },
            .map => {
                const map = try heap.newMap();
                const val = try self.note(.{ .map = map });
                for (0..try self.count()) |_| {
                    const key = try self.take();
                    try js_mod.keyed.put(vm, &map.entries, .{ .key = key, .val = try self.take() }, "Map");
                }
                return val;
            },
            .set => {
                const set = try heap.newSet();
                const val = try self.note(.{ .set = set });
                for (0..try self.count()) |_| try js_mod.keyed.put(vm, &set.items, try self.take(), "Set");
                return val;
            },
            .regexp => {
                const source = try self.text();
                return self.note(.{ .regexp = try vm.newRegExp(source, try self.text()) });
            },
            .buffer => {
                const max = std.math.cast(usize, try self.int()) orelse return error.InvalidMessage;
                const given = try self.text();
                const buffer = try heap.allocArrayBuffer(given.len, if (max == 0) null else max - 1);
                @memcpy(buffer.bytes, given);
                return self.note(.{ .array_buffer = buffer });
            },
            .view => {
                const place = try self.reserve();
                const of = try self.view();
                self.made.items[place] = .{ .data_view = try heap.newDataView(of.buffer, of.offset, of.len) };
                return self.made.items[place];
            },
            .typed => {
                const place = try self.reserve();
                const kind = std.enums.fromInt(js_mod.value.TypedArrayKind, try self.int()) orelse return error.InvalidMessage;
                const of = try self.view();
                self.made.items[place] = .{ .typed_array = try heap.newTypedArray(kind, of.buffer, of.offset, of.len) };
                return self.made.items[place];
            },
            .@"error" => {
                const name = try self.text();
                const failure = try heap.newError(name, try self.text());
                const val = try self.note(.{ .err = failure });
                const errors = try self.take();
                if (errors == .array) failure.errors = errors.array;
                const has_cause = try self.int() != 0;
                const cause = try self.take();
                if (has_cause) failure.cause = cause;
                return val;
            },
        }
    }
};

test "a message that is cut short is no value" {
    const allocator = std.testing.allocator;
    var engine: js_mod.Engine = try .init(allocator, .{});
    defer engine.deinit();
    const vm = &engine.inner;
    const val = try engine.eval("var o = { a: [1, , 2n], b: new Map([['k', new Set([o])]]), c: new Uint16Array(3), d: /x/g, e: new Date(1), f: Object('s') }; o.o = o; o");
    const bytes = try write(vm, allocator, val);
    defer allocator.free(bytes);
    for (0..bytes.len) |len| try std.testing.expectError(error.InvalidMessage, read(vm, allocator, bytes[0..len]));
    const copy = try read(vm, allocator, bytes);
    try std.testing.expect(copy.object != val.object and (try vm.getNamed(copy, "o")).object == copy.object);
}
