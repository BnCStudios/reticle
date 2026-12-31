//! Iterator: its constructor, `from`, the methods that use up an iterator, and those
//! that make a new one of it. `iterator_joins.zig` has `concat`, `zip` and `zipKeyed`.

const std = @import("std");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const internal = @import("../value/internal.zig");
const joins = @import("iterator_joins.zig");
const objects = @import("../vm/objects.zig");
const records = @import("iterator_records.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Method = common.Method;
const Record = records.Record;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

const max_safe_integer = 9007199254740991;

pub fn install(vm: *Vm) Error!void {
    const proto = vm.realm.iterator_proto;
    const ctor = try install_fn.constructor(vm, "Iterator", 0, native(construct), proto);
    vm.realm.iterator_ctor = ctor;
    const statics = try install_fn.statics(vm, ctor);
    try install_fn.method(vm, statics, "from", 1, native(from));
    try joins.install(vm, statics);

    const methods = [_]struct { []const u8, u8, value.NativeFnPtr }{
        .{ "chunks", 1, native(chunks) },
        .{ "drop", 1, native(limited(.drop)) },
        .{ "every", 1, native(consumer(.every)) },
        .{ "filter", 1, native(transformed(.filter)) },
        .{ "find", 1, native(consumer(.find)) },
        .{ "flatMap", 1, native(transformed(.flat_map)) },
        .{ "forEach", 1, native(consumer(.for_each)) },
        .{ "includes", 1, native(includes) },
        .{ "join", 1, native(join) },
        .{ "map", 1, native(transformed(.map)) },
        .{ "reduce", 1, native(reduce) },
        .{ "some", 1, native(consumer(.some)) },
        .{ "take", 1, native(limited(.take)) },
        .{ "toArray", 0, native(toArray) },
        .{ "windows", 1, native(windows) },
    };
    for (methods) |method| try install_fn.method(vm, proto, method[0], method[1], method[2]);

    // Accessors, so that old scripts can still assign these two on objects that
    // inherit from this one.
    try accessor(vm, .{ .string = try vm.heap.newString("constructor") }, "constructor", .constructor);
    try accessor(vm, .{ .symbol = vm.sym_to_string_tag }, "[Symbol.toStringTag]", .tag);

    vm.realm.iterator_helper_proto = try vm.heap.newObject(proto);
    try install_fn.method(vm, vm.realm.iterator_helper_proto, "next", 0, native(helperNext));
    try install_fn.method(vm, vm.realm.iterator_helper_proto, "return", 0, native(helperReturn));
    try install_fn.toStringTag(vm, vm.realm.iterator_helper_proto, "Iterator Helper");

    vm.realm.wrapped_iterator_proto = try vm.heap.newObject(proto);
    try install_fn.method(vm, vm.realm.wrapped_iterator_proto, "next", 0, native(wrappedNext));
    try install_fn.method(vm, vm.realm.wrapped_iterator_proto, "return", 0, native(wrappedReturn));
}

fn construct(vm: *Vm, _: Value, _: []const Value) Error!Value {
    const new_target = instances.takeNewTarget(vm);
    if (new_target == .undefined or new_target.strictEquals(.{ .native_fn = vm.realm.iterator_ctor })) {
        return vm.throwJsError("TypeError", "Iterator cannot be constructed directly");
    }
    return .{ .object = try vm.heap.newObject(try instances.instanceProto(vm, new_target, .iterator_proto)) };
}

const Accessor = enum { constructor, tag };

fn accessor(vm: *Vm, key: Value, comptime name: []const u8, comptime what: Accessor) Error!void {
    const Pair = struct {
        fn get(v: *Vm, _: Value, _: []const Value) Error!Value {
            return switch (what) {
                .constructor => .{ .native_fn = v.realm.iterator_ctor },
                .tag => .{ .string = try v.heap.newString("Iterator") },
            };
        }

        /// `SetterThatIgnoresPrototypeProperties`
        fn set(v: *Vm, this_val: Value, args: []const Value) Error!Value {
            if (!this_val.isObjectLike()) return v.throwJsError("TypeError", "Receiver is not an object");
            if (this_val == .object and this_val.object == v.realm.iterator_proto) {
                return v.throwJsError("TypeError", "Cannot assign to read only property '" ++ name ++ "'");
            }
            const own_key: Value = switch (what) {
                .constructor => .{ .string = try v.heap.newString(name) },
                .tag => .{ .symbol = v.sym_to_string_tag },
            };
            if (!try hasOwn(v, this_val, own_key)) {
                try v.defineData(this_val, own_key, arg(args, 0));
            } else if (!try v.setPropertyChecked(this_val, own_key, arg(args, 0), this_val)) {
                return v.throwJsError("TypeError", "Cannot assign to read only property '" ++ name ++ "'");
            }
            return .undefined;
        }
    };
    _ = try objects.defineOwnProperty(vm, .{ .object = vm.realm.iterator_proto }, key, .{
        .has_get = true,
        .getter = .{ .native_fn = try vm.heap.newBuiltin("get " ++ name, native(Pair.get), null, 0) },
        .has_set = true,
        .setter = .{ .native_fn = try vm.heap.newBuiltin("set " ++ name, native(Pair.set), null, 1) },
        .has_enumerable = true,
        .has_configurable = true,
        .configurable = true,
    });
}

fn hasOwn(vm: *Vm, obj: Value, key: Value) Error!bool {
    if (key == .symbol) {
        const props = objects.props(obj) orelse return false;
        return try vm.findOwnSymbol(props, key.symbol) != null;
    }
    return try objects.ownProperty(vm, obj, key.string.bytes) != null;
}

// ---------------------------------------------------------------------------
// Iterator.from
// ---------------------------------------------------------------------------

const Wrapped = internal.Slot(struct { record: Record }, "wrapped iterator");

fn from(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const record = try records.flattenable(vm, arg(args, 0), .iterate_strings);
    if (try vm.ordinaryHasInstance(.{ .native_fn = vm.realm.iterator_ctor }, record.iterator)) return record.iterator;
    return try Wrapped.create(vm, vm.realm.wrapped_iterator_proto, .{ .record = record });
}

fn wrappedNext(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const record = (try Wrapped.need(vm, this_val)).record;
    return try vm.callValue(record.next, record.iterator, &.{});
}

fn wrappedReturn(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const iterator = (try Wrapped.need(vm, this_val)).record.iterator;
    const method = try vm.getNamed(iterator, "return");
    if (method.isNullish()) return try vm.makeIterResult(.undefined, true);
    return try vm.callValue(method, iterator, &.{});
}

// ---------------------------------------------------------------------------
// Methods that use up the iterator
// ---------------------------------------------------------------------------

fn requireObject(vm: *Vm, this_val: Value) Error!Record {
    if (!this_val.isObjectLike()) return vm.throwJsError("TypeError", "Receiver is not an object");
    return .{ .iterator = this_val };
}

/// The iterator `this_val` and a function argument. Without a function the iterator
/// is closed.
fn withCallback(vm: *Vm, this_val: Value, callback: Value) Error!Record {
    const unread = try requireObject(vm, this_val);
    if (!callback.isCallable()) return unread.reject(vm, "TypeError", "Callback is not a function");
    return try .direct(vm, this_val);
}

const Consumer = enum { every, find, for_each, some };

fn consumer(comptime what: Consumer) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
            const callback = arg(args, 0);
            const record = try withCallback(vm, this_val, callback);
            var counter: f64 = 0;
            while (try record.stepValue(vm)) |val| : (counter += 1) {
                const result = vm.callHolding(.{ record, val }, callback, .undefined, &.{ val, .{ .number = counter } }) catch |err| return record.fail(vm, err);
                const found = switch (what) {
                    .for_each => continue,
                    .every => !result.isTruthy(),
                    .find, .some => result.isTruthy(),
                };
                if (!found) continue;
                try record.close(vm);
                return switch (what) {
                    .find => val,
                    else => .{ .bool_val = what == .some },
                };
            }
            return switch (what) {
                .find, .for_each => .undefined,
                .every, .some => .{ .bool_val = what == .every },
            };
        }
    }.call;
}

