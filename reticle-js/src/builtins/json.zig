//! JSON of ECMA-262, with limits on the depth and on the size of the text.

const std = @import("std");
const arrays = @import("arrays.zig");
const budget = @import("../vm/budget.zig");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const internal = @import("../value/internal.zig");
const keyed_list = @import("../value/keyed_list.zig");
const objects = @import("../vm/objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    const json_obj = try vm.heap.newObject(vm.realm.object_proto);
    try install_fn.method(vm, json_obj, "isRawJSON", 1, common.native(isRawJson));
    try install_fn.method(vm, json_obj, "parse", 2, parse);
    try install_fn.method(vm, json_obj, "rawJSON", 1, common.native(rawJson));
    try install_fn.method(vm, json_obj, "stringify", 3, stringify);
    try install_fn.toStringTag(vm, json_obj, "JSON");
    try vm.setGlobal("JSON", .{ .object = json_obj });
}

// JSON.parse

/// What a value was parsed from. A reviver gets the text of a primitive, unless script
/// has put another value in its place.
const Record = struct {
    value: Value = .undefined,
    source: []const u8 = "",
    elements: std.ArrayListUnmanaged(Record) = .empty,
    entries: std.StringArrayHashMapUnmanaged(Record) = .empty,

    fn describes(self: *const Record, val: Value) bool {
        if (!self.value.strictEquals(val)) return false;
        return val != .number or std.math.signbit(val.number) == std.math.signbit(self.value.number);
    }
};

