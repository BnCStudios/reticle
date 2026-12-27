const std = @import("std");
const async_from_sync = @import("async_from_sync.zig");
const iterators = @import("../builtins/iterators.zig");
const objects = @import("objects.zig");
const typed_arrays = @import("../builtins/typed_arrays.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub fn makePair(self: *Vm, a: Value, b: Value) Error!Value {
    const pair = try self.heap.newArray();
    try pair.items.appendSlice(self.heap.alloc(), &.{ a, b });
    return .{ .array = pair };
}

pub fn makeArrayIterator(self: *Vm, arr: *value.JsArray) Error!Value {
    return try self.makeIndexIterator(.{ .array = arr }, .values);
}

/// An Array Iterator over any object with a length.
pub fn makeIndexIterator(self: *Vm, source: Value, what: value.ArrayIterState.What) Error!Value {
    const st = try self.heap.alloc().create(value.ArrayIterState);
    st.* = .{ .source = source, .what = what };
    const iter_obj = try self.heap.newObject(self.realm.array_iterator_proto);
    (try iter_obj.ensureRare(self.heap.alloc())).array_iter = st;
    return .{ .object = iter_obj };
}

/// Whether `method`, the `@@iterator` of `val`, has to be called. Native code
/// steps through the built-in collections by itself.
fn isUserIterator(val: Value, method: Value) bool {
    return switch (val) {
        .object, .generator, .proxy, .map, .set => method.isCallable(),
        else => method == .function,
    };
}

pub fn getIterator(self: *Vm, iterable: Value) Error!Value {
    if (iterable.isNullish()) {
        return self.throwJsError("TypeError", "Value is not iterable");
    }
    const iter_fn = try self.getProperty(iterable, .{ .symbol = self.sym_iterator });
    if (!iter_fn.isCallable()) {
        return self.throwJsError("TypeError", "Value is not iterable");
    }
    const iter_obj = try self.callValue(iter_fn, iterable, &.{});
    if (!iter_obj.isObjectLike()) {
        return self.throwJsError("TypeError", "Iterator result is not an object");
    }
    return iter_obj;
}

pub fn getAsyncIterator(self: *Vm, iterable: Value) Error!Value {
    if (iterable.isNullish()) {
        return self.throwJsError("TypeError", "Value is not async iterable");
    }
    const async_fn = try self.getProperty(iterable, .{ .symbol = self.sym_async_iterator });
    if (!async_fn.isNullish()) {
        if (!async_fn.isCallable()) {
            return self.throwJsError("TypeError", "Symbol.asyncIterator is not a function");
        }
        const iter_obj = try self.callValue(async_fn, iterable, &.{});
        if (!iter_obj.isObjectLike()) {
            return self.throwJsError("TypeError", "Async iterator result is not an object");
        }
        return iter_obj;
    }
    return try async_from_sync.create(self, try self.getIterator(iterable));
}

/// An iterator that native code steps. `deinit` must be called.
pub const Iteration = struct {
    vm: *Vm,
    slot: usize,

    pub fn next(self: *const Iteration) Error!?Value {
        try self.vm.chargeBigInt(1);
        return try self.vm.stepIterator(self.slot);
    }

    /// Close the iterator because of `err`; returns the error to go on with.
    pub fn fail(self: *const Iteration, err: Error) Error {
        if (err != error.JsException) return err;
        const thrown = self.vm.thrown;
        self.vm.closeIterator(self.slot) catch |e| if (e != error.JsException) return e;
        self.vm.thrown = thrown;
        return err;
    }

    pub fn deinit(self: *const Iteration) void {
        self.vm.stack.items.len = self.slot - 1;
    }
};

/// Iterate over `iterable` with `method`, which the caller read from it.
pub fn iterateWith(self: *Vm, iterable: Value, method: Value) Error!Iteration {
    const base = self.stack.items.len;
    errdefer self.stack.items.len = base;
    try pushIterator(self, iterable, method);
    return .{ .vm = self, .slot = base + 1 };
}