fn reduce(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const callback = arg(args, 0);
    const record = try withCallback(vm, this_val, callback);
    var counter: f64 = 0;
    var acc = if (args.len > 1) args[1] else first: {
        counter = 1;
        break :first try record.stepValue(vm) orelse
            return vm.throwJsError("TypeError", "Reduce of an empty iterator with no initial value");
    };
    while (try record.stepValue(vm)) |val| : (counter += 1) {
        acc = vm.callHolding(.{record}, callback, .undefined, &.{ acc, val, .{ .number = counter } }) catch |err| return record.fail(vm, err);
    }
    return acc;
}

fn toArray(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    _ = try requireObject(vm, this_val);
    const record: Record = try .direct(vm, this_val);
    const out = try vm.heap.newArray();
    while (try record.stepValue(vm)) |val| try vm.appendTo(out, val);
    return .{ .array = out };
}

fn isTooLarge(count: f64) bool {
    return std.math.isFinite(count) and count > max_safe_integer;
}

fn includes(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const unread = try requireObject(vm, this_val);
    var to_skip: f64 = 0;
    if (arg(args, 1) != .undefined) {
        if (args[1] != .number or std.math.isNan(args[1].number) or @trunc(args[1].number) != args[1].number) {
            return unread.reject(vm, "TypeError", "The number of skipped elements must be an integer");
        }
        to_skip = args[1].number;
        if (to_skip < 0 or isTooLarge(to_skip)) return unread.reject(vm, "RangeError", "Invalid number of skipped elements");
    }
    const record: Record = try .direct(vm, this_val);
    while (try record.stepValue(vm)) |val| {
        if (to_skip > 0) {
            to_skip -= 1;
            continue;
        }
        try vm.chargeBytes(Vm.comparedBytes(val));
        if (!val.sameValueZero(arg(args, 0))) continue;
        try record.close(vm);
        return .{ .bool_val = true };
    }
    return .{ .bool_val = false };
}