/// A parser that makes values of the text, and with `recorded` also tells what each was.
fn Parser(comptime recorded: bool) type {
    return struct {
        const Self = @This();
        const Out = if (recorded) *Record else void;

        vm: *Vm,
        src: []const u8,
        /// Whether `src` is all ASCII, and so every part of it.
        ascii: bool,
        /// Holds the records.
        arena: if (recorded) std.mem.Allocator else void,
        pos: usize = 0,
        depth: usize = 0,
        /// The elements so far of the arrays that are not at their end.
        elements: std.ArrayListUnmanaged(Value) = .empty,
        /// The preceding object's distinct keys at this depth. No script runs
        /// during parsing. A reviver only sees the finished tree.
        previous: [16][]const value.Property = @splat(&.{}),
        /// Large arrays often repeat labels. This direct-mapped cache belongs
        /// to one parse and only points to strings allocated by the heap.
        labels: []?*value.JsString = &.{},

        fn deinit(self: *Self) void {
            self.vm.backing.free(self.labels);
            self.elements.deinit(self.vm.backing);
        }

        fn fail(self: *Self, message: []const u8) vm_mod.Error {
            return self.vm.throwJsError("SyntaxError", message);
        }

        fn peek(self: *const Self) u8 {
            return if (self.pos < self.src.len) self.src[self.pos] else 0;
        }

        fn skipWs(self: *Self) void {
            while (self.pos < self.src.len) : (self.pos += 1) switch (self.src[self.pos]) {
                ' ', '\t', '\r', '\n' => {},
                else => break,
            };
        }

        fn parseValue(self: *Self, out: Out) vm_mod.Error!Value {
            self.skipWs();
            if (self.pos >= self.src.len) return self.fail("Unexpected end of JSON input");
            if (self.depth >= self.vm.limits.max_json_depth) return self.vm.throwJsError("RangeError", "JSON nesting depth exceeded");
            const start = self.pos;
            const val: Value = switch (self.src[self.pos]) {
                '{' => try self.parseObject(out),
                '[' => try self.parseArray(out),
                '"' => .{ .string = try self.parseString() },
                't' => try self.parseLiteral("true", .{ .bool_val = true }),
                'f' => try self.parseLiteral("false", .{ .bool_val = false }),
                'n' => try self.parseLiteral("null", .null_val),
                '-', '0'...'9' => try self.parseNumber(),
                else => return self.fail("Unexpected token in JSON"),
            };
            if (recorded) {
                out.value = val;
                out.source = self.src[start..self.pos];
            }
            return val;
        }

        fn parseLiteral(self: *Self, literal: []const u8, val: Value) vm_mod.Error!Value {
            if (!std.mem.startsWith(u8, self.src[self.pos..], literal)) return self.fail("Invalid JSON literal");
            self.pos += literal.len;
            return val;
        }

        fn skipDigits(self: *Self) usize {
            const start = self.pos;
            while (self.pos < self.src.len and std.ascii.isDigit(self.src[self.pos])) self.pos += 1;
            return self.pos - start;
        }

        fn parseNumber(self: *Self) vm_mod.Error!Value {
            const start = self.pos;
            if (self.src[self.pos] == '-') self.pos += 1;
            const whole = self.pos;
            var integer: u64 = 0;
            while (self.pos < self.src.len and std.ascii.isDigit(self.src[self.pos])) : (self.pos += 1) {
                // Long numbers go to parseFloat with their original spelling.
                integer = integer *% 10 +% (self.src[self.pos] - '0');
            }
            const whole_len = self.pos - whole;
            if (whole_len == 0) return self.fail("Invalid JSON number");
            if (whole_len > 1 and self.src[whole] == '0') return self.fail("Leading zero in JSON number");
            var fraction: []const u8 = "";
            if (self.peek() == '.') {
                self.pos += 1;
                const len = self.skipDigits();
                if (len == 0) return self.fail("Unterminated fractional part in JSON number");
                fraction = self.src[self.pos - len .. self.pos];
            }
            const has_exponent = self.peek() | 0x20 == 'e';
            if (has_exponent) {
                self.pos += 1;
                if (self.peek() == '+' or self.peek() == '-') self.pos += 1;
                if (self.skipDigits() == 0) return self.fail("Unterminated exponent in JSON number");
            }
            if (!has_exponent and whole_len + fraction.len <= exact_digits) {
                // Both numbers are exact, so their quotient is the nearest one.
                for (fraction) |c| integer = integer * 10 + (c - '0');
                const digits: f64 = @floatFromInt(integer);
                const size = if (fraction.len == 0) digits else digits / powers_of_ten[fraction.len];
                return .{ .number = if (whole > start) -size else size };
            }
            return .{ .number = std.fmt.parseFloat(f64, self.src[start..self.pos]) catch return self.fail("Invalid JSON number") };
        }

        fn parseHex4(self: *Self) vm_mod.Error!u16 {
            if (self.pos + 4 > self.src.len) return self.fail("Invalid unicode escape in JSON");
            var unit: u16 = 0;
            for (self.src[self.pos..][0..4]) |c| {
                unit = unit << 4 | (std.fmt.charToDigit(c, 16) catch return self.fail("Invalid unicode escape in JSON"));
            }
            self.pos += 4;
            return unit;
        }

        /// The text up to the closing quote if it has no escapes, which moves past it.
        fn parsePlain(self: *Self) ?[]const u8 {
            const start = self.pos + 1;
            const len = plainLen(self.src[start..]);
            if (start + len >= self.src.len or self.src[start + len] != '"') return null;
            self.pos = start + len + 1;
            return self.src[start..][0..len];
        }

        fn parseString(self: *Self) vm_mod.Error!*value.JsString {
            if (self.parsePlain()) |text| {
                if (!self.ascii or text.len <= 1) return try self.vm.heap.newString(text);
                if (text.len > 32 or self.src.len < 256 * 1024) return try self.vm.heap.newAscii(text);
                if (self.labels.len == 0) {
                    self.labels = try self.vm.backing.alloc(?*value.JsString, 2048);
                    @memset(self.labels, null);
                }
                const slot = &self.labels[@intCast(keyed_list.textHash(text) & (self.labels.len - 1))];
                if (slot.*) |s| if (value.sameKey(text, s.bytes)) return s;
                const s = try self.vm.heap.newAscii(text);
                slot.* = s;
                return s;
            }
            const gpa = self.vm.backing;
            self.pos += 1;
            var buf: std.ArrayListUnmanaged(u8) = .empty;
            defer buf.deinit(gpa);
            while (true) {
                const len = plainLen(self.src[self.pos..]);
                try buf.appendSlice(gpa, self.src[self.pos..][0..len]);
                self.pos += len;
                if (self.pos >= self.src.len) return self.fail("Unterminated JSON string");
                const c = self.src[self.pos];
                self.pos += 1;
                if (c == '"') return try self.vm.heap.newString(buf.items);
                if (c < 0x20) return self.fail("Unescaped control character in JSON string");
                if (c != '\\') {
                    try buf.append(gpa, c);
                    continue;
                }
                const escaped = self.peek();
                self.pos += 1;
                try buf.append(gpa, switch (escaped) {
                    '"', '\\', '/' => escaped,
                    'b' => 0x08,
                    'f' => 0x0c,
                    'n' => '\n',
                    'r' => '\r',
                    't' => '\t',
                    'u' => {
                        // The two halves of a pair become one character.
                        try value.string.appendCodePoint(gpa, &buf, try self.parseHex4());
                        continue;
                    },
                    else => return self.fail("Invalid escape in JSON string"),
                });
            }
        }

        /// A key, which lives as long as an object has it.
        fn parseKey(self: *Self, expected: ?[]const u8) vm_mod.Error![]const u8 {
            if (self.peek() != '"') return self.fail("Expected JSON string");
            const text = self.parsePlain() orelse return (try self.parseString()).bytes;
            if (expected) |key| if (value.sameKey(text, key)) return key;
            return (try self.vm.heap.newName(text)).bytes;
        }

        /// Whether the list goes on, after one of its items.
        fn goesOn(self: *Self, end: u8, message: []const u8) vm_mod.Error!bool {
            self.skipWs();
            const c = self.peek();
            if (c != ',' and c != end) return self.fail(message);
            self.pos += 1;
            return c == ',';
        }

        fn isEmpty(self: *Self, end: u8) bool {
            self.pos += 1;
            self.skipWs();
            if (self.peek() != end) return false;
            self.pos += 1;
            return true;
        }

        fn parseArray(self: *Self, out: Out) vm_mod.Error!Value {
            self.depth += 1;
            defer self.depth -= 1;
            const arr = try self.vm.heap.newArray();
            if (self.isEmpty(']')) return .{ .array = arr };
            const first = self.elements.items.len;
            while (true) {
                var element: if (recorded) Record else void = if (recorded) .{} else {};
                const val = try self.parseValue(if (recorded) &element else {});
                if (recorded) try out.elements.append(self.arena, element);
                try self.elements.append(self.vm.backing, val);
                if (!try self.goesOn(']', "Expected ',' or ']' in JSON array")) break;
            }
            const elements = self.elements.items[first..];
            try arr.items.ensureTotalCapacityPrecise(self.vm.heap.alloc(), elements.len);
            arr.items.appendSliceAssumeCapacity(elements);
            self.elements.items.len = first;
            return .{ .array = arr };
        }

        fn parseObject(self: *Self, out: Out) vm_mod.Error!Value {
            self.depth += 1;
            defer self.depth -= 1;
            const obj = try self.vm.heap.newObject(self.vm.realm.object_proto);
            if (self.isEmpty('}')) return .{ .object = obj };
            var places: Places = .empty;
            defer places.deinit(self.vm.backing);
            const usual = &self.previous[self.depth % self.previous.len];
            var prefix = usual.*;
            try obj.props.ensureTotalCapacityPrecise(self.vm.heap.alloc(), prefix.len);
            while (true) {
                self.skipWs();
                const key = try self.parseKey(if (prefix.len == 0) null else prefix[0].key);
                self.skipWs();
                if (self.peek() != ':') return self.fail("Expected ':' in JSON object");
                self.pos += 1;
                var entry: if (recorded) Record else void = if (recorded) .{} else {};
                const val = try self.parseValue(if (recorded) &entry else {});
                if (recorded) try out.entries.put(self.arena, key, entry);
                try self.vm.chargeElements(budget.property_cost + key.len / 16);
                // As long as the entire prefix matches, this key cannot be a duplicate.
                if (prefix.len != 0 and key.ptr == prefix[0].key.ptr and key.len == prefix[0].key.len) {
                    // There is room for all that the preceding object had.
                    if (key.len > 0 and std.ascii.isDigit(key[0])) obj.has_index = true;
                    obj.props.appendAssumeCapacity(.{ .key = key, .val = val });
                    prefix = prefix[1..];
                } else {
                    prefix = &.{};
                    try putMember(self.vm, obj, &places, key, val);
                }
                if (!try self.goesOn('}', "Expected ',' or '}' in JSON object")) break;
            }
            usual.* = obj.props.items[0..@min(obj.props.items.len, few_members)];
            return .{ .object = obj };
        }
    };
}

