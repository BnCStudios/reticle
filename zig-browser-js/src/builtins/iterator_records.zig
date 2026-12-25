//! ECMA-262 Iterator Records: an iterator and its `next`, read once.

const iterators = @import("iterators.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub const Record = struct {
    iterator: Value,
    next: Value = .undefined,

    /// `GetIteratorDirect`
    pub fn direct(vm: *Vm, iterator: Value) Error!Record {
        return .{ .iterator = iterator, .next = try vm.getNamed(iterator, "next") };
    }

    /// The iterator that `method` of `source` makes.
    pub fn fromMethod(vm: *Vm, source: Value, method: Value) Error!Record {
        const iterator = try vm.callValue(method, source, &.{});
        if (!iterator.isObjectLike()) return vm.throwJsError("TypeError", "Iterator is not an object");
        return try direct(vm, iterator);
    }

    /// `IteratorStep`: the result object, or null at the end.
    pub fn step(self: Record, vm: *Vm) Error!?Value {
        const result = try vm.callValue(self.next, self.iterator, &.{});
        if (!result.isObjectLike()) return vm.throwJsError("TypeError", "Iterator result is not an object");
        return if ((try vm.getNamed(result, "done")).isTruthy()) null else result;
    }

    /// `IteratorStepValue`: the next value, or null at the end. After an error the
    /// iterator is not to be closed.
    pub fn stepValue(self: Record, vm: *Vm) Error!?Value {
        if (iterators.isNative(self.iterator, self.next)) return try iterators.step(vm, self.iterator);
        return try vm.getNamed(try self.step(vm) orelse return null, "value");
    }

    /// `IteratorClose` after a normal completion.
    pub fn close(self: Record, vm: *Vm) Error!void {
        const method = try vm.getNamed(self.iterator, "return");
        if (method.isNullish()) return;
        const result = try vm.callValue(method, self.iterator, &.{});
        if (!result.isObjectLike()) return vm.throwJsError("TypeError", "Iterator result is not an object");
    }

    /// `IteratorClose` because of `err`; returns the error to go on with. When the
    /// engine itself stops, no more script runs.
    pub fn fail(self: Record, vm: *Vm, err: Error) Error {
        if (err != error.JsException) return err;
        const thrown = vm.thrown;
        self.close(vm) catch |e| if (e != error.JsException) return e;
        vm.thrown = thrown;
        return err;
    }

    /// `fail` with a new error.
    pub fn reject(self: Record, vm: *Vm, name: []const u8, message: []const u8) Error {
        return self.fail(vm, vm.throwJsError(name, message));
    }
};

/// `GetIterator` of any iterable.
pub fn open(vm: *Vm, iterable: Value) Error!Record {
    if (iterable.isNullish()) return vm.throwJsError("TypeError", "Value is not iterable");
    const method = try vm.getProperty(iterable, .{ .symbol = vm.sym_iterator });
    if (!method.isCallable()) return vm.throwJsError("TypeError", "Value is not iterable");
    return try .fromMethod(vm, iterable, method);
}

/// `GetIteratorFlattenable`: an object without `Symbol.iterator` is itself the
/// iterator.
pub fn flattenable(vm: *Vm, source: Value, strings: enum { iterate_strings, reject_strings }) Error!Record {
    if (!source.isObjectLike() and !(source == .string and strings == .iterate_strings)) {
        return vm.throwJsError("TypeError", "Value is not an object");
    }
    const method = try vm.getProperty(source, .{ .symbol = vm.sym_iterator });
    if (!method.isNullish()) return try .fromMethod(vm, source, method);
    if (!source.isObjectLike()) return vm.throwJsError("TypeError", "Iterator is not an object");
    return try .direct(vm, source);
}

/// `IteratorCloseAll`, from the last to the first, because of `err` if there is one.
/// Those that are null are closed already.
pub fn closeAll(vm: *Vm, records: []const ?Record, err: ?Error) Error!void {
    try vm.chargeElements(records.len);
    var failure = err;
    var i = records.len;
    while (i > 0) {
        i -= 1;
        const record = records[i] orelse continue;
        if (failure) |e| {
            failure = record.fail(vm, e);
        } else {
            record.close(vm) catch |e| {
                failure = e;
            };
        }
    }
    if (failure) |e| return e;
}
