//! `Array.fromAsync`.

const arrays = @import("arrays.zig");
const async_from_sync = @import("../vm/async_from_sync.zig");
const common = @import("common.zig");
const native_async = @import("../vm/native_async.zig");
const promises = @import("../vm/promises.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Output = native_async.Output;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;

pub fn fromAsync(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    return try native_async.start(vm, Filling{ .ctor = this_val, .source = arg(args, 0), .mapper = arg(args, 1), .this_arg = arg(args, 2) });
}

const Filling = struct {
    ctor: Value,
    /// The argument, and then the iterator or the object with the elements.
    source: Value,
    mapper: Value,
    this_arg: Value,
    out: Value = .undefined,
    /// The `next` of the iterator. Null for an object that has none.
    next: ?Value = null,
    /// Of an object without an iterator.
    len: usize = 0,
    /// How many elements `out` has.
    count: usize = 0,
    awaited: enum { item, mapped, closing } = .item,
    failure: Value = .undefined,

    pub fn step(self: *Filling, vm: *Vm, input: native_async.Input) Error!Output {
        switch (input) {
            .start => try self.open(vm),
            .value => |val| switch (self.awaited) {
                .closing => return throw(vm, self.failure),
                .mapped => self.put(vm, val) catch |err| return try self.close(vm, err),
                .item => {
                    const item = if (self.next == null) val else item: {
                        if (!val.isObjectLike()) return vm.throwJsError("TypeError", "Iterator result is not an object");
                        if ((try vm.getNamed(val, "done")).isTruthy()) return try self.finish(vm);
                        break :item try vm.getNamed(val, "value");
                    };
                    if (self.mapper != .undefined) {
                        const mapped = vm.callValue(self.mapper, self.this_arg, &.{ item, common.number(self.count) }) catch |err| return try self.close(vm, err);
                        self.awaited = .mapped;
                        return .{ .awaits = mapped };
                    }
                    self.put(vm, item) catch |err| return try self.close(vm, err);
                },
            },
            .thrown => |thrown| switch (self.awaited) {
                .closing => return throw(vm, self.failure),
                .mapped => return try self.close(vm, throw(vm, thrown)),
                .item => return throw(vm, thrown),
            },
        }
        self.awaited = .item;
        if (self.next) |next| return .{ .awaits = try vm.callValue(next, self.source, &.{}) };
        if (self.count == self.len) return try self.finish(vm);
        return .{ .awaits = try arrays.get(vm, self.source, self.count) };
    }

    fn open(self: *Filling, vm: *Vm) Error!void {
        if (self.mapper != .undefined and !self.mapper.isCallable()) return vm.throwJsError("TypeError", "Map function is not callable");
        const items = self.source;
        if (items.isNullish()) return vm.throwJsError("TypeError", "Value is not iterable");
        const async_method = try vm.getProperty(items, .{ .symbol = vm.sym_async_iterator });
        const method = if (async_method.isNullish()) try vm.getProperty(items, .{ .symbol = vm.sym_iterator }) else async_method;
        if (method.isNullish()) {
            self.source = try vm.toObject(items);
            self.len = try arrays.lengthOf(vm, self.source);
            self.out = try arrays.createWith(vm, self.ctor, &.{common.number(self.len)});
            return;
        }
        if (!method.isCallable()) return vm.throwJsError("TypeError", "The iterator method is not a function");
        const iterator = try vm.callValue(method, items, &.{});
        if (!iterator.isObjectLike()) return vm.throwJsError("TypeError", "Iterator is not an object");
        self.source = if (async_method.isNullish()) try async_from_sync.create(vm, iterator) else iterator;
        self.next = try vm.getNamed(self.source, "next");
        self.out = try arrays.createWith(vm, self.ctor, &.{});
    }

    fn put(self: *Filling, vm: *Vm, val: Value) Error!void {
        try arrays.define(vm, self.out, self.count, val);
        self.count += 1;
    }

    fn finish(self: *Filling, vm: *Vm) Error!Output {
        try arrays.setLength(vm, self.out, self.count);
        return .{ .returns = self.out };
    }

    /// ECMA-262 `AsyncIteratorClose` because of `err`, which is thrown in the end.
    fn close(self: *Filling, vm: *Vm, err: Error) Error!Output {
        if (self.next == null) return err;
        self.failure = try promises.caught(vm, err);
        const result = self.callReturn(vm) catch |e| {
            _ = try promises.caught(vm, e);
            return throw(vm, self.failure);
        };
        self.awaited = .closing;
        return .{ .awaits = result orelse return throw(vm, self.failure) };
    }

    fn callReturn(self: *Filling, vm: *Vm) Error!?Value {
        const method = try vm.getNamed(self.source, "return");
        return if (method.isNullish()) null else try vm.callValue(method, self.source, &.{});
    }
};

fn throw(vm: *Vm, val: Value) Error {
    vm.thrown = val;
    return error.JsException;
}