/// With so many digits every number and its power of ten are exact in an f64.
const exact_digits = 15;
const powers_of_ten = blk: {
    var powers: [exact_digits + 1]f64 = undefined;
    powers[0] = 1;
    for (1..powers.len) |i| powers[i] = powers[i - 1] * 10;
    break :blk powers;
};

/// Where the members of a large object are.
const Places = std.StringHashMapUnmanaged(usize);
const few_members = 16;

/// Set a member of an object that so far only the parser knows, which has only values.
/// The object keeps the key.
fn putMember(vm: *Vm, obj: *value.JsObject, places: *Places, key: []const u8, val: Value) vm_mod.Error!void {
    const props = obj.props.items;
    if (props.len < few_members) {
        for (props) |*p| if (value.sameKey(p.key, key)) {
            p.val = val;
            return;
        };
        return try obj.append(vm.heap.alloc(), .{ .key = key, .val = val });
    }
    if (places.count() == 0) for (props, 0..) |p, i| try places.put(vm.backing, p.key, i);
    const place = try places.getOrPut(vm.backing, key);
    if (place.found_existing) {
        obj.props.items[place.value_ptr.*].val = val;
        return;
    }
    place.value_ptr.* = props.len;
    try obj.append(vm.heap.alloc(), .{ .key = key, .val = val });
}

/// How many bytes at the start mean themselves in a JSON string, both ways.
fn plainLen(text: []const u8) usize {
    const Chunk = @Vector(16, u8);
    var i: usize = 0;
    while (i + 16 <= text.len) : (i += 16) {
        const chunk: Chunk = text[i..][0..16].*;
        const special: u16 = @bitCast((chunk < @as(Chunk, @splat(0x20))) | (chunk == @as(Chunk, @splat('"'))) |
            (chunk == @as(Chunk, @splat('\\'))) | (chunk == @as(Chunk, @splat(0xED))));
        if (special != 0) return i + @ctz(special);
    }
    while (i < text.len) : (i += 1) switch (text[i]) {
        0...0x1F, '"', '\\', 0xED => break,
        else => {},
    };
    return i;
}

