const std = @import("std");
const budget_mod = @import("budget.zig");
const bytecode = @import("../bytecode.zig");
const classes = @import("classes.zig");
const instances = @import("instances.zig");
const objects = @import("objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;
const native_call_cost = budget_mod.native_call_cost;
const property_cost = budget_mod.property_cost;

/// The variables of a call and the arguments it got.
pub const CallFrame = struct { env: *value.Env, args: *value.JsArray };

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

fn callFunction(self: *Vm, f: *value.JsFunction, this_val: Value, args: []const Value, new_target: Value) Error!Value {
    // Nothing but the call itself can hold on to the variables of a function
    // that makes no closures and is not suspended.
    const code = &self.chunks.items[f.chunk_index];
    const before = self.enter(self.realmAt(code.realm));
    defer _ = self.enter(before);
    const is_leaf = code.is_leaf and !f.is_generator and !f.is_async;
    const spare = if (is_leaf) self.spare_frames.pop() else null;
    const call = spare orelse CallFrame{ .env = try self.heap.newEnv(null), .args = try self.heap.newArray() };
    defer if (is_leaf) keepFrame(self, call);
    const call_env = call.env;
    const args_arr = call.args;
    call_env.parent = f.env;
    call_env.is_var_scope = true;
    try self.chargeBytes(args.len * @sizeOf(Value));
    try args_arr.items.appendSlice(self.heap.alloc(), args);
    try call_env.defineKept(self.heap.alloc(), bytecode.args_name, .{ .array = args_arr }, true);
    // Arrow functions share `this` and `new.target` with what they are in.
    const bound_this = if (!f.is_arrow) (if (f.is_strict) this_val else try sloppyThis(self, f, this_val)) else if (f.uses_this) f.env.get(bytecode.this_name) orelse .undefined else .undefined;
    if (!f.is_arrow) try call_env.defineKept(self.heap.alloc(), bytecode.this_name, bound_this, true);
    if (f.uses_new_target or f.is_derived) try call_env.defineKept(self.heap.alloc(), bytecode.new_target_name, new_target, true);
    if (f.uses_arguments) try call_env.defineKept(self.heap.alloc(), "arguments", try makeArguments(self, f, args), false);
    const body_ip = self.chunks.items[f.chunk_index].body_ip;
    // Where the body of a generator starts, which can be inside the variables of the call.
    var body_env = call_env;
    if (f.is_generator) {
        // The parameters are bound at once; the body waits for `next`.
        _ = try self.runCode(f.chunk_index, body_ip, &body_env, bound_this, f);
    }
    const own_proto = if (f.is_generator) try instances.ownProto(self, .{ .function = f }) else null;
    const gen_proto = own_proto orelse if (f.is_async) self.realm.async_generator_proto else self.realm.generator_proto;
    if (f.is_async and f.is_generator) {
        const gen = try self.heap.newAsyncGenerator(.{
            .state = .suspended_start,
            .proto = gen_proto,
            .chunk_index = f.chunk_index,
            .ip = body_ip,
            .env = body_env,
            .this_val = bound_this,
            .current_fn = f,
        });
        return .{ .async_generator = gen };
    }
    if (f.is_generator) {
        const gen = try self.heap.newGenerator(.{
            .state = .suspended_start,
            .proto = gen_proto,
            .chunk_index = f.chunk_index,
            .ip = body_ip,
            .env = body_env,
            .this_val = bound_this,
            .current_fn = f,
        });
        return .{ .generator = gen };
    }
    if (f.is_async) {
        const result_promise = try self.heap.newPromise();
        const frame = try self.heap.newAsyncFrame(.{
            .chunk_index = f.chunk_index,
            .ip = 0,
            .env = call_env,
            .this_val = bound_this,
            .current_fn = f,
            .result_promise = result_promise,
        });
        try self.stepAsyncFrame(frame, .start, .undefined);
        return .{ .promise = result_promise };
    }
    return try self.runChunk(f.chunk_index, call_env, bound_this, f);
}

/// What `this` is in a function that is not strict: always an object.
noinline fn sloppyThis(self: *Vm, f: *const value.JsFunction, this_val: Value) Error!Value {
    if (this_val == .object or !f.uses_this or this_val.isObjectLike()) return this_val;
    return if (this_val.isNullish()) .{ .object = self.realm.global_object } else try self.toObject(this_val);
}

/// Keep the variables of a finished call for the next one.
fn keepFrame(self: *Vm, frame: CallFrame) void {
    frame.env.bindings.clearRetainingCapacity();
    frame.args.items.clearRetainingCapacity();
    self.spare_frames.append(self.backing, frame) catch {};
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