fn join(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const unread = try requireObject(vm, this_val);
    const separator = if (arg(args, 0) == .undefined) "," else (vm.valueToString(args[0]) catch |err| return unread.fail(vm, err)).bytes;
    const record: Record = try .direct(vm, this_val);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    var is_first = true;
    while (try record.stepValue(vm)) |val| {
        if (!is_first) try out.appendSlice(vm.backing, separator);
        is_first = false;
        if (!val.isNullish()) {
            const text = vm.valueToString(val) catch |err| return record.fail(vm, err);
            try out.appendSlice(vm.backing, text.bytes);
        }
        if (out.items.len > vm.limits.heap.max_string_bytes) return error.StringLimitExceeded;
    }
    try vm.chargeBytes(out.items.len);
    return .{ .string = try vm.heap.newString(out.items) };
}

// ---------------------------------------------------------------------------
// Iterator Helpers
// ---------------------------------------------------------------------------

const Callback = struct { function: Value, counter: f64 = 0 };

/// Where a helper gets its values from.
const Source = union(enum) {
    map: Callback,
    filter: Callback,
    flat_map: struct { callback: Callback, inner: ?Record = null },
    /// How many values are still to come.
    take: f64,
    /// How many values are still to be left out.
    drop: f64,
    concat: joins.Concat,
    zip: joins.Zip,
    chunks: Group,
    windows: Group,
};

/// Values that come in one array.
const Group = struct {
    size: usize,
    /// The last values of `windows`, which the next array begins with.
    kept: ?*value.JsArray = null,
    allows_partial: bool = false,
    /// The iterator is used up.
    is_over: bool = false,
};

const Helper = struct {
    state: enum { unstarted, suspended, running, done } = .unstarted,
    /// Unused in helpers that have several.
    underlying: Record = .{ .iterator = .undefined },
    source: Source,
};

const HelperSlot = internal.Slot(Helper, "Iterator Helper");

fn createHelper(vm: *Vm, underlying: Record, source: Source) Error!Value {
    return try HelperSlot.create(vm, vm.realm.iterator_helper_proto, .{ .underlying = underlying, .source = source });
}

/// A helper that has no single iterator under it.
pub fn createJoin(vm: *Vm, source: Source) Error!Value {
    return try HelperSlot.create(vm, vm.realm.iterator_helper_proto, .{ .source = source });
}

fn transformed(comptime what: enum { map, filter, flat_map }) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
            const callback: Callback = .{ .function = arg(args, 0) };
            const record = try withCallback(vm, this_val, callback.function);
            return try createHelper(vm, record, switch (what) {
                .map => .{ .map = callback },
                .filter => .{ .filter = callback },
                .flat_map => .{ .flat_map = .{ .callback = callback } },
            });
        }
    }.call;
}

fn limited(comptime what: enum { take, drop }) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
            const unread = try requireObject(vm, this_val);
            const limit = vm.toNumber(arg(args, 0)) catch |err| return unread.fail(vm, err);
            if (std.math.isNan(limit) or @trunc(limit) < 0 or isTooLarge(limit)) return unread.reject(vm, "RangeError", "Invalid limit");
            const count = @trunc(limit);
            return try createHelper(vm, try .direct(vm, this_val), if (what == .take) .{ .take = count } else .{ .drop = count });
        }
    }.call;
}

fn sizeArg(vm: *Vm, unread: Record, val: Value) Error!usize {
    if (val != .number or !std.math.isFinite(val.number) or @trunc(val.number) != val.number) return unread.reject(vm, "TypeError", "The size must be an integer");
    if (val.number < 1 or val.number > std.math.maxInt(u32)) return unread.reject(vm, "RangeError", "Invalid size");
    return @intFromFloat(val.number);
}

fn chunks(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const size = try sizeArg(vm, try requireObject(vm, this_val), arg(args, 0));
    return try createHelper(vm, try .direct(vm, this_val), .{ .chunks = .{ .size = size } });
}