const Reviver = struct {
    vm: *Vm,
    func: Value,

    /// ECMA-262 `InternalizeJSONProperty`.
    fn revive(self: *Reviver, holder: Value, key: Value, record: ?*const Record, depth: usize) vm_mod.Error!Value {
        const vm = self.vm;
        if (depth >= vm.limits.max_json_depth) return vm.throwJsError("RangeError", "JSON reviver nesting depth exceeded");
        const val = try vm.getProperty(holder, key);
        const known = if (record) |r| if (r.describes(val)) r else null else null;
        if (try common.isArray(vm, val)) {
            for (0..try arrays.lengthOf(vm, val)) |i| {
                const element = if (known) |r| if (i < r.elements.items.len) &r.elements.items[i] else null else null;
                try self.replace(val, common.number(i), element, depth);
            }
        } else if (val.isObjectLike()) {
            const keys = try vm.heap.newArray();
            try objects.enumerableKeys(vm, val, keys);
            for (keys.items.items) |name| {
                const entry = if (known) |r| r.entries.getPtr(name.string.bytes) else null;
                try self.replace(val, name, entry, depth);
            }
        }
        const context = try vm.heap.newObject(vm.realm.object_proto);
        if (known) |r| if (!val.isObjectLike()) {
            try context.append(vm.heap.alloc(), .{ .key = "source", .val = .{ .string = try vm.heap.newString(r.source) } });
        };
        const name = Value{ .string = try vm.valueToString(key) };
        return try vm.callValue(self.func, holder, &.{ name, val, .{ .object = context } });
    }

    /// Whether the property already is what defining it would make of it.
    fn isThere(self: *Reviver, holder: Value, key: Value, val: Value) vm_mod.Error!bool {
        const now = switch (holder) {
            .array => |a| if (a.isDense() and key == .number) a.at(@intFromFloat(key.number)) orelse return false else return false,
            .object => |o| blk: {
                if (o.owner() != null) return false;
                const p = try self.vm.findOwn(o, key.string.bytes) orelse return false;
                if (p.isAccessor() or !p.writable or !p.enumerable or !p.configurable) return false;
                break :blk p.val;
            },
            else => return false,
        };
        // Unlike `===`, this must tell the two zeros apart.
        if (val == .number and now == .number) return @as(u64, @bitCast(val.number)) == @as(u64, @bitCast(now.number));
        return now.strictEquals(val);
    }

    fn replace(self: *Reviver, holder: Value, key: Value, record: ?*const Record, depth: usize) vm_mod.Error!void {
        try self.vm.chargeElements(budget.text_cost);
        const val = try self.revive(holder, key, record, depth + 1);
        // Neither step cares whether the object lets it happen.
        if (val == .undefined) {
            _ = try self.vm.deleteProperty(holder, key);
        } else if (!try self.isThere(holder, key, val)) {
            var desc = value.PropDescriptorInput.hidden(val);
            desc.has_enumerable = true;
            desc.enumerable = true;
            _ = try objects.defineOwnProperty(self.vm, holder, key, desc);
        }
    }
};

/// The value of the whole text. `record` and `arena` are void unless it is to be recorded.
fn parseRecorded(vm: *Vm, text: *const value.JsString, arena: anytype, record: anytype) vm_mod.Error!Value {
    if (text.bytes.len > vm.limits.max_json_bytes) return vm.throwJsError("RangeError", "JSON input exceeds size budget");
    try vm.chargeElements(2 * text.bytes.len);
    var parser: Parser(@TypeOf(record) == *Record) = .{ .vm = vm, .src = text.bytes, .ascii = text.isAscii(), .arena = arena };
    defer parser.deinit();
    const val = try parser.parseValue(record);
    parser.skipWs();
    if (parser.pos != text.bytes.len) return parser.fail("Unexpected trailing characters in JSON");
    return val;
}

pub fn parse(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try vm.valueToString(common.arg(args, 0));
    const func = common.arg(args, 1);
    if (!func.isCallable()) return try parseRecorded(vm, s, {}, {});

    var arena = std.heap.ArenaAllocator.init(vm.backing);
    defer arena.deinit();
    var record: Record = .{};
    const val = try parseRecorded(vm, s, arena.allocator(), &record);
    const root = try vm.heap.newObject(vm.realm.object_proto);
    try root.set(vm.heap.alloc(), "", val);
    var reviver: Reviver = .{ .vm = vm, .func = func };
    return try reviver.revive(.{ .object = root }, .{ .string = try vm.heap.newString("") }, &record, 0);
}

/// `JSON.parse` for the host, whatever script did to `JSON`.
pub fn parseText(vm: *Vm, text: *value.JsString) vm_mod.Error!Value {
    return parse(vm, null, .undefined, &.{.{ .string = text }}) catch |err| return vm.mapNativeError(err);
}