pub fn makeIterResult(self: *Vm, val: Value, done: bool) Error!Value {
    const obj = try self.heap.newObject(self.realm.object_proto);
    try obj.set(self.heap.alloc(), "value", val);
    try obj.set(self.heap.alloc(), "done", .{ .bool_val = done });
    return .{ .object = obj };
}

/// Replace the iterable on top of the stack by the two slots of an iterator.
pub fn openIterator(self: *Vm) Error!void {
    const iterable = try self.pop();
    if (iterable.isNullish()) return self.throwJsError("TypeError", "Value is not iterable");
    try pushIterator(self, iterable, try self.getProperty(iterable, .{ .symbol = self.sym_iterator }));
}

// What the second slot of an iterator holds that native code steps. That of an array
// or a list counts the elements. No script has seen an iterator that is `own`.
const own_iterator = Value{ .number = 0 };
const shared_iterator = Value{ .number = 1 };

fn pushIterator(self: *Vm, iterable: Value, method: Value) Error!void {
    if (!method.isCallable()) return self.throwJsError("TypeError", "Value is not iterable");
    if (isUserIterator(iterable, method)) {
        const iter = try self.callValue(method, iterable, &.{});
        if (!iter.isObjectLike()) return self.throwJsError("TypeError", "Iterator is not an object");
        try self.push(iter);
        if (try iterators.isUnseen(self, method, iter)) return try self.push(own_iterator);
        const next_fn = try self.getNamed(iter, "next");
        if (iterators.isNative(iter, next_fn)) return try self.push(shared_iterator);
        // Calling it is the error, not having it.
        return try self.push(if (next_fn.isCallable()) next_fn else .null_val);
    }
    if (iterable == .typed_array) _ = try typed_arrays.validate(self, iterable);
    // Arrays are read in place, so that the loop sees changes.
    try self.push(if (iterable == .array or iterable == .typed_array) iterable else .{ .array = try self.collectWith(iterable, method) });
    try self.push(.{ .number = 0 });
}

/// The next value of the iterator whose second slot is `slot`, or null at its
/// end. While its `next` runs it counts as finished: it is not closed when
/// that throws.
pub fn stepIterator(self: *Vm, slot: usize) Error!?Value {
    const iter = self.stack.items[slot - 1];
    const next = self.stack.items[slot];
    self.stack.items[slot] = .undefined;
    switch (next) {
        .undefined => return null,
        .number => |n| {
            if (iter == .object) {
                const val = try iterators.step(self, iter) orelse return null;
                self.stack.items[slot] = next;
                return val;
            }
            const idx: usize = @intFromFloat(n);
            const elem = if (iter == .typed_array) elem: {
                const ta = try typed_arrays.validate(self, iter);
                if (idx >= ta.len()) return null;
                break :elem try typed_arrays.get(self, ta, idx);
            } else elem: {
                if (idx >= iter.array.items.items.len) return null;
                break :elem try self.elementAt(iter.array, idx);
            };
            self.stack.items[slot] = .{ .number = n + 1 };
            return elem;
        },
        else => {},
    }
    if (next == .null_val) return self.throwJsError("TypeError", "Iterator next is not a function");
    const step = step: {
        // Its slot does not have it now.
        const record = self.hold(&next);
        self.holds = &record;
        defer self.holds = record.outer;
        break :step try self.callVisible(next, iter, &.{});
    };
    if (!step.isObjectLike()) return self.throwJsError("TypeError", "Iterator result is not an object");
    if ((try self.getNamed(step, "done")).isTruthy()) return null;
    const val = try self.getNamed(step, "value");
    self.stack.items[slot] = next;
    return val;
}

/// The next key of `for (key in object)`, without those deleted since the loop began.
pub fn nextKey(self: *Vm, slot: usize) Error!?Value {
    const keys = self.stack.items[slot - 1].array.items.items;
    var idx: usize = @intFromFloat(self.stack.items[slot].number);
    while (idx < keys.len) {
        const key = keys[idx];
        idx += 1;
        if (!try objects.stillHas(self, keys[0], key.string.bytes, idx - 2)) continue;
        self.stack.items[slot] = .{ .number = @floatFromInt(idx) };
        return key;
    }
    return null;
}

