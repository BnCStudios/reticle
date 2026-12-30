const std = @import("std");
const arrays = @import("arrays.zig");
const budget = @import("../vm/budget.zig");
const calls = @import("../vm/calls.zig");
const common = @import("common.zig");
const objects = @import("../vm/objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Difference = calls.Difference;
const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const max_charged_proxies = arrays.max_charged_proxies;
const max_length = arrays.max_length;
const number = common.number;
const relative = common.relative;

// ---- Changing ----

/// What an object and those it inherits from have to search.
const Searched = struct { keys: usize = 0, has_index: bool = false };

fn searchedIn(vm: *Vm, obj: Value) Searched {
    var res = Searched{ .keys = if (objects.props(obj)) |pr| pr.props.items.len else 0 };
    var cur = objects.protoOf(vm, obj);
    for (0..64) |_| {
        const o = cur orelse break;
        res.keys +|= o.props.items.len;
        res.has_index = res.has_index or o.has_index or o.owner() != null;
        cur = o.proto;
    }
    return res;
}

/// More instructions than native code takes to change `count` elements. What
/// accessors, traps and comparisons take is no part of it.
fn changeCost(vm: *Vm, obj: Value, count: usize) usize {
    var keys: usize = 0;
    var cur = obj;
    for (0..max_charged_proxies) |_| {
        if (cur != .proxy) break;
        if (cur.proxy.handler) |handler| keys +|= searchedIn(vm, handler).keys;
        cur = cur.proxy.target;
    }
    if (cur != .proxy) keys +|= searchedIn(vm, cur).keys;
    return count *| (16 +| keys / 2);
}

/// Whether moving elements of an object could throw before all are moved: by an
/// accessor or a trap, or as an element cannot be changed.
fn canThrow(vm: *Vm, obj: Value) Error!bool {
    var cur = obj;
    for (0..64) |_| {
        if (cur == .proxy) {
            const handler = cur.proxy.handler orelse return true;
            if (handler != .object) return true;
            for ([_][]const u8{ "has", "get", "set", "deleteProperty", "getOwnPropertyDescriptor", "defineProperty", "getPrototypeOf" }) |trap| {
                if (try vm.find(handler.object, trap) != null) return true;
            }
            cur = cur.proxy.target;
            continue;
        }
        if (cur != .object) return true;
        const o = cur.object;
        if (!o.extensible or o.primitive() != null) return true;
        if (o.has_index) {
            try vm.chargeElements(o.props.items.len);
            for (o.props.items) |p| {
                if (p.key.len == 0 or !std.ascii.isDigit(p.key[0])) continue;
                if (p.isAccessor() or !p.writable or !p.configurable) return true;
            }
        }
        cur = (o.proto orelse return false).asValue();
    }
    return true;
}

/// Make sure that `count` elements can be moved within an object, and return how
/// much of the budget that may take.
fn payForMoves(vm: *Vm, obj: Value, count: usize) Error!usize {
    if (obj != .array) {
        // Each step pays for itself, but the budget must be enough for all, unless
        // the work can end before that.
        const cost = changeCost(vm, obj, count +| 2);
        if (cost <= vm.limits.max_instructions -| vm.instruction_count) return cost;
        return if (try canThrow(vm, obj)) 0 else error.InstructionLimitExceeded;
    }
    // Only elements that are missing can cost something: each is looked for in the
    // prototypes.
    if (obj.array.isDense()) return 0;
    const searched = searchedIn(vm, obj);
    if (!searched.has_index) return 0;
    const elements = count *| (512 +| 2 *| searched.keys);
    try vm.chargeElements(elements);
    return elements / budget.elements_per_instruction + 64;
}

pub fn push(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    if (arrays.isPlain(obj)) {
        for (args) |item| try arrays.append(vm, obj.array, item);
        return number(obj.array.items.items.len);
    }
    const len = try arrays.lengthOf(vm, obj);
    if (args.len > max_length - len) return vm.throwJsError("TypeError", "Array is too long");
    for (args, len..) |item, i| try arrays.set(vm, obj, i, item);
    try arrays.setLength(vm, obj, len + args.len);
    return number(len + args.len);
}

pub fn pop(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    if (arrays.isPlain(obj)) return obj.array.items.pop() orelse .undefined;
    const len = try arrays.lengthOf(vm, obj);
    if (len == 0) {
        try arrays.setLength(vm, obj, 0);
        return .undefined;
    }
    const item = try arrays.get(vm, obj, len - 1);
    try vm.begin(changeCost(vm, obj, 2));
    defer vm.finish();
    try arrays.delete(vm, obj, len - 1);
    try arrays.setLength(vm, obj, len - 1);
    return item;
}

pub fn shift(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    if (arrays.isPlain(obj)) {
        if (obj.array.items.items.len == 0) return .undefined;
        noteMove(vm, obj.array.items.items.len);
        return obj.array.items.orderedRemove(0);
    }
    const len = try arrays.lengthOf(vm, obj);
    if (len == 0) {
        try arrays.setLength(vm, obj, 0);
        return .undefined;
    }
    const first = try arrays.get(vm, obj, 0);
    try vm.begin(try payForMoves(vm, obj, len));
    defer vm.finish();
    for (1..len) |i| try arrays.setOrDelete(vm, obj, i - 1, try arrays.getIfPresent(vm, obj, i));
    try arrays.delete(vm, obj, len - 1);
    try arrays.setLength(vm, obj, len - 1);
    return first;
}

pub fn unshift(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    if (arrays.isPlain(obj)) {
        if (args.len > vm.limits.heap.max_heap_objects -| obj.array.items.items.len) return error.HeapLimitExceeded;
        noteMove(vm, obj.array.items.items.len);
        try obj.array.items.insertSlice(vm.heap.alloc(), 0, args);
        return number(obj.array.items.items.len);
    }
    const len = try arrays.lengthOf(vm, obj);
    if (args.len > 0) {
        if (args.len > max_length - len) return vm.throwJsError("TypeError", "Array is too long");
        try vm.begin(try payForMoves(vm, obj, len + args.len));
        defer vm.finish();
        try moveBack(vm, obj, 0, len, args.len);
        for (args, 0..) |item, i| try arrays.set(vm, obj, i, item);
    }
    try arrays.setLength(vm, obj, len + args.len);
    return number(len + args.len);
}

/// Account for shifting `count` elements in memory, which is much faster than
/// visiting them.
fn noteMove(vm: *Vm, count: usize) void {
    vm.noteElements(count / 32);
}

/// Move the elements in `start..end` by `distance` towards the end.
fn moveBack(vm: *Vm, obj: Value, start: usize, end: usize, distance: usize) Error!void {
    var i = end;
    while (i > start) {
        i -= 1;
        try arrays.setOrDelete(vm, obj, i + distance, try arrays.getIfPresent(vm, obj, i));
    }
}

fn spliceCount(vm: *Vm, args: []const Value, available: usize) Error!usize {
    if (args.len < 2) return if (args.len == 0) 0 else available;
    const n = try vm.toIntegerOrInfinity(args[1]);
    return @intFromFloat(@min(@max(n, 0), @as(f64, @floatFromInt(available))));
}

pub fn splice(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const len = try arrays.lengthOf(vm, obj);
    const start = try relative(vm, arg(args, 0), len, 0);
    const count = try spliceCount(vm, args, len - start);
    const items = if (args.len > 2) args[2..] else &.{};
    if (items.len > max_length - (len - count)) return vm.throwJsError("TypeError", "Array is too long");
    if (obj == .array) vm.noteElements(count);
    const out = try arrays.createLike(vm, obj, count);
    for (0..count) |i| {
        if (try arrays.getIfPresent(vm, obj, start + i)) |item| try arrays.define(vm, out, i, item);
    }
    try arrays.setLength(vm, out, count);
    if (arrays.isPlain(obj) and obj.array.items.items.len == len) {
        if (items.len > count and items.len - count > vm.limits.heap.max_heap_objects -| len) return error.HeapLimitExceeded;
        if (items.len != count) noteMove(vm, len - start - count);
        try obj.array.items.replaceRange(vm.heap.alloc(), start, count, items);
        return out;
    }
    if (obj == .array) vm.noteElements(len - start);
    const moved = if (items.len == count) 0 else len - start;
    try vm.begin(try payForMoves(vm, obj, moved + items.len));
    defer vm.finish();
    if (items.len < count) {
        for (start + count..len) |i| {
            try arrays.setOrDelete(vm, obj, i - count + items.len, try arrays.getIfPresent(vm, obj, i));
        }
        var i = len;
        while (i > len - count + items.len) {
            i -= 1;
            try arrays.delete(vm, obj, i);
        }
    } else if (items.len > count) {
        try moveBack(vm, obj, start + count, len, items.len - count);
    }
    for (items, start..) |item, i| try arrays.set(vm, obj, i, item);
    try arrays.setLength(vm, obj, len - count + items.len);
    return out;
}

pub fn fill(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const len = try arrays.lengthOf(vm, obj);
    const start = try relative(vm, arg(args, 1), len, 0);
    const end = try relative(vm, arg(args, 2), len, len);
    if (obj == .array) vm.noteElements(end -| start);
    for (start..@max(start, end)) |i| try arrays.set(vm, obj, i, arg(args, 0));
    return obj;
}

pub fn copyWithin(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const len = try arrays.lengthOf(vm, obj);
    const to = try relative(vm, arg(args, 0), len, 0);
    const start = try relative(vm, arg(args, 1), len, 0);
    const end = try relative(vm, arg(args, 2), len, len);
    const count = @min(end -| start, len - to);
    if (obj == .array) vm.noteElements(count);
    try vm.begin(try payForMoves(vm, obj, count));
    defer vm.finish();
    for (0..count) |n| {
        const i = if (start < to) count - 1 - n else n;
        try arrays.setOrDelete(vm, obj, to + i, try arrays.getIfPresent(vm, obj, start + i));
    }
    return obj;
}

pub fn reverse(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const len = try arrays.lengthOf(vm, obj);
    if (obj == .array) vm.noteElements(len);
    const cost = changeCost(vm, obj, 2);
    for (0..len / 2) |i| {
        const lower = try arrays.getIfPresent(vm, obj, i);
        const upper = try arrays.getIfPresent(vm, obj, len - 1 - i);
        if (lower == null and upper == null) continue;
        try vm.begin(cost);
        defer vm.finish();
        try arrays.setOrDelete(vm, obj, i, upper);
        try arrays.setOrDelete(vm, obj, len - 1 - i, lower);
    }
    return obj;
}

const Sorting = struct {
    vm: *Vm,
    compare: ?Value,
    /// What the caller puts the result in.
    out: Value,
    /// Both parts of the merge. Together they always have every element.
    list: []const Item = &.{},
    scratch: []const Item = &.{},

    /// An element and, when there is no comparison function, its text.
    const Item = struct { val: Value, text: []const u8 = "" };

    pub fn outOfOrder(self: Sorting, a: Item, b: Item) Error!bool {
        try self.vm.chargeElements(16);
        const compare = self.compare orelse return try self.vm.orderText(a.text, b.text) == .gt;
        return try self.vm.toNumber(try self.vm.callHolding(.{ self.out, self.list, self.scratch }, compare, .undefined, &.{ a.val, b.val })) > 0;
    }

    /// Sort in place. Undefined goes to the end without being compared.
    fn run(self: Sorting, items: []Value) Error!void {
        const vm = self.vm;
        const list = try vm.backing.alloc(Item, items.len);
        defer vm.backing.free(list);
        var defined: usize = 0;
        for (items) |val| {
            if (val == .undefined) continue;
            list[defined] = .{ .val = val, .text = if (self.compare == null) (try vm.valueToString(val)).bytes else "" };
            defined += 1;
        }
        const scratch = try vm.backing.alloc(Item, defined);
        defer vm.backing.free(scratch);
        @memcpy(scratch, list[0..defined]);
        var sorting = self;
        sorting.list = list[0..defined];
        sorting.scratch = scratch;
        var difference = if (self.compare) |compare| Difference.of(vm, compare) else null;
        if (difference) |*known| {
            try common.mergeSort(Item, list[0..defined], scratch, ByDifference{ .sorting = sorting, .difference = known });
        } else try common.mergeSort(Item, list[0..defined], scratch, sorting);
        for (list[0..defined], items[0..defined]) |item, *out| out.* = item.val;
        @memset(items[defined..], .undefined);
    }

    /// For a comparison function that only returns the difference of two numbers.
    const ByDifference = struct {
        sorting: Sorting,
        difference: *Difference,

        pub inline fn outOfOrder(self: ByDifference, a: Item, b: Item) Error!bool {
            const vm = self.sorting.vm;
            if (a.val != .number or b.val != .number) return try self.sorting.outOfOrder(a, b);
            if (self.difference.take(vm, a.val.number, b.val.number)) |res| return res > 0;
            const before = Difference.start(vm);
            const res = try self.sorting.outOfOrder(a, b);
            self.difference.learn(vm, before);
            return res;
        }
    };
};

pub fn sort(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const compare = try common.comparator(vm, args);
    const obj = try vm.toObject(this_val);
    const len = try arrays.lengthOf(vm, obj);
    if (obj == .array) vm.noteElements(len);
    // Sort a copy: the comparison can call script that changes the array.
    var items: std.ArrayListUnmanaged(Value) = .empty;
    defer items.deinit(vm.backing);
    for (0..len) |i| {
        if (try arrays.getIfPresent(vm, obj, i)) |item| try items.append(vm.backing, item);
    }
    try (Sorting{ .vm = vm, .compare = compare, .out = obj }).run(items.items);
    try vm.begin(changeCost(vm, obj, len));
    defer vm.finish();
    for (items.items, 0..) |item, i| try arrays.set(vm, obj, i, item);
    for (items.items.len..len) |i| {
        if (try vm.hasProperty(obj, number(i))) try arrays.delete(vm, obj, i);
    }
    return obj;
}

// ---- Changed copies ----

/// All elements of an object, in a new array.
fn copyOf(vm: *Vm, obj: Value, len: usize) Error!*value.JsArray {
    if (len > std.math.maxInt(u32) or len > vm.limits.max_collection_entries) {
        return vm.throwJsError("RangeError", "Array exceeds collection limit");
    }
    if (obj == .array) vm.noteElements(len);
    const out = try vm.heap.newArray();
    try arrays.reserve(vm, .{ .array = out }, len);
    for (0..len) |i| try out.items.append(vm.heap.alloc(), try arrays.get(vm, obj, i));
    return out;
}

pub fn toReversed(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const len = try arrays.lengthOf(vm, obj);
    if (len > vm.limits.max_collection_entries) return vm.throwJsError("RangeError", "Array exceeds collection limit");
    if (obj == .array) vm.noteElements(len);
    const out = try vm.heap.newArray();
    try arrays.reserve(vm, .{ .array = out }, len);
    for (0..len) |i| try out.items.append(vm.heap.alloc(), try arrays.get(vm, obj, len - 1 - i));
    return .{ .array = out };
}

pub fn toSorted(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const compare = try common.comparator(vm, args);
    const obj = try vm.toObject(this_val);
    const out = try copyOf(vm, obj, try arrays.lengthOf(vm, obj));
    // Script has no way to get at the copy yet.
    try (Sorting{ .vm = vm, .compare = compare, .out = .{ .array = out } }).run(out.items.items);
    return .{ .array = out };
}

pub fn toSpliced(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const len = try arrays.lengthOf(vm, obj);
    const start = try relative(vm, arg(args, 0), len, 0);
    const count = try spliceCount(vm, args, len - start);
    const items = if (args.len > 2) args[2..] else &.{};
    if (items.len > max_length - (len - count)) return vm.throwJsError("TypeError", "Array is too long");
    if (len - count + items.len > vm.limits.max_collection_entries) {
        return vm.throwJsError("RangeError", "Array exceeds collection limit");
    }
    if (obj == .array) vm.noteElements(len);
    const alloc = vm.heap.alloc();
    const out = try vm.heap.newArray();
    for (0..start) |i| try out.items.append(alloc, try arrays.get(vm, obj, i));
    try out.items.appendSlice(alloc, items);
    for (start + count..len) |i| try out.items.append(alloc, try arrays.get(vm, obj, i));
    return .{ .array = out };
}

pub fn with(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const len = try arrays.lengthOf(vm, obj);
    const index = try common.elementIndex(vm, arg(args, 0), len) orelse return vm.throwJsError("RangeError", "Invalid index");
    if (len > vm.limits.max_collection_entries) return vm.throwJsError("RangeError", "Array exceeds collection limit");
    if (obj == .array) vm.noteElements(len);
    const out = try vm.heap.newArray();
    try arrays.reserve(vm, .{ .array = out }, len);
    for (0..len) |i| {
        try out.items.append(vm.heap.alloc(), if (i == index) arg(args, 1) else try arrays.get(vm, obj, i));
    }
    return .{ .array = out };
}