/// `JSON.stringify` for the host: a string, or undefined for what JSON leaves out.
pub fn textOf(vm: *Vm, val: Value) vm_mod.Error!Value {
    return stringify(vm, null, .undefined, &.{val}) catch |err| return vm.mapNativeError(err);
}

/// Text that `stringify` writes as it is.
const RawText = internal.Slot(struct {
    text: Value,

    pub fn trace(self: *@This(), visitor: *internal.Visitor) void {
        visitor.visit(self.text);
    }
}, "raw JSON");

fn isRawJson(_: *Vm, _: Value, args: []const Value) vm_mod.Error!Value {
    return .{ .bool_val = RawText.of(common.arg(args, 0)) != null };
}

fn rawJson(vm: *Vm, _: Value, args: []const Value) vm_mod.Error!Value {
    const s = try vm.valueToString(common.arg(args, 0));
    const ends = if (s.bytes.len == 0) "\n" else &[_]u8{ s.bytes[0], s.bytes[s.bytes.len - 1] };
    if (std.mem.indexOfAny(u8, ends, "\t\n\r ") != null or ends[0] == '{' or ends[0] == '[') {
        return vm.throwJsError("SyntaxError", "JSON.rawJSON takes the text of a primitive value without space around it");
    }
    _ = try parseRecorded(vm, s, {}, {});
    const raw = try RawText.create(vm, vm.realm.object_proto, .{ .text = .{ .string = s } });
    raw.object.proto = null;
    try raw.object.set(vm.heap.alloc(), "rawJSON", .{ .string = s });
    raw.object.freeze();
    return raw;
}

// JSON.stringify

const Replacer = union(enum) {
    none,
    func: Value,
    allow_list: []const []const u8,
};

/// The name of a member or the index of an element. Only script needs it as a string.
const Key = union(enum) {
    name: []const u8,
    index: usize,

    fn text(self: Key, vm: *Vm) vm_mod.Error!Value {
        return switch (self) {
            .name => |name| .{ .string = try vm.heap.newString(name) },
            .index => |i| .{ .string = try vm.valueToString(common.number(i)) },
        };
    }
};

/// Longer keys are copied by the usual way.
const max_whole_key = 32;

