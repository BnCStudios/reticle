const std = @import("std");
const budget_mod = @import("budget.zig");
const bytecode = @import("../bytecode.zig");
const classes = @import("classes.zig");
const evaluate = @import("../jit/evaluate.zig");
const instances = @import("instances.zig");
const objects = @import("objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;
const native_call_cost = budget_mod.native_call_cost;
const property_cost = budget_mod.property_cost;

/// Call `callee` from native code. See `collect.zig` for the alternatives.
pub fn callValue(self: *Vm, callee: Value, this_val: Value, args: []const Value) Error!Value {
    self.blind += 1;
    defer self.blind -= 1;
    return try self.callVisible(callee, this_val, args);
}

/// Call `callee` when all values are where a collection finds them, but for the
/// arguments here.
pub fn callVisible(self: *Vm, callee: Value, this_val: Value, args: []const Value) Error!Value {
    if (self.raised_by != 0) {
        @branchHint(.unlikely);
        return try self.callWithin(callee, this_val, args);
    }
    try self.deepen();
    defer self.call_depth -= 1;

    switch (callee) {
        .function => |f| {
            if (f.is_class) return self.throwJsError("TypeError", "Class constructor cannot be invoked without 'new'");
            return try callFunction(self, f, this_val, args, .undefined);
        },
        .native_fn => |nf| {
            try self.chargeElements(native_call_cost);
            // A plain call made while a native constructor is running is not `new`.
            const prev_construct = self.in_construct_call;
            const prev_target = self.new_target;
            self.in_construct_call = false;
            self.new_target = .undefined;
            const held = .{ nf, this_val, args, prev_target };
            const record = self.hold(&held);
            self.holds = &record;
            self.blind += 1;
            const before = self.enter(self.realmAt(nf.realm));
            defer {
                _ = self.enter(before);
                self.blind -= 1;
                self.holds = record.outer;
                self.in_construct_call = prev_construct;
                self.new_target = prev_target;
            }
            return nf.func(@ptrCast(self), nf.ctx, this_val, args) catch |err| {
                return self.mapNativeError(err);
            };
        },
        .proxy => |pr| {
            const op = try self.proxyOperation(pr, "apply");
            if (!op.target.isCallable()) {
                return self.throwJsError("TypeError", "Proxy target is not a function");
            }
            if (op.trap) |t| {
                const args_arr = try self.heap.newArray();
                try self.chargeElements(args.len);
                try args_arr.items.appendSlice(self.heap.alloc(), args);
                return try self.callValue(t, op.handler, &.{ op.target, this_val, .{ .array = args_arr } });
            }
            return try self.callVisible(op.target, this_val, args);
        },
        else => return self.throwJsError("TypeError", "Value is not a function"),
    }
}

/// How many arguments of native code are copied to the operand stack.
const max_kept_args = 16;
/// How many environments of finished calls are kept.
pub const max_spare_envs = 64;

fn callFunction(self: *Vm, f: *value.JsFunction, this_val: Value, args: []const Value, new_target: Value) Error!Value {
    const code = &self.chunks.items[f.chunk_index];
    const before = self.enter(self.realmAt(code.realm));
    defer _ = self.enter(before);
    try self.chargeBytes(args.len * @sizeOf(Value));
    if (f.is_generator or f.is_async) return try startSuspendable(self, f, code.body_ip, this_val, args);

    const is_leaf = code.is_leaf;
    const top = self.stack.items.len;
    defer self.stack.items.len = top;
    const kept = try keepArgs(self, args);
    defer if (kept.is_copy) self.backing.free(kept.args);
    const bound_this = try thisOf(self, f, this_val);
    const env = try envOf(self, f, code, bound_this, args, new_target);
    defer if (is_leaf and env != f.env) keepEnv(self, env);
    return try self.runChunk(f.chunk_index, env, bound_this, f, kept.args);
}

/// A function that only returns the difference of its two arguments, as `(a, b) => a - b` does. When
/// both are numbers nobody can tell whether it was called, but for what that took of the budget.
pub const Difference = struct {
    is_reversed: bool,
    /// What a call takes with all around it, in parts of an instruction. The first one shows it.
    price: ?usize = null,

    /// Null for a function that does anything else, or that may do so.
    pub fn of(self: *const Vm, callee: Value) ?Difference {
        if (@import("builtin").is_test and (evaluate.Testing.off or budget_mod.Testing.generic or budget_mod.Testing.scalar)) return null;
        if (callee != .function) return null;
        const f = callee.function;
        if (f.is_generator or f.is_async or f.is_class or f.is_derived or f.uses_new_target or f.uses_arguments) return null;
        const code = &self.chunks.items[f.chunk_index];
        if (code.needs.env) return null;

        const Term = enum { unknown, a, b, a_minus_b, b_minus_a };
        var slots: [4]Term = @splat(.unknown);
        var stack: [4]Term = undefined;
        var len: usize = 0;
        for (code.code) |inst| switch (inst.op.first()) {
            .reserve_locals => if (inst.operand > slots.len) return null,
            .uninit_locals => {
                const undefined_slots: bytecode.Slots = @bitCast(inst.operand);
                @memset(slots[undefined_slots.first..][0..undefined_slots.count], .unknown);
            },
            .get_arg, .get_local => |op| {
                if (len == stack.len) return null;
                stack[len] = if (op == .get_local) slots[inst.operand] else switch (inst.operand) {
                    0 => .a,
                    1 => .b,
                    else => return null,
                };
                len += 1;
            },
            .init_local => {
                len -= 1;
                slots[inst.operand] = stack[len];
            },
            .sub => {
                len -= 1;
                stack[len - 1] = if (stack[len - 1] == .a and stack[len] == .b) .a_minus_b else if (stack[len - 1] == .b and stack[len] == .a) .b_minus_a else return null;
            },
            .ret => return switch (stack[len - 1]) {
                .a_minus_b => .{ .is_reversed = false },
                .b_minus_a => .{ .is_reversed = true },
                else => null,
            },
            else => return null,
        };
        return null;
    }

    /// Pay for a call and give what it returns, or null when it has to be made: to learn the price, or as
    /// the budget could end, `Limits.stop` be asked or memory be collected in it.
    pub inline fn take(self: *const Difference, vm: *Vm, a: f64, b: f64) ?f64 {
        const price = self.price orelse return null;
        if (!isQuiet(vm, price)) return null;
        vm.noteParts(price);
        // As every call does when it begins.
        vm.leaving = null;
        return if (self.is_reversed) b - a else a - b;
    }

    /// Where the budget is before a call that shows the price.
    pub const Meter = struct { count: usize, debt: usize, next_look: usize, collections: usize };

    pub fn start(vm: *const Vm) Meter {
        return .{ .count = vm.instruction_count, .debt = vm.parts_debt, .next_look = vm.next_look, .collections = vm.heap.collections };
    }

    /// To be called after a call with two numbers. One that did more than usual shows nothing.
    pub fn learn(self: *Difference, vm: *const Vm, before: Meter) void {
        if (vm.next_look != before.next_look or vm.heap.collections != before.collections or !isQuiet(vm, 0)) return;
        self.price = (vm.instruction_count - before.count) * budget_mod.parts_per_instruction + vm.parts_debt - before.debt;
    }

    inline fn isQuiet(vm: *const Vm, parts: usize) bool {
        const after = vm.instruction_count +| (vm.parts_debt + parts) / budget_mod.parts_per_instruction;
        return after < @min(vm.limits.max_instructions, vm.next_look) and vm.raised_by == 0 and
            vm.call_depth < vm.limits.max_call_depth and !vm.heap.isDue();
    }
};

/// The environment that a call of `f` starts in: that of `f` itself if the call needs none.
/// Of a leaf nothing but the call can hold on to it.
pub fn envOf(self: *Vm, f: *value.JsFunction, code: *const bytecode.Chunk, bound_this: Value, args: []const Value, new_target: Value) Error!*value.Env {
    const needs = code.needs;
    if (!(needs.env or f.uses_new_target or f.is_derived or f.uses_arguments)) return f.env;
    const spare = if (code.is_leaf) self.spare_envs.pop() else null;
    const env = spare orelse try self.heap.newEnv(null);
    env.parent = f.env;
    env.is_var_scope = true;
    if (needs.args) try defineArgs(self, env, args);
    if (needs.this and !f.is_arrow) try env.defineKept(self.heap.alloc(), bytecode.this_name, bound_this, true);
    if (f.uses_new_target or f.is_derived) try env.defineKept(self.heap.alloc(), bytecode.new_target_name, new_target, true);
    if (f.uses_arguments) try env.defineKept(self.heap.alloc(), "arguments", try makeArguments(self, f, args), false);
    return env;
}

/// `args` where nothing changes or frees them until the call is over. Those of native code
/// can be the elements of an array that script has.
fn keepArgs(self: *Vm, args: []const Value) Error!struct { args: []const Value, is_copy: bool = false } {
    const start = @intFromPtr(self.stack.items.ptr);
    const at = @intFromPtr(args.ptr);
    if (args.len == 0 or (at >= start and at < start + self.stack.items.len * @sizeOf(Value))) return .{ .args = args };
    if (args.len > max_kept_args) return .{ .args = try self.backing.dupe(Value, args), .is_copy = true };
    if (args.len > self.stack.capacity - self.stack.items.len) return self.throwTooDeep();
    const top = self.stack.items.len;
    self.stack.appendSliceAssumeCapacity(args);
    return .{ .args = self.stack.items[top..] };
}

/// Arrow functions share `this` with what they are in.
pub fn thisOf(self: *Vm, f: *const value.JsFunction, this_val: Value) Error!Value {
    if (f.is_arrow) return if (f.uses_this) f.env.get(bytecode.this_name) orelse .undefined else .undefined;
    return if (f.is_strict) this_val else try sloppyThis(self, f, this_val);
}

fn defineArgs(self: *Vm, env: *value.Env, args: []const Value) Error!void {
    const array = try self.heap.newArray();
    try array.items.appendSlice(self.heap.alloc(), args);
    try env.defineKept(self.heap.alloc(), bytecode.args_name, .{ .array = array }, true);
}

/// Call a generator or an async function.
fn startSuspendable(self: *Vm, f: *value.JsFunction, body_ip: usize, this_val: Value, args: []const Value) Error!Value {
    const env = try self.heap.newEnv(f.env);
    env.is_var_scope = true;
    try defineArgs(self, env, args);
    const bound_this = try thisOf(self, f, this_val);
    if (!f.is_arrow) try env.defineKept(self.heap.alloc(), bytecode.this_name, bound_this, true);
    if (f.uses_new_target) try env.defineKept(self.heap.alloc(), bytecode.new_target_name, .undefined, true);
    if (f.uses_arguments) try env.defineKept(self.heap.alloc(), "arguments", try makeArguments(self, f, args), false);
    if (!f.is_generator) {
        const result_promise = try self.heap.newPromise();
        const frame = try self.heap.newAsyncFrame(.{
            .chunk_index = f.chunk_index,
            .ip = 0,
            .env = env,
            .this_val = bound_this,
            .current_fn = f,
            .result_promise = result_promise,
        });
        try self.stepAsyncFrame(frame, .start, .undefined);
        return .{ .promise = result_promise };
    }
    // Where the body starts, which can be inside the variables of the call.
    var body_env = env;
    // The parameters are bound at once; the body waits for `next`.
    _ = try self.runCode(f.chunk_index, body_ip, &body_env, bound_this, f, null);
    const proto = try instances.ownProto(self, .{ .function = f });
    if (f.is_async) {
        const gen = try self.heap.newAsyncGenerator(.{
            .state = .suspended_start,
            .proto = proto orelse self.realm.async_generator_proto,
            .chunk_index = f.chunk_index,
            .ip = body_ip,
            .env = body_env,
            .this_val = bound_this,
            .current_fn = f,
        });
        return .{ .async_generator = gen };
    }
    const gen = try self.heap.newGenerator(.{
        .state = .suspended_start,
        .proto = proto orelse self.realm.generator_proto,
        .chunk_index = f.chunk_index,
        .ip = body_ip,
        .env = body_env,
        .this_val = bound_this,
        .current_fn = f,
    });
    return .{ .generator = gen };
}

/// What `this` is in a function that is not strict: always an object.
noinline fn sloppyThis(self: *Vm, f: *const value.JsFunction, this_val: Value) Error!Value {
    if (this_val == .object or !f.uses_this or this_val.isObjectLike()) return this_val;
    return if (this_val.isNullish()) .{ .object = self.realm.global_object } else try self.toObject(this_val);
}

/// Keep the environment of a finished call for the next one.
pub fn keepEnv(self: *Vm, env: *value.Env) void {
    if (self.spare_envs.items.len == self.spare_envs.capacity) return;
    env.bindings.clearRetainingCapacity();
    self.spare_envs.appendAssumeCapacity(env);
}

fn makeArguments(self: *Vm, f: *value.JsFunction, args: []const Value) Error!Value {
    const alloc = self.heap.alloc();
    const obj = try self.heap.newObject(self.realm.object_proto);
    obj.is_arguments = true;
    try self.chargeElements(property_cost * args.len);
    for (args, 0..) |arg, i| {
        try obj.append(alloc, .{ .key = try std.fmt.allocPrint(alloc, "{d}", .{i}), .val = arg });
    }
    try obj.defineHidden(alloc, "length", .{ .number = @floatFromInt(args.len) });
    if (f.is_strict) {
        const thrower = Value{ .native_fn = self.realm.throw_type_error };
        _ = try obj.defineProperty(alloc, "callee", .{ .has_get = true, .getter = thrower, .has_set = true, .setter = thrower });
    } else {
        try obj.defineHidden(alloc, "callee", .{ .function = f });
    }
    if (try self.findOwnSymbol(self.realm.array_proto, self.sym_iterator)) |p| {
        _ = try obj.defineSymbolProperty(alloc, self.sym_iterator, .hidden(p.val));
    }
    return .{ .object = obj };
}

/// What `this` is in the constructor `f`. That of a derived class gets it from `super()`.
pub fn newInstance(self: *Vm, f: *const value.JsFunction, new_target: Value) Error!Value {
    if (f.is_derived) return .undefined;
    const proto = try instances.instanceProto(self, new_target, .object_proto);
    const instance = Value{ .object = try self.heap.newObject(proto) };
    try classes.initFields(self, f, instance);
    return instance;
}

pub fn constructValue(self: *Vm, callee: Value, args: []const Value) Error!Value {
    return try self.constructValueWithNewTarget(callee, args, callee);
}

pub fn constructValueWithNewTarget(self: *Vm, callee: Value, args: []const Value, new_target: Value) Error!Value {
    self.blind += 1;
    defer self.blind -= 1;
    return try self.constructVisible(callee, args, new_target);
}

/// What `callVisible` is to `callValue`.
pub fn constructVisible(self: *Vm, callee: Value, args: []const Value, new_target: Value) Error!Value {
    try self.deepen();
    defer self.call_depth -= 1;

    switch (callee) {
        .function => |f| {
            if (!callee.isConstructor()) return self.throwJsError("TypeError", "Value is not a constructor");
            const instance = try newInstance(self, f, new_target);
            const res = try callFunction(self, f, instance, args, new_target);
            return if (f.is_derived or res.isObjectLike()) res else instance;
        },
        .native_fn => |nf| {
            if (!nf.is_constructor) {
                return self.throwJsError("TypeError", "Value is not a constructor");
            }
            try self.chargeElements(budget_mod.native_new_cost);
            const prev_construct = self.in_construct_call;
            const prev_target = self.new_target;
            self.in_construct_call = true;
            self.new_target = new_target;
            const held = .{ nf, args, new_target, prev_target };
            const record = self.hold(&held);
            self.holds = &record;
            self.blind += 1;
            const before = self.enter(self.realmAt(nf.realm));
            defer {
                _ = self.enter(before);
                self.blind -= 1;
                self.holds = record.outer;
                self.in_construct_call = prev_construct;
                self.new_target = prev_target;
            }
            const res = nf.func(@ptrCast(self), nf.ctx, .undefined, args) catch |err| {
                return self.mapNativeError(err);
            };
            if (self.new_target == .undefined or callee.strictEquals(new_target)) return res;
            const proto = try instances.ownProto(self, new_target);
            // A host constructor may return nothing.
            if (!res.isObjectLike()) return .{ .object = try self.heap.newObject(proto orelse self.realm.object_proto) };
            if (proto) |p| _ = try objects.setProto(self, res, p);
            return res;
        },
        .proxy => |pr| {
            const op = try self.proxyOperation(pr, "construct");
            if (!op.target.isConstructor()) {
                return self.throwJsError("TypeError", "Proxy target is not a constructor");
            }
            if (op.trap) |t| {
                const args_arr = try self.heap.newArray();
                try self.chargeElements(args.len);
                try args_arr.items.appendSlice(self.heap.alloc(), args);
                const res = try self.callValue(t, op.handler, &.{ op.target, .{ .array = args_arr }, new_target });
                if (!res.isObjectLike()) {
                    return self.throwJsError("TypeError", "Proxy construct trap must return an object");
                }
                return res;
            }
            const same = new_target == .proxy and new_target.proxy == pr;
            return try self.constructVisible(op.target, args, if (same) op.target else new_target);
        },
        else => return self.throwJsError("TypeError", "Value is not a constructor"),
    }
}
