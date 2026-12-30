//! The loop that runs script. A call of a plain function goes on in it, so that script can
//! call itself as deep as in a browser and takes no more of the native stack for that. What
//! gets called by native code, and generators and async functions, begin a loop of their own.

const std = @import("std");
const bytecode = @import("../bytecode.zig");
const calls = @import("calls.zig");
const collect = @import("collect.zig");
const fast = @import("fast.zig");
const interpreter = @import("interpreter.zig");
const muting = @import("muting.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Env = value.Env;
const Error = vm_mod.Error;
const Realm = @import("../realm.zig").Realm;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// A running piece of script. It must not move: `Vm.frames` leads to it.
pub const Call = struct {
    frame: collect.Frame,
    chunk: bytecode.Chunk,
    ip: usize = 0,
    /// Where it is over, if nothing returns before.
    end: usize,
    env: **Env,
    handlers: std.ArrayListUnmanaged(interpreter.TryHandler) = .empty,
    /// Of a call in the loop of its caller.
    from: From = undefined,

    const From = struct {
        call: *Call,
        env: *Env,
        realm: *Realm,
        /// Where the result goes on the operand stack.
        result_at: usize,
        is_new: bool,
        /// The outermost one of the call, when nothing can hold on to it.
        spare: ?*Env,
    };
};

/// Test-only view of a call that an error leaves, while its variables are still there.
pub const Testing = if (@import("builtin").is_test) struct {
    pub threadlocal var failed: ?*const fn (vm: *const Vm, call: *const Call) void = null;
} else struct {};

/// Room for calls, taken again for the next ones.
pub const Room = struct {
    free: std.ArrayListUnmanaged(*Call) = .empty,
    made: usize = 0,

    fn take(self: *Room, allocator: std.mem.Allocator) error{OutOfMemory}!*Call {
        if (self.free.pop()) |call| return call;
        // So that there is always a place to give it back to.
        try self.free.ensureTotalCapacity(allocator, self.made + 1);
        const call = try allocator.create(Call);
        call.handlers = .empty;
        self.made += 1;
        return call;
    }

    fn give(self: *Room, call: *Call) void {
        call.handlers.clearRetainingCapacity();
        self.free.appendAssumeCapacity(call);
    }

    /// Free what no call has now.
    pub fn trim(self: *Room, allocator: std.mem.Allocator) void {
        self.made -= self.free.items.len;
        for (self.free.items) |call| {
            call.handlers.deinit(allocator);
            allocator.destroy(call);
        }
        if (self.made == 0) self.free.clearAndFree(allocator) else self.free.clearRetainingCapacity();
    }
};

/// Run `first`, which the caller has made and frees, to its end.
pub fn run(self: *Vm, first: *Call) Error!Value {
    self.noteEntry(@frameAddress());
    first.frame.outer = self.frames;
    begin(self, first);
    var at = first;
    while (true) {
        if (step(self, &at)) |ended| {
            const result = ended orelse continue;
            if (at == first) {
                self.stack.items.len = first.frame.base;
                self.frames = first.frame.outer;
                return result;
            }
            at = leave(self, at, result);
        } else |raw| while (true) {
            const err = self.heap.reasonFor(raw);
            if (self.handlerFor(err, &at.handlers)) |handler| {
                self.stack.items.len = handler.stack_height;
                at.env.* = handler.env;
                at.ip = handler.catch_ip;
                break;
            }
            if (@import("builtin").is_test) if (Testing.failed) |note| note(self, at);
            if (err == error.JsException) muting.noteLeaving(self, at.frame.chunk_index);
            if (at == first) {
                self.stack.items.len = first.frame.base;
                self.frames = first.frame.outer;
                return err;
            }
            at = leave(self, at, null);
        }
    }
}

fn begin(self: *Vm, call: *Call) void {
    std.debug.assert(call.chunk.realm == self.realm.id);
    self.frames = &call.frame;
    muting.forget(self);
    self.safePoint();
}

/// Run the plain instructions and one other. Gives what the code returned with.
inline fn step(self: *Vm, at: **Call) Error!?Value {
    const call = at.*;
    if (call.ip >= call.end) return @as(Value, .undefined);
    if (call.chunk.is_closed and call.end == call.chunk.code.len) call.ip = fast.run(self, &call.chunk, call.ip, call.frame.base, call.env.*, &call.frame.this_val, .plain);
    if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
    const inst = call.chunk.code[call.ip];
    self.noteOp(inst.op);
    call.ip += 1;
    if (plainCall(self, inst)) |found| {
        at.* = try enter(self, call, found);
        return null;
    }
    return self.execInstruction(&call.chunk, inst, &call.ip, call.env, call.frame.this_val, call.frame.function, &call.handlers);
}

const Found = struct { function: *value.JsFunction, this_val: Value, args: []const Value, result_at: usize, is_new: bool = false };

/// What `inst` calls, if that is a function which can run in this loop.
inline fn plainCall(self: *Vm, inst: bytecode.Instruction) ?Found {
    const stack = self.stack.items;
    var found: Found = switch (inst.op) {
        .call, .call_new, .call_method => found: {
            // The callee is below the arguments, and what a method is called on below that.
            const below: usize = if (inst.op == .call_method) 2 else 1;
            if (stack.len < inst.operand + below) return null;
            const args_at = stack.len - inst.operand;
            const callee = stack[args_at - 1];
            if (callee != .function) return null;
            break :found .{
                .function = callee.function,
                .this_val = if (inst.op == .call_method) stack[args_at - 2] else .undefined,
                .args = stack[args_at..],
                .result_at = args_at - below,
                .is_new = inst.op == .call_new,
            };
        },
        .call_spread => found: {
            if (stack.len < 3) return null;
            const callee = stack[stack.len - 2];
            const args = stack[stack.len - 1];
            if (callee != .function or args != .array or args.array.items.items.len > self.stack.capacity - stack.len) return null;
            break :found .{ .function = callee.function, .this_val = stack[stack.len - 3], .args = args.array.items.items, .result_at = stack.len - 3, .is_new = inst.operand == 1 };
        },
        else => return null,
    };
    const f = found.function;
    if (f.is_generator or f.is_async) return null;
    if (if (found.is_new) !(Value{ .function = f }).isConstructor() else f.is_class) return null;
    if (inst.op == .call_spread) {
        // On the stack nothing changes them.
        self.stack.appendSliceAssumeCapacity(found.args);
        found.args = self.stack.items[stack.len..];
    }
    return found;
}

fn enter(self: *Vm, from: *Call, found: Found) Error!*Call {
    if (self.call_depth >= self.limits.max_call_depth) return self.throwTooDeep();
    self.call_depth += 1;
    errdefer self.call_depth -= 1;
    const f = found.function;
    const callee: Value = .{ .function = f };
    const this_val = if (found.is_new) try calls.newInstance(self, f, callee) else found.this_val;
    const code = &self.chunks.items[f.chunk_index];
    const realm = self.enter(self.realmAt(code.realm));
    errdefer _ = self.enter(realm);
    try self.chargeBytes(found.args.len * @sizeOf(Value));
    const bound_this = try calls.thisOf(self, f, this_val);
    const env = try calls.envOf(self, f, code, bound_this, found.args, if (found.is_new) callee else .undefined);

    const call = try self.call_room.take(self.backing);
    const handlers = call.handlers;
    call.* = .{
        .frame = .{ .outer = self.frames, .env = undefined, .handlers = &call.handlers, .this_val = bound_this, .function = f, .chunk_index = f.chunk_index, .base = self.stack.items.len, .args = found.args },
        .chunk = code.*,
        .end = code.code.len,
        .env = &call.from.env,
        .handlers = handlers,
        .from = .{ .call = from, .env = env, .realm = realm, .result_at = found.result_at, .is_new = found.is_new, .spare = if (code.is_leaf and env != f.env) env else null },
    };
    call.frame.env = &call.from.env;
    begin(self, call);
    return call;
}

/// Take `call` away and go on with its caller, which gets `result` unless there was an error.
fn leave(self: *Vm, call: *Call, result: ?Value) *Call {
    const from = &call.from;
    const caller = from.call;
    self.frames = call.frame.outer;
    _ = self.enter(from.realm);
    self.call_depth -= 1;
    if (from.spare) |env| calls.keepEnv(self, env);
    self.stack.items.len = from.result_at;
    if (result) |val| {
        // A constructor of a derived class has seen to this itself.
        const is_instance = from.is_new and !call.frame.function.?.is_derived and !val.isObjectLike();
        self.stack.appendAssumeCapacity(if (is_instance) call.frame.this_val else val);
    }
    self.call_room.give(call);
    return caller;
}
