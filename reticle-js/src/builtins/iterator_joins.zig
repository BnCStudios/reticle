//! `Iterator.concat`, `Iterator.zip` and `Iterator.zipKeyed`: Iterator Helpers over
//! several iterators.

const std = @import("std");
const common = @import("common.zig");
const helpers = @import("iterator_helpers.zig");
const install_fn = @import("install.zig");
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

pub fn install(vm: *Vm, statics: *value.JsObject) Error!void {
    try install_fn.method(vm, statics, "concat", 0, native(concat));
    try install_fn.method(vm, statics, "zip", 1, native(zip(false)));
    try install_fn.method(vm, statics, "zipKeyed", 1, native(zip(true)));
}

/// The state of `Iterator.concat`.
pub const Concat = struct {
    const Item = struct { iterable: Value, method: Value };

    items: []const Item,
    /// The iterator of the item before `items`.
    current: ?Record = null,

    pub fn close(self: *Concat, vm: *Vm) Error!void {
        if (self.current) |current| try current.close(vm);
    }

    pub fn advance(self: *Concat, vm: *Vm) Error!?Value {
        while (true) {
            if (self.current) |current| {
                if (try current.stepValue(vm)) |val| return val;
                self.current = null;
            }
            if (self.items.len == 0) return null;
            const item = self.items[0];
            self.items = self.items[1..];
            self.current = try Record.fromMethod(vm, item.iterable, item.method);
        }
    }
};

fn concat(vm: *Vm, _: Value, args: []const Value) Error!Value {
    try vm.chargeElements(args.len);
    const items = try vm.heap.alloc().alloc(Concat.Item, args.len);
    for (items, args) |*item, iterable| {
        if (!iterable.isObjectLike()) return vm.throwJsError("TypeError", "Value is not an object");
        const method = try vm.getProperty(iterable, .{ .symbol = vm.sym_iterator });
        if (!method.isCallable()) return vm.throwJsError("TypeError", "Value is not iterable");
        item.* = .{ .iterable = iterable, .method = method };
    }
    return try helpers.createJoin(vm, .{ .concat = .{ .items = items } });
}

const Mode = enum { shortest, longest, strict };

/// The state of `Iterator.zip` and `Iterator.zipKeyed`.
pub const Zip = struct {
    mode: Mode,
    /// Null once at its end or no longer to be closed.
    iterators: []?Record,
    /// What stands for the values of iterators at their end; only for `longest`.
    padding: []const Value,
    /// The property names of the results, which are arrays when this is null.
    keys: ?[]const Value,

    pub fn close(self: *Zip, vm: *Vm) Error!void {
        try records.closeAll(vm, self.iterators, null);
    }

    pub fn advance(self: *Zip, vm: *Vm) Error!?Value {
        if (self.iterators.len == 0) return null;
        try vm.chargeElements(common.copy_cost * self.iterators.len);
        const values = try vm.heap.newArray();
        try values.items.ensureTotalCapacityPrecise(vm.heap.alloc(), self.iterators.len);
        for (self.iterators, 0..) |*iterator, i| {
            const record = iterator.* orelse {
                values.items.appendAssumeCapacity(self.padding[i]);
                continue;
            };
            const val = record.stepValue(vm) catch |err| return self.stop(vm, i, err);
            if (val == null) {
                iterator.* = null;
                switch (self.mode) {
                    .shortest => {
                        try records.closeAll(vm, self.iterators, null);
                        return null;
                    },
                    .strict => {
                        if (i > 0) return self.stopUneven(vm);
                        return try self.expectEnd(vm);
                    },
                    .longest => {
                        for (self.iterators) |other| {
                            if (other != null) break;
                        } else return null;
                    },
                }
            }
            values.items.appendAssumeCapacity(val orelse self.padding[i]);
        }
        const keys = self.keys orelse return .{ .array = values };
        const result = Value{ .object = try vm.heap.newObject(null) };
        for (keys, values.items.items) |key, val| try vm.defineData(result, key, val);
        return result;
    }

    /// The first iterator is at its end, and the others must be too.
    fn expectEnd(self: *Zip, vm: *Vm) Error!?Value {
        for (self.iterators[1..], 1..) |*iterator, i| {
            const result = iterator.*.?.step(vm) catch |err| return self.stop(vm, i, err);
            if (result != null) return self.stopUneven(vm);
            iterator.* = null;
        }
        return null;
    }

    fn stopUneven(self: *Zip, vm: *Vm) Error!?Value {
        try records.closeAll(vm, self.iterators, vm.throwJsError("TypeError", "Iterators have different lengths"));
        unreachable;
    }

    /// Close the others because the iterator at `failed` threw.
    fn stop(self: *Zip, vm: *Vm, failed: usize, err: Error) Error {
        self.iterators[failed] = null;
        records.closeAll(vm, self.iterators, err) catch |e| return e;
        unreachable;
    }
};