const Stringifier = struct {
    vm: *Vm,
    out: std.ArrayListUnmanaged(u8) = .empty,
    ancestors: std.ArrayListUnmanaged(Value) = .empty,
    /// Records and their array members alternate. Remember both prototypes
    /// without an inherited toJSON, only until script might have run.
    plain: [2]?*const value.JsObject = @splat(null),
    replacer: Replacer = .none,
    indent: []const u8 = "",

    fn deinit(self: *Stringifier) void {
        self.out.deinit(self.vm.backing);
        self.ancestors.deinit(self.vm.backing);
    }

    fn checkBudget(self: *Stringifier, extra: usize) vm_mod.Error!void {
        if (self.out.items.len + extra > self.vm.limits.max_json_bytes) {
            return self.vm.throwJsError("RangeError", "JSON.stringify output exceeds size budget");
        }
    }

    fn appendByte(self: *Stringifier, b: u8) vm_mod.Error!void {
        try self.checkBudget(1);
        try self.out.append(self.vm.backing, b);
    }

    fn appendSlice(self: *Stringifier, bytes: []const u8) vm_mod.Error!void {
        try self.checkBudget(bytes.len);
        try self.out.appendSlice(self.vm.backing, bytes);
    }

    fn appendIndent(self: *Stringifier, level: usize) vm_mod.Error!void {
        if (self.indent.len == 0) return;
        try self.appendByte('\n');
        var i: usize = 0;
        while (i < level) : (i += 1) {
            try self.appendSlice(self.indent);
        }
    }

    fn appendJsonString(self: *Stringifier, bytes: []const u8) vm_mod.Error!void {
        try self.vm.chargeElements(bytes.len);
        const initial = plainLen(bytes);
        if (initial == bytes.len) {
            try self.checkBudget(bytes.len + 2);
            const dest = try self.out.addManyAsSlice(self.vm.backing, bytes.len + 2);
            dest[0] = '"';
            @memcpy(dest[1..][0..bytes.len], bytes);
            dest[dest.len - 1] = '"';
            return;
        }
        try self.appendByte('"');
        var rest = bytes;
        var len = initial;
        while (true) {
            try self.appendSlice(rest[0..len]);
            rest = rest[len..];
            if (rest.len == 0) break;
            var buf: [6]u8 = undefined;
            var taken: usize = 1;
            try self.appendSlice(switch (rest[0]) {
                '"' => "\\\"",
                '\\' => "\\\\",
                '\n' => "\\n",
                '\r' => "\\r",
                '\t' => "\\t",
                0x08 => "\\b",
                0x0c => "\\f",
                0xED => blk: {
                    taken = 3;
                    // Half of a surrogate pair is not text.
                    if (rest[1] < 0xA0) break :blk rest[0..3];
                    break :blk std.fmt.bufPrint(&buf, "\\u{x:0>4}", .{value.string.decode(rest).cp.?}) catch unreachable;
                },
                else => |c| std.fmt.bufPrint(&buf, "\\u{x:0>4}", .{c}) catch unreachable,
            });
            rest = rest[taken..];
            len = plainLen(rest);
        }
        try self.appendByte('"');
    }

    fn pushAncestor(self: *Stringifier, val: Value) vm_mod.Error!void {
        for (self.ancestors.items) |a| {
            if (a.strictEquals(val)) return self.vm.throwJsError("TypeError", "Converting circular structure to JSON");
        }
        try self.ancestors.append(self.vm.backing, val);
    }

    fn popAncestor(self: *Stringifier) void {
        _ = self.ancestors.pop();
    }

    /// The value to write for `raw_val`.
    fn prepareValue(self: *Stringifier, holder: Value, key: Key, raw_val: Value) vm_mod.Error!Value {
        try self.vm.chargeElements(budget.text_cost);
        var val = raw_val;
        // Nothing is asked of these.
        if (self.replacer != .func) switch (val) {
            .undefined, .null_val, .bool_val, .number, .string => return val,
            else => {},
        };
        if ((val.isObjectLike() or val == .bigint) and !try self.lacksToJson(val)) {
            self.plain = @splat(null);
            const to_json = try self.vm.getNamed(val, "toJSON");
            if (to_json.isCallable()) val = try self.vm.callValue(to_json, val, &.{try key.text(self.vm)});
        }
        if (self.replacer == .func) {
            self.plain = @splat(null);
            val = try self.vm.callValue(self.replacer.func, holder, &.{ try key.text(self.vm), val });
        }
        if (val == .object) if (val.object.primitive()) |p| {
            self.plain = @splat(null);
            switch (p) {
                .bigint, .bool_val => return p,
                .number => return .{ .number = try self.vm.toNumber(val) },
                .string => return .{ .string = try self.vm.valueToString(val) },
                else => {},
            }
        };
        return val;
    }

    /// Whether an ordinary object or array has no `toJSON`. False means to look closer.
    fn lacksToJson(self: *Stringifier, val: Value) vm_mod.Error!bool {
        const own: ?*const value.JsObject, const proto = switch (val) {
            .object => |o| .{ o, o.proto },
            .array => |a| .{ a.props, if (a.props) |p| p.proto else self.vm.realm.array_proto },
            else => return false,
        };
        if (own) |o| {
            if (val == .object and o.rare != null and (o.owner() != null or internal.namesOf(o) != null)) return false;
            if (o.rare == null and o.props.items.len <= value.JsObject.max_data_properties) {
                for (o.props.items) |*p| if (value.sameKey(p.key, "toJSON")) return false;
            } else if (try self.vm.findOwn(o, "toJSON") != null) return false;
        }
        const first = proto orelse return true;
        const cached = &self.plain[@intFromBool(val == .array)];
        if (first == cached.*) return true;
        var cur: ?*const value.JsObject = first;
        while (cur) |o| : (cur = o.proto) {
            if (internal.namesOf(o) != null) return false;
            if (o.owner()) |owner| if (owner != .array) return false;
        }
        if (try self.vm.find(first, "toJSON") != null) return false;
        cached.* = first;
        return true;
    }

    fn isOmitted(val: Value) bool {
        return val == .undefined or val == .symbol or val.isCallable();
    }

    fn serializeVal(self: *Stringifier, val: Value, depth: usize) vm_mod.Error!void {
        if (depth >= self.vm.limits.max_json_depth) {
            return self.vm.throwJsError("RangeError", "JSON.stringify maximum nesting depth exceeded");
        }
        switch (val) {
            .null_val => try self.appendSlice("null"),
            .bool_val => |b| try self.appendSlice(if (b) "true" else "false"),
            .number => |n| {
                if (std.math.isNan(n) or std.math.isInf(n)) {
                    try self.appendSlice("null");
                } else if (shortNumber(n)) |short| {
                    try self.appendSlice(short.text());
                } else if (@abs(n) >= 1e-6 and @abs(n) < 1e21) {
                    // Number::toString uses fixed notation here. The same shortest
                    // digits as formatNumberAlloc, without an allocated copy.
                    var buf: [64]u8 = undefined;
                    try self.appendSlice(std.fmt.float.render(&buf, n, .{ .mode = .decimal }) catch unreachable);
                } else {
                    const s = try value.formatNumberAlloc(self.vm.backing, n);
                    defer self.vm.backing.free(s);
                    try self.appendSlice(s);
                }
            },
            .bigint => return self.vm.throwJsError("TypeError", "Do not know how to serialize a BigInt"),
            .string => |s| try self.appendJsonString(s.bytes),
            else => {
                if (RawText.of(val)) |raw| return try self.appendSlice(raw.text.string.bytes);
                try self.pushAncestor(val);
                defer self.popAncestor();
                if (try common.isArray(self.vm, val)) try self.serializeArray(val, depth) else try self.serializeObject(val, depth);
            },
        }
    }

    fn serializeArray(self: *Stringifier, val: Value, depth: usize) vm_mod.Error!void {
        const len = try arrays.lengthOf(self.vm, val);
        if (len == 0) return try self.appendSlice("[]");
        try self.appendByte('[');
        for (0..len) |i| {
            // `toJSON` and the replacer can change the array.
            const item = (if (val == .array) val.array.at(i) else null) orelse blk: {
                self.plain = @splat(null);
                break :blk try arrays.get(self.vm, val, i);
            };
            if (i > 0) try self.appendByte(',');
            try self.appendIndent(depth + 1);
            if (self.replacer == .none and item == .number) {
                try self.vm.chargeElements(budget.text_cost);
                try self.serializeVal(item, depth + 1);
                continue;
            }
            const prepared = try self.prepareValue(val, .{ .index = i }, item);
            if (isOmitted(prepared)) try self.appendSlice("null") else try self.serializeVal(prepared, depth + 1);
        }
        try self.appendIndent(depth);
        try self.appendByte(']');
    }

    fn serializeObject(self: *Stringifier, val: Value, depth: usize) vm_mod.Error!void {
        try self.appendByte('{');
        var first = true;
        // The keys are listed first, as getters and the replacer can change the object.
        if (self.replacer == .allow_list) {
            for (self.replacer.allow_list) |key| try self.serializeMember(val, key, null, depth, &first);
        } else if (val == .object) {
            const obj = val.object;
            if (self.replacer == .none) if (obj.dataProperties()) |props| {
                try self.vm.chargeElements(budget.property_cost * props.len);
                // A child can run script. Snapshot only the enumerable keys,
                // then read each current value, even if its descriptor changed.
                var keys: [value.JsObject.max_data_properties][]const u8 = undefined;
                var count: usize = 0;
                for (props) |*p| {
                    if (!p.enumerable) continue;
                    keys[count] = p.key;
                    count += 1;
                }
                for (keys[0..count], 0..) |key, i| {
                    const own = dataAt(obj, i, key) orelse
                        if (try self.vm.findOwnNear(obj, i, key)) |p| if (p.isAccessor()) null else p.val else null;
                    try self.serializeMember(val, key, own, depth, &first);
                }
                if (!first) try self.appendIndent(depth);
                return self.appendByte('}');
            };
            const keys = try objects.orderedKeys(self.vm, obj);
            defer self.vm.backing.free(keys);
            var hidden: std.DynamicBitSetUnmanaged = .{};
            defer hidden.deinit(self.vm.backing);
            for (keys, 0..) |key, i| {
                if ((try self.vm.findOwnNear(obj, i, key)).?.enumerable) continue;
                if (hidden.bit_length == 0) try hidden.resize(self.vm.backing, keys.len, false);
                hidden.set(i);
            }
            for (keys, 0..) |key, i| {
                if (hidden.bit_length > 0 and hidden.isSet(i)) continue;
                const own = if (try self.vm.findOwnNear(obj, i, key)) |p| if (p.isAccessor()) null else p.val else null;
                try self.serializeMember(val, key, own, depth, &first);
            }
        } else {
            self.plain = @splat(null);
            const keys = try self.vm.heap.newArray();
            try objects.enumerableKeys(self.vm, val, keys);
            for (keys.items.items) |key| try self.serializeMember(val, key.string.bytes, null, depth, &first);
        }
        if (!first) try self.appendIndent(depth);
        try self.appendByte('}');
    }

    /// The value of the property at `index` if that is still the one whose key was listed.
    inline fn dataAt(obj: *const value.JsObject, index: usize, key: []const u8) ?Value {
        if (index >= obj.props.items.len) return null;
        const p = &obj.props.items[index];
        if (p.key.ptr != key.ptr or p.key.len != key.len or p.getter != null or p.setter != null or p.lazy != null) return null;
        return p.val;
    }

    /// `known` is the value, when it is known without running script.
    fn serializeMember(self: *Stringifier, holder: Value, key: []const u8, known: ?Value, depth: usize, first: *bool) vm_mod.Error!void {
        const val = known orelse blk: {
            self.plain = @splat(null);
            break :blk try self.vm.getProperty(holder, .{ .string = try self.vm.heap.newString(key) });
        };
        const prepared = try self.prepareValue(holder, .{ .name = key }, val);
        if (isOmitted(prepared)) return;
        const is_first = first.*;
        first.* = false;
        if (self.indent.len == 0 and key.len <= max_whole_key and plainLen(key) == key.len) {
            // Most members: a comma, the key in quotes and a colon at once.
            try self.vm.chargeElements(key.len);
            const len = key.len + 3 + @intFromBool(!is_first);
            try self.checkBudget(len);
            var dest = try self.out.addManyAsSlice(self.vm.backing, len);
            if (!is_first) {
                dest[0] = ',';
                dest = dest[1..];
            }
            dest[0] = '"';
            for (dest[1..][0..key.len], key) |*to, c| to.* = c;
            dest[key.len + 1 ..][0..2].* = "\":".*;
        } else {
            if (!is_first) try self.appendByte(',');
            try self.appendIndent(depth + 1);
            try self.appendJsonString(key);
            try self.appendSlice(if (self.indent.len > 0) ": " else ":");
        }
        try self.serializeVal(prepared, depth + 1);
    }
};

