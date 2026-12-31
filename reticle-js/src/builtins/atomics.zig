//! Atomics. An engine has one thread, and nothing else gets at its memory, so that every
//! plain access is atomic. That thread cannot be put to sleep either: `wait` throws, and
//! only `waitAsync` waits.

const std = @import("std");
const bigint_builtins = @import("bigint.zig");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const typed_arrays = @import("typed_arrays.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const JsTypedArray = value.JsTypedArray;
const Kind = value.TypedArrayKind;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

/// A promise of `waitAsync` that nothing has settled yet. `Vm.waiters` has them in the
/// order in which they came.
pub const Waiter = struct {
    buffer: *value.JsArrayBuffer,
    /// Where in the buffer the element is.
    offset: usize,
    promise: *value.JsPromise,
    /// The time of `Vm.nowMs` at which waiting ends.
    deadline: ?i64,
};

/// What settling the promise of a waiter costs apart from its jobs, in elements.
const settle_cost = 8;

pub fn make(vm: *Vm) Error!Value {
    const namespace = try vm.heap.newObject(vm.realm.object_proto);
    try install_fn.toStringTag(vm, namespace, "Atomics");
    inline for (.{
        .{ "add", 3, modify(.add) },              .{ "and", 3, modify(.bit_and) },
        .{ "compareExchange", 4, exchangeEqual }, .{ "exchange", 3, modify(.exchange) },
        .{ "isLockFree", 1, isLockFree },         .{ "load", 2, load },
        .{ "notify", 3, notify },                 .{ "or", 3, modify(.bit_or) },
        .{ "pause", 0, pause },                   .{ "store", 3, store },
        .{ "sub", 3, modify(.sub) },              .{ "wait", 4, wait },
        .{ "waitAsync", 4, waitAsync },           .{ "xor", 3, modify(.bit_xor) },
    }) |entry| try install_fn.method(vm, namespace, entry[0], entry[1], native(entry[2]));
    return .{ .object = namespace };
}

/// An element that an operation is for.
const Place = struct {
    array: *JsTypedArray,
    index: usize,

    /// `ValidateIntegerTypedArray` and `ValidateAtomicAccess`
    fn init(vm: *Vm, args: []const Value, comptime use: enum { access, wait }) Error!Place {
        const array = try needArray(vm, arg(args, 0), use == .wait);
        return .{ .array = array, .index = try indexIn(vm, array.len(), arg(args, 1)) };
    }

    /// `RevalidateAtomicAccess`, after script could have shortened or detached the buffer.
    fn check(self: Place, vm: *Vm) Error!void {
        _ = try typed_arrays.validate(vm, .{ .typed_array = self.array });
        if (self.index >= self.array.len()) return outOfRange(vm);
    }

    fn offset(self: Place) usize {
        return self.array.byte_offset + self.index * self.array.kind.bytesPerElement();
    }
};

fn needArray(vm: *Vm, val: Value, comptime can_wait: bool) Error!*JsTypedArray {
    const array = try typed_arrays.validate(vm, val);
    const fits = switch (array.kind) {
        .int32, .bigint64 => true,
        .int8, .uint8, .int16, .uint16, .uint32, .biguint64 => !can_wait,
        .uint8_clamped, .float16, .float32, .float64 => false,
    };
    return if (fits) array else vm.throwJsError("TypeError", "The operation is not possible on this kind of typed array");
}

fn indexIn(vm: *Vm, len: usize, val: Value) Error!usize {
    const index = try typed_arrays.toIndex(vm, val, "Invalid atomic access index");
    return if (index < len) index else outOfRange(vm);
}

fn outOfRange(vm: *Vm) Error {
    return vm.throwJsError("RangeError", "Invalid atomic access index");
}

const Change = enum { add, bit_and, bit_or, bit_xor, exchange, sub };

/// `AtomicReadModifyWrite`
fn modify(comptime change: Change) common.Method {
    return struct {
        fn call(vm: *Vm, _: Value, args: []const Value) Error!Value {
            const place: Place = try .init(vm, args, .access);
            const array = place.array;
            const operand = try typed_arrays.toBits(vm, array.kind, arg(args, 2));
            try place.check(vm);
            const old = array.at(place.index).?;
            // What is too much for the element is cut off when it is stored.
            array.put(place.index, switch (change) {
                .add => old +% operand,
                .bit_and => old & operand,
                .bit_or => old | operand,
                .bit_xor => old ^ operand,
                .exchange => operand,
                .sub => old -% operand,
            });
            return typed_arrays.fromBits(vm, array.kind, old);
        }
    }.call;
}

fn exchangeEqual(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const place: Place = try .init(vm, args, .access);
    const array = place.array;
    const expected = try typed_arrays.toBits(vm, array.kind, arg(args, 2));
    const replacement = try typed_arrays.toBits(vm, array.kind, arg(args, 3));
    try place.check(vm);
    const old = array.at(place.index).?;
    if (old == expected) array.put(place.index, replacement);
    return typed_arrays.fromBits(vm, array.kind, old);
}

fn load(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const place: Place = try .init(vm, args, .access);
    try place.check(vm);
    return typed_arrays.get(vm, place.array, place.index);
}

/// The result is the converted argument, not what the element can hold of it.
fn store(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const place: Place = try .init(vm, args, .access);
    const array = place.array;
    const val: Value = if (array.kind.isBigInt())
        .{ .bigint = try bigint_builtins.toBigInt(vm, arg(args, 2)) }
    else
        .{ .number = try vm.toIntegerOrInfinity(arg(args, 2)) + 0.0 };
    try place.check(vm);
    array.put(place.index, try typed_arrays.toBits(vm, array.kind, val));
    return val;
}

fn isLockFree(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const n = try vm.toIntegerOrInfinity(arg(args, 0));
    return .{ .bool_val = n == 1 or n == 2 or n == 4 or n == 8 };
}

/// A hint for loops that wait for another thread, of which there is none.
fn pause(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const val = arg(args, 0);
    if (val == .undefined or (val == .number and std.math.isFinite(val.number) and @trunc(val.number) == val.number)) return .undefined;
    return vm.throwJsError("TypeError", "The number of iterations must be an integer");
}

fn notify(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const place: Place = try .init(vm, args, .wait);
    const most = if (arg(args, 2) == .undefined) std.math.inf(f64) else @max(try vm.toIntegerOrInfinity(args[2]), 0);
    if (!place.array.buffer.is_shared) return .{ .number = 0 };
    try vm.chargeElements(vm.waiters.items.len);
    return .{ .number = try end(vm, .{ .at = .{ .buffer = place.array.buffer, .offset = place.offset() } }, most, "ok") };
}

/// Ends all waiting that has taken too long by now. This happens whenever jobs run, so that an
/// embedder with a clock has to call `Vm.drainMicrotasks` from time to time.
pub fn expire(vm: *Vm) Error!void {
    // The jobs that run next find out whether that was too much.
    vm.noteElements(vm.waiters.items.len);
    _ = try end(vm, .{ .due = vm.nowMs() }, std.math.inf(f64), "timed-out");
}

const Which = union(enum) {
    /// Those that wait for this element.
    at: struct { buffer: *const value.JsArrayBuffer, offset: usize },
    /// Those whose deadline is not after this time.
    due: i64,

    fn has(self: Which, waiter: Waiter) bool {
        return switch (self) {
            .at => |place| waiter.buffer == place.buffer and waiter.offset == place.offset,
            .due => |now| if (waiter.deadline) |deadline| deadline <= now else false,
        };
    }
};

/// Settles the promises of the first `most` waiters of `which` and returns how many there were.
/// The caller charges for the search.
fn end(vm: *Vm, which: Which, most: f64, how: []const u8) Error!f64 {
    const list = &vm.waiters;
    var result: ?Value = null;
    var ended: f64 = 0;
    var kept: usize = 0;
    var i: usize = 0;
    // Also after an error, so that nobody is woken twice.
    defer list.replaceRangeAssumeCapacity(kept, i - kept, &.{});
    while (ended < most and i < list.items.len) {
        const waiter = list.items[i];
        const is_ended = which.has(waiter);
        if (is_ended and result == null) result = .{ .string = try vm.heap.newString(how) };
        i += 1;
        if (!is_ended) {
            list.items[kept] = waiter;
            kept += 1;
            continue;
        }
        vm.noteElements(settle_cost);
        try vm.settlePromise(waiter.promise, true, result.?);
        ended += 1;
    }
    return ended;
}

const Wait = struct {
    place: Place,
    /// Whether the element has the expected value.
    is_equal: bool,
    /// In milliseconds, and possibly infinite.
    timeout: f64,

    /// The steps of `DoWait` in which script can run.
    fn init(vm: *Vm, args: []const Value) Error!Wait {
        const array = try needArray(vm, arg(args, 0), true);
        if (!array.buffer.is_shared) return vm.throwJsError("TypeError", "Only shared memory can be waited for");
        const place: Place = .{ .array = array, .index = try indexIn(vm, array.len(), arg(args, 1)) };
        const expected = try typed_arrays.toBits(vm, array.kind, arg(args, 2));
        const n = try vm.toNumber(arg(args, 3));
        return .{
            .place = place,
            .is_equal = array.at(place.index).? == expected,
            .timeout = if (std.math.isNan(n)) std.math.inf(f64) else @max(n, 0),
        };
    }
};

fn wait(vm: *Vm, _: Value, args: []const Value) Error!Value {
    _ = try Wait.init(vm, args);
    return vm.throwJsError("TypeError", "Atomics.wait cannot be called on this thread");
}

fn waitAsync(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const how = try Wait.init(vm, args);
    const now: ?[]const u8 = if (!how.is_equal) "not-equal" else if (how.timeout == 0) "timed-out" else null;
    const val: Value = if (now) |text| .{ .string = try vm.heap.newString(text) } else .{ .promise = try sleep(vm, how) };
    const result = try vm.heap.newObject(vm.realm.object_proto);
    try result.set(vm.heap.alloc(), "async", .{ .bool_val = now == null });
    try result.set(vm.heap.alloc(), "value", val);
    return .{ .object = result };
}

fn sleep(vm: *Vm, how: Wait) Error!*value.JsPromise {
    // Each can lead to a job, and nothing else limits them.
    if (vm.waiters.items.len >= vm.limits.max_microtasks) return error.MicrotaskLimitExceeded;
    const promise = try vm.heap.newPromise();
    try vm.waiters.append(vm.backing, .{
        .buffer = how.place.array.buffer,
        .offset = how.place.offset(),
        .promise = promise,
        .deadline = if (std.math.isInf(how.timeout)) null else vm.nowMs() +| std.math.lossyCast(i64, @ceil(how.timeout)),
    });
    return promise;
}