const Records = std.ArrayListUnmanaged(?Record);
const Values = std.ArrayListUnmanaged(Value);

fn zip(comptime keyed: bool) Method {
    return struct {
        fn call(vm: *Vm, _: Value, args: []const Value) Error!Value {
            const iterables = arg(args, 0);
            if (!iterables.isObjectLike()) return vm.throwJsError("TypeError", "Value is not an object");
            const options = arg(args, 1);
            if (options != .undefined and !options.isObjectLike()) return vm.throwJsError("TypeError", "Options are not an object");
            const mode = try readMode(vm, options);
            const padding_option = if (mode == .longest and options != .undefined) try vm.getNamed(options, "padding") else .undefined;
            if (padding_option != .undefined and !padding_option.isObjectLike()) return vm.throwJsError("TypeError", "Padding is not an object");

            var iterators: Records = .empty;
            var keys: Values = .empty;
            if (keyed) {
                openProperties(vm, iterables, &iterators, &keys) catch |err| return closeThem(vm, iterators.items, err);
            } else {
                try openElements(vm, iterables, &iterators);
            }
            const padding = readPadding(vm, mode, padding_option, iterators.items.len, if (keyed) keys.items else null) catch |err|
                return closeThem(vm, iterators.items, err);
            return try helpers.createJoin(vm, .{ .zip = .{
                .mode = mode,
                .iterators = iterators.items,
                .padding = padding,
                .keys = if (keyed) keys.items else null,
            } });
        }
    }.call;
}

fn closeThem(vm: *Vm, iterators: []const ?Record, err: Error) Error {
    records.closeAll(vm, iterators, err) catch |e| return e;
    unreachable;
}

fn readMode(vm: *Vm, options: Value) Error!Mode {
    const mode = if (options == .undefined) .undefined else try vm.getNamed(options, "mode");
    if (mode == .undefined) return .shortest;
    if (mode == .string) if (std.meta.stringToEnum(Mode, mode.string.bytes)) |known| return known;
    return vm.throwJsError("TypeError", "Mode must be 'shortest', 'longest' or 'strict'");
}

/// Open the iterator of each value of `iterables`.
fn openElements(vm: *Vm, iterables: Value, out: *Records) Error!void {
    const input = try records.open(vm, iterables);
    while (input.stepValue(vm) catch |err| return closeThem(vm, out.items, err)) |iterable| {
        const record = records.flattenable(vm, iterable, .reject_strings) catch |err|
            return input.fail(vm, closeThem(vm, out.items, err));
        try out.append(vm.heap.alloc(), record);
    }
}

/// Open the iterator of each enumerable own property of `iterables`.
fn openProperties(vm: *Vm, iterables: Value, out: *Records, keys: *Values) Error!void {
    const all = try vm.ownKeys(iterables);
    for (all.items.items) |key| {
        try vm.chargeElements(common.copy_cost);
        const property = try objects.getOwnProperty(vm, iterables, key) orelse continue;
        if (!property.enumerable) continue;
        const iterable = try vm.getProperty(iterables, key);
        if (iterable == .undefined) continue;
        try keys.append(vm.heap.alloc(), key);
        try out.append(vm.heap.alloc(), try records.flattenable(vm, iterable, .reject_strings));
    }
}

/// What stands for the values of iterators at their end: the values of `option`, or
/// its properties when there are `keys`.
fn readPadding(vm: *Vm, mode: Mode, option: Value, count: usize, keys: ?[]const Value) Error![]const Value {
    if (mode != .longest) return &.{};
    try vm.chargeElements(count);
    const padding = try vm.heap.alloc().alloc(Value, count);
    @memset(padding, .undefined);
    if (option == .undefined) return padding;
    if (keys) |names| {
        for (padding, names) |*val, key| val.* = try vm.getProperty(option, key);
        return padding;
    }
    const input = try records.open(vm, option);
    for (padding) |*val| val.* = try input.stepValue(vm) orelse return padding;
    try input.close(vm);
    return padding;
}