/// The text of a number that takes no search for its shortest digits.
const Short = struct {
    buf: [20]u8,
    start: u8,

    fn text(self: *const Short) []const u8 {
        return self.buf[self.start..];
    }

    fn put(self: *Short, char: u8) void {
        self.start -= 1;
        self.buf[self.start] = char;
    }
};

/// Integers, and numbers with few decimals. Null for any other.
fn shortNumber(n: f64) ?Short {
    const size = @abs(n);
    if (!(size < 1e15)) return null;
    var decimals: usize = 0;
    var digits: u64 = @intFromFloat(size);
    if (@as(f64, @floatFromInt(digits)) != size) {
        if (size >= 1e11 or size < 1e-3) return null;
        // No two decimal numbers of at most 15 digits are the same f64, and a quotient of two exact
        // numbers is the nearest one. So the first that gives `size` back has its shortest digits.
        digits = while (decimals < max_decimals) {
            decimals += 1;
            const scaled = @round(size * powers_of_ten[decimals]);
            if (scaled / powers_of_ten[decimals] == size) break @intFromFloat(scaled);
        } else return null;
    }
    var short: Short = .{ .buf = undefined, .start = 20 };
    for (0..decimals) |_| {
        short.put('0' + @as(u8, @intCast(digits % 10)));
        digits /= 10;
    }
    if (decimals > 0) short.put('.');
    while (true) {
        short.put('0' + @as(u8, @intCast(digits % 10)));
        digits /= 10;
        if (digits == 0) break;
    }
    if (n < 0) short.put('-');
    return short;
}