fn windows(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const unread = try requireObject(vm, this_val);
    var group: Group = .{ .size = try sizeArg(vm, unread, arg(args, 0)), .kept = try vm.heap.newArray() };
    const undersized = arg(args, 1);
    if (undersized != .undefined) {
        const word = if (undersized == .string) undersized.string.bytes else "";
        group.allows_partial = std.mem.eql(u8, word, "allow-partial");
        if (!group.allows_partial and !std.mem.eql(u8, word, "only-full")) return unread.reject(vm, "TypeError", "Expected 'only-full' or 'allow-partial'");
    }
    return try createHelper(vm, try .direct(vm, this_val), .{ .windows = group });
}

fn helperNext(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const helper = try HelperSlot.need(vm, this_val);
    switch (helper.state) {
        .running => return vm.throwJsError("TypeError", "Iterator Helper is already running"),
        .done => return try vm.makeIterResult(.undefined, true),
        .unstarted, .suspended => {},
    }
    helper.state = .running;
    errdefer helper.state = .done;
    const val = try advance(vm, helper);
    helper.state = if (val == null) .done else .suspended;
    return try vm.makeIterResult(val orelse .undefined, val == null);
}

fn helperReturn(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const helper = try HelperSlot.need(vm, this_val);
    switch (helper.state) {
        .running => return vm.throwJsError("TypeError", "Iterator Helper is already running"),
        .done => return try vm.makeIterResult(.undefined, true),
        // Nothing of the helper runs before its first value.
        .unstarted => helper.state = .done,
        .suspended => helper.state = .running,
    }
    defer helper.state = .done;
    switch (helper.source) {
        .map, .filter, .take, .drop => try helper.underlying.close(vm),
        .chunks, .windows => |group| if (!group.is_over) try helper.underlying.close(vm),
        .flat_map => |*flat| {
            if (flat.inner) |inner| inner.close(vm) catch |err| return helper.underlying.fail(vm, err);
            try helper.underlying.close(vm);
        },
        inline .concat, .zip => |*several| try several.close(vm),
    }
    return try vm.makeIterResult(.undefined, true);
}

/// The next value of a helper, or null at its end.
fn advance(vm: *Vm, helper: *Helper) Error!?Value {
    const underlying = helper.underlying;
    switch (helper.source) {
        .map => |*callback| {
            const val = try underlying.stepValue(vm) orelse return null;
            return try apply(vm, underlying, callback, val);
        },
        .filter => |*callback| {
            while (try underlying.stepValue(vm)) |val| {
                if ((try apply(vm, underlying, callback, val)).isTruthy()) return val;
            }
            return null;
        },
        .flat_map => |*flat| while (true) {
            if (flat.inner) |inner| {
                if (inner.stepValue(vm) catch |err| return underlying.fail(vm, err)) |val| return val;
                flat.inner = null;
            }
            const val = try underlying.stepValue(vm) orelse return null;
            const mapped = try apply(vm, underlying, &flat.callback, val);
            flat.inner = records.flattenable(vm, mapped, .reject_strings) catch |err| return underlying.fail(vm, err);
        },
        .take => |*remaining| {
            if (remaining.* == 0) {
                try underlying.close(vm);
                return null;
            }
            remaining.* -= 1;
            return try underlying.stepValue(vm);
        },
        .drop => |*remaining| {
            while (remaining.* > 0) {
                remaining.* -= 1;
                _ = try underlying.step(vm) orelse return null;
            }
            return try underlying.stepValue(vm);
        },
        inline .concat, .zip => |*several| return try several.advance(vm),
        .chunks => |*group| {
            if (group.is_over) return null;
            const chunk = try vm.heap.newArray();
            while (chunk.items.items.len < group.size) {
                try vm.appendTo(chunk, try underlying.stepValue(vm) orelse {
                    group.is_over = true;
                    if (chunk.items.items.len == 0) return null;
                    break;
                });
            }
            return .{ .array = chunk };
        },
        .windows => |*group| {
            if (group.is_over) return null;
            const kept = group.kept.?;
            while (true) {
                const val = try underlying.stepValue(vm) orelse {
                    group.is_over = true;
                    const count = kept.items.items.len;
                    if (!group.allows_partial or count == 0 or count == group.size) return null;
                    return .{ .array = kept };
                };
                if (kept.items.items.len == group.size) _ = kept.items.orderedRemove(0);
                try vm.appendTo(kept, val);
                if (kept.items.items.len == group.size) break;
            }
            try vm.chargeElements(group.size);
            const window = try vm.heap.newArray();
            try window.items.appendSlice(vm.heap.alloc(), kept.items.items);
            return .{ .array = window };
        },
    }
}

fn apply(vm: *Vm, underlying: Record, callback: *Callback, val: Value) Error!Value {
    // Whoever steps a helper calls its `next`, which has the helper as `this`.
    const result = vm.callHolding(.{val}, callback.function, .undefined, &.{ val, .{ .number = callback.counter } }) catch |err| return underlying.fail(vm, err);
    callback.counter += 1;
    return result;
}