/// ECMA-262 `IteratorClose`, unless the iterator is finished.
pub fn closeIterator(self: *Vm, slot: usize) Error!void {
    const iter = self.stack.items[slot - 1];
    const next = self.stack.items[slot];
    self.stack.items[slot] = .undefined;
    if (next == .undefined) return;
    if (next == .number) {
        if (iter != .object) return;
        if (next.number == own_iterator.number and !try iterators.canSeeReturn(self, iter)) return iterators.release(self, iter);
    }
    const ret = try self.getNamed(iter, "return");
    if (ret.isNullish()) return;
    const res = try self.callValue(ret, iter, &.{});
    if (!res.isObjectLike()) return self.throwJsError("TypeError", "Iterator result is not an object");
}

pub fn collectIterable(self: *Vm, iterable: Value) Error!*value.JsArray {
    if (iterable.isNullish()) {
        return self.throwJsError("TypeError", "Value is not iterable");
    }
    return try self.collectWith(iterable, try self.getProperty(iterable, .{ .symbol = self.sym_iterator }));
}

/// Add an element to an array that grows without an end in sight.
pub fn appendTo(self: *Vm, out: *value.JsArray, val: Value) Error!void {
    if (out.items.items.len >= self.limits.heap.max_heap_objects) return error.HeapLimitExceeded;
    try self.heap.checkGrowth(&out.items);
    try out.items.append(self.heap.alloc(), val);
}

/// `collectIterable` with the `@@iterator` method the caller read from it.
pub fn collectWith(self: *Vm, iterable: Value, method: Value) Error!*value.JsArray {
    if (!method.isCallable()) return self.throwJsError("TypeError", "Value is not iterable");
    if (isUserIterator(iterable, method)) {
        const iter_obj = try self.callValue(method, iterable, &.{});
        if (iter_obj.isNullish()) {
            return self.throwJsError("TypeError", "Iterator result is not an object");
        }
        const next_fn = try self.getNamed(iter_obj, "next");
        const out = try self.heap.newArray();
        if (iterators.isNative(iter_obj, next_fn)) {
            while (try iterators.step(self, iter_obj)) |val| try self.appendTo(out, val);
            return out;
        }
        if (!next_fn.isCallable()) {
            return self.throwJsError("TypeError", "Iterator next is not a function");
        }
        while (true) {
            if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
            self.instruction_count += 1;
            const step = try self.callValue(next_fn, iter_obj, &.{});
            if (!step.isObjectLike()) {
                return self.throwJsError("TypeError", "Iterator result is not an object");
            }
            const done_v = try self.getNamed(step, "done");
            if (done_v.isTruthy()) break;
            try self.appendTo(out, try self.getNamed(step, "value"));
        }
        return out;
    }

    const arr = try self.heap.newArray();
    switch (iterable) {
        .array => |a| {
            var i: usize = 0;
            while (i < a.items.items.len) : (i += 1) {
                if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
                self.instruction_count += 1;
                try arr.items.append(self.heap.alloc(), try self.elementAt(a, i));
            }
        },
        .typed_array => |ta| {
            for (0..(try typed_arrays.validate(self, iterable)).len()) |i| {
                if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
                self.instruction_count += 1;
                try arr.items.append(self.heap.alloc(), try typed_arrays.get(self, ta, i));
            }
        },
        .url_search_params => |p| {
            for (p.entries.items) |e| {
                if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
                self.instruction_count += 1;
                const pair = try self.heap.newArray();
                try pair.items.append(self.heap.alloc(), .{ .string = try self.heap.newString(e.key) });
                try pair.items.append(self.heap.alloc(), .{ .string = try self.heap.newString(e.val) });
                try arr.items.append(self.heap.alloc(), .{ .array = pair });
            }
        },
        .string => |s| {
            var i: usize = 0;
            while (i < s.bytes.len) {
                if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
                self.instruction_count += 1;
                const end = i + value.string.charLen(s.bytes[i..]);
                try arr.items.append(self.heap.alloc(), .{ .string = try self.heap.newString(s.bytes[i..end]) });
                i = end;
            }
        },
        else => return self.throwJsError("TypeError", "Value is not iterable"),
    }
    return arr;
}