const max_decimals = 4;

/// The keys that a replacer array allows, in its order. The caller frees the map.
fn allowedKeys(vm: *Vm, list: Value) vm_mod.Error!std.StringArrayHashMapUnmanaged(void) {
    var keys: std.StringArrayHashMapUnmanaged(void) = .empty;
    errdefer keys.deinit(vm.backing);
    for (0..try arrays.lengthOf(vm, list)) |i| {
        const item = try arrays.get(vm, list, i);
        const inner = if (item == .object) item.object.primitive() orelse continue else item;
        if (inner != .string and inner != .number) continue;
        const key = (try vm.valueToString(item)).bytes;
        try vm.chargeElements(4 + key.len / 16);
        try keys.put(vm.backing, key, {});
    }
    return keys;
}

pub fn stringify(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const rep = common.arg(args, 1);
    var allowed: std.StringArrayHashMapUnmanaged(void) = .empty;
    defer allowed.deinit(vm.backing);
    var replacer: Replacer = .none;
    if (rep.isCallable()) {
        replacer = .{ .func = rep };
    } else if (try common.isArray(vm, rep)) {
        allowed = try allowedKeys(vm, rep);
        replacer = .{ .allow_list = allowed.keys() };
    }

    var indent_buf: [10]u8 = undefined;
    var indent: []const u8 = "";
    if (args.len >= 3) {
        var sp = args[2];
        if (sp == .object) if (sp.object.primitive()) |primitive| switch (primitive) {
            .number => {
                const n = try vm.toNumber(sp);
                sp = .{ .number = n };
            },
            .string => {
                const text = try vm.valueToString(sp);
                sp = .{ .string = text };
            },
            else => {},
        };
        if (sp == .number) {
            const n = try vm.toIntegerOrInfinity(sp);
            const count: usize = @intFromFloat(std.math.clamp(n, 0, 10));
            @memset(indent_buf[0..count], ' ');
            indent = indent_buf[0..count];
        } else if (sp == .string) {
            indent = (try vm.substring(sp.string, 0, @min(sp.string.len, 10))).bytes;
        }
    }

    var st = Stringifier{
        .vm = vm,
        .replacer = replacer,
        .indent = indent,
    };
    defer st.deinit();

    const root = common.arg(args, 0);
    // Only a replacer function receives the wrapper as its this value.
    const holder: Value = if (replacer == .func) blk: {
        const wrapper = try vm.heap.newObject(vm.realm.object_proto);
        try wrapper.set(vm.heap.alloc(), "", root);
        break :blk .{ .object = wrapper };
    } else .undefined;
    const root_val = try st.prepareValue(holder, .{ .name = "" }, root);
    if (Stringifier.isOmitted(root_val)) return .undefined;

    try st.serializeVal(root_val, 0);
    return .{ .string = try vm.heap.newString(st.out.items) };
}
