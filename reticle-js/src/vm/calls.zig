const std = @import("std");
const budget_mod = @import("budget.zig");
const bytecode = @import("../bytecode.zig");
const classes = @import("classes.zig");
const instances = @import("instances.zig");
const locals = @import("../compiler/locals.zig");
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
    if (self.call_depth >= self.limits.max_call_depth) return error.CallDepthExceeded;
    self.call_depth += 1;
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

/// How many arguments of a call can stay on the operand stack while it runs.
pub const max_kept_args = 16;
/// What a call can have on that stack besides operands: its variables, `callOnStack` and `keepArgs`.
pub const held_per_call = locals.max_slots + max_kept_args + 16;

fn callFunction(self: *Vm, f: *value.JsFunction, this_val: Value, args: []const Value, new_target: Value) Error!Value {
    const code = &self.chunks.items[f.chunk_index];
    const before = self.enter(self.realmAt(code.realm));
    defer _ = self.enter(before);
    try self.chargeBytes(args.len * @sizeOf(Value));
    if (f.is_generator or f.is_async) return try startSuspendable(self, f, code.body_ip, this_val, args);

    const needs = code.needs;
    const has_env = needs.env or f.uses_new_target or f.is_derived or f.uses_arguments;
    // Nothing but the call itself can hold on to the variables of a function
    // that makes no closures and is not suspended.
    const is_leaf = code.is_leaf;
    const room = self.stack_room;
    const top = self.stack.items.len;
    defer {
        self.stack_room = room;
        self.stack.items.len = top;
    }
    const kept = try keepArgs(self, args);
    defer if (kept.is_copy) self.backing.free(kept.args);
    const bound_this = try thisOf(self, f, this_val);
    if (!has_env) return try self.runChunk(f.chunk_index, f.env, bound_this, f, kept.args);

    const spare = if (is_leaf) self.spare_envs.pop() else null;
    const env = spare orelse try self.heap.newEnv(null);
    defer if (is_leaf) keepEnv(self, env);
    env.parent = f.env;
    env.is_var_scope = true;
    if (needs.args) try defineArgs(self, env, args);
    if (needs.this and !f.is_arrow) try env.defineKept(self.heap.alloc(), bytecode.this_name, bound_this, true);
    if (f.uses_new_target or f.is_derived) try env.defineKept(self.heap.alloc(), bytecode.new_target_name, new_target, true);
    if (f.uses_arguments) try env.defineKept(self.heap.alloc(), "arguments", try makeArguments(self, f, args), false);
    return try self.runChunk(f.chunk_index, env, bound_this, f, kept.args);
}

/// `args` where nothing changes or frees them until the call is over. Those of native code
/// can be the elements of an array that script has.
fn keepArgs(self: *Vm, args: []const Value) Error!struct { args: []const Value, is_copy: bool = false } {
    const start = @intFromPtr(self.stack.items.ptr);
    const at = @intFromPtr(args.ptr);
    if (args.len == 0 or (at >= start and at < start + self.stack.items.len * @sizeOf(Value))) return .{ .args = args };
    if (args.len > max_kept_args) return .{ .args = try self.backing.dupe(Value, args), .is_copy = true };
    try self.addRoom(args.len);
    const top = self.stack.items.len;
    self.stack.appendSliceAssumeCapacity(args);
    return .{ .args = self.stack.items[top..] };
}

/// Arrow functions share `this` with what they are in.
fn thisOf(self: *Vm, f: *const value.JsFunction, this_val: Value) Error!Value {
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
fn keepEnv(self: *Vm, env: *value.Env) void {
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
    if (self.call_depth >= self.limits.max_call_depth) return error.CallDepthExceeded;
    self.call_depth += 1;
    defer self.call_depth -= 1;

    switch (callee) {
        .function => |f| {
            if (!callee.isConstructor()) return self.throwJsError("TypeError", "Value is not a constructor");
            // The constructor of a derived class gets its instance from `super()`.
            if (f.is_derived) return try callFunction(self, f, .undefined, args, new_target);
            const proto = try instances.instanceProto(self, new_target, .object_proto);
            const instance = Value{ .object = try self.heap.newObject(proto) };
            try classes.initFields(self, f, instance);
            const res = try callFunction(self, f, instance, args, new_target);
            return if (res.isObjectLike()) res else instance;
        },
        .native_fn => |nf| {
            if (!nf.is_constructor) {
                return self.throwJsError("TypeError", "Value is not a constructor");
            }
            try self.chargeElements(native_call_cost);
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
