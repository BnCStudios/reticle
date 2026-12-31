//! The instructions that script spends most of its time in, with the operands they nearly
//! always have. Whatever takes more than that is left to `interpreter.execInstruction`,
//! which can do all of them: nothing here fails, calls script or makes anything.

const std = @import("std");
const budget = @import("budget.zig");
const bytecode = @import("../bytecode.zig");
const hot = @import("hot_blocks.zig");
const numbers = @import("../numbers.zig");
const properties = @import("properties.zig");
const quick = @import("quick.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const OpCode = bytecode.OpCode;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// For code that can be suspended. Run to a logical instruction boundary, then debit and fetch the one
/// instruction that needs the general interpreter. The caller owns unwind
/// and suspension. A partial chunk (generator parameter setup) must stop
/// at its own end even if more fast instructions follow.
pub inline fn nextInstruction(self: *Vm, chunk: *const bytecode.Chunk, ip: *usize, end: usize, base: usize, env: *value.Env, this_val: *const Value) error{InstructionLimitExceeded}!bytecode.Instruction {
    if (chunk.is_closed and end == chunk.code.len) ip.* = run(self, chunk, ip.*, base, env, this_val, .suspendable);
    if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
    const inst = chunk.code[ip.*];
    self.noteOp(inst.op);
    ip.* += 1;
    return inst;
}

/// Run `code` from `start` until an instruction that is not for this. Returns where that is.
/// Each counts as one part of `budget.parts_per_instruction`; the limit is left to the caller.
pub noinline fn run(self: *Vm, chunk: *const bytecode.Chunk, start: usize, base: usize, env: *value.Env, this_val: *const Value, activation: hot.Activation) usize {
    if (@import("builtin").is_test and budget.Testing.generic) return start;
    const code = chunk.code;
    const consts = chunk.consts;
    const stack = self.stack.allocatedSlice();
    const room = stack.len;
    const locals = stack[base..].ptr;
    var ip = start;
    // The next free place. Operands are the places before it.
    var sp = stack.ptr + self.stack.items.len;
    const limit = stack.ptr + room;
    // Whatever comes first: the end of the budget or a question to `Limits.stop`.
    const allowed = (@min(self.limits.max_instructions, self.next_look) -| self.instruction_count) *| budget.parts_per_instruction -| self.parts_debt;
    var left = allowed;
    defer {
        self.noteParts(allowed - left);
        self.stack.items.len = sp - stack.ptr;
        if (self.instruction_count >= self.next_look) self.lookAtStop();
    }

    if (left == 0) return ip;
    // Each instruction goes to the next one by itself, which the processor foresees better than one common jump.
    next: switch (code[ip].op) {
        .get_local => {
            const val = &locals[code[ip].operand];
            if (val.* == .symbol or sp == limit) return ip;
            copy(&sp[0], val);
            sp += 1;
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        .local_const => {
            const parts = comptime OpCode.local_const.metadata().cost;
            const val = &locals[code[ip].operand];
            if (val.* == .symbol or @intFromPtr(sp + 1) >= @intFromPtr(limit) or left < parts) return ip;
            copy(&sp[0], val);
            sp[1] = .{ .number = consts[code[ip + 1].operand].number };
            sp += 2;
            if (hasEnded(&ip, &left, parts)) return ip;
            continue :next code[ip].op;
        },
        .local_local => {
            const parts = comptime OpCode.local_local.metadata().cost;
            const a = &locals[code[ip].operand];
            const b = &locals[code[ip + 1].operand];
            if (a.* == .symbol or b.* == .symbol or @intFromPtr(sp + 1) >= @intFromPtr(limit) or left < parts) return ip;
            copy(&sp[0], a);
            copy(&sp[1], b);
            sp += 2;
            if (hasEnded(&ip, &left, parts)) return ip;
            continue :next code[ip].op;
        },
        .store_local => {
            const to = &locals[code[ip].operand];
            if (to.* == .symbol) return ip;
            sp -= 1;
            copy(to, &sp[0]);
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        .set_local => {
            const to = &locals[code[ip].operand];
            if (to.* == .symbol) return ip;
            copy(to, &(sp - 1)[0]);
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        inline .inc_local, .dec_local => |op| {
            const val = &locals[code[ip].operand];
            if (val.* != .number) return ip;
            val.number += if (op == .inc_local) 1 else -1;
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        .init_local => {
            sp -= 1;
            copy(&locals[code[ip].operand], &sp[0]);
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        .push_const => {
            if (sp == limit) return ip;
            switch (consts[code[ip].operand]) {
                .number => |n| sp[0] = .{ .number = n },
                .made_string => |constant| sp[0] = .{ .string = constant.made },
                else => return ip,
            }
            sp += 1;
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        .push_undef, .push_null, .push_true, .push_false, .push_this => |op| {
            if (sp == limit) return ip;
            sp[0] = switch (op) {
                .push_undef => .undefined,
                .push_null => .null_val,
                .push_true => .{ .bool_val = true },
                .push_false => .{ .bool_val = false },
                else => this_val.*,
            };
            sp += 1;
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        .pop => {
            sp -= 1;
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        .dup => {
            if (sp == limit) return ip;
            copy(&sp[0], &(sp - 1)[0]);
            sp += 1;
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        .dup2 => {
            if (@intFromPtr(sp + 1) >= @intFromPtr(limit)) return ip;
            sp[0..2].* = (sp - 2)[0..2].*;
            sp += 2;
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        .swap => {
            std.mem.swap(Value, &(sp - 1)[0], &(sp - 2)[0]);
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        inline .add, .sub, .mul, .div, .mod, .bit_and, .bit_or, .bit_xor, .shl, .shr, .ushr => |op| {
            const a = &(sp - 2)[0];
            const b = &(sp - 1)[0];
            if (a.* != .number or b.* != .number) return ip;
            a.number = calculate(op, a.number, b.number) orelse return ip;
            sp -= 1;
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        inline .const_add, .const_sub, .const_mul, .const_div, .const_mod, .const_bit_and, .const_bit_or, .const_bit_xor, .const_shl, .const_shr, .const_ushr => |op| {
            const parts = comptime op.metadata().cost;
            const a = &(sp - 1)[0];
            // The slow way needs room for the constant.
            if (a.* != .number or sp == limit or left < parts) return ip;
            a.number = calculate(comptime second(op), a.number, consts[code[ip].operand].number) orelse return ip;
            if (hasEnded(&ip, &left, parts)) return ip;
            continue :next code[ip].op;
        },
        inline .lt, .lte, .gt, .gte => |op| {
            const a = &(sp - 2)[0];
            const b = &(sp - 1)[0];
            if (a.* != .number or b.* != .number) return ip;
            const is_so = compare(op, a.number, b.number);
            sp -= 2;
            decide(self, code, &ip, &left, &sp, is_so, 1);
            if (left == 0) return ip;
            continue :next code[ip].op;
        },
        inline .const_lt, .const_lte, .const_gt, .const_gte, .const_strict_eq, .const_strict_neq => |op| {
            const parts = comptime op.metadata().cost;
            const a = &(sp - 1)[0];
            if (a.* != .number or sp == limit or left < parts) return ip;
            const is_so = compare(comptime second(op), a.number, consts[code[ip].operand].number);
            sp -= 1;
            decide(self, code, &ip, &left, &sp, is_so, parts);
            if (left == 0) return ip;
            continue :next code[ip].op;
        },
        .eq, .neq, .strict_eq, .strict_neq => |op| {
            const a = &(sp - 2)[0];
            const b = &(sp - 1)[0];
            const is_loose = op == .eq or op == .neq;
            const same = same: {
                if (a.* == .number and b.* == .number) break :same a.number == b.number;
                if (is_loose and (a.isNullish() or b.isNullish())) break :same a.isNullish() and b.isNullish();
                if (std.meta.activeTag(a.*) != std.meta.activeTag(b.*)) {
                    if (is_loose) return ip;
                    break :same false;
                }
                // The caller charges for the length of these.
                if (a.* == .string or a.* == .bigint) return ip;
                break :same a.strictEquals(b.*);
            };
            sp -= 2;
            decide(self, code, &ip, &left, &sp, same == (op == .eq or op == .strict_eq), 1);
            if (left == 0) return ip;
            continue :next code[ip].op;
        },
        inline .inc, .dec, .neg, .bit_not => |op| {
            const a = &(sp - 1)[0];
            if (a.* != .number) return ip;
            a.number = switch (op) {
                .inc => a.number + 1,
                .dec => a.number - 1,
                .neg => -a.number,
                else => @floatFromInt(~(int32(a.number) orelse return ip)),
            };
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        .pos, .to_numeric => {
            if ((sp - 1)[0] != .number) return ip;
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        .to_piece => switch ((sp - 1)[0]) {
            .string, .number, .bool_val, .undefined, .null_val => {
                if (hasEnded(&ip, &left, 1)) return ip;
                continue :next code[ip].op;
            },
            else => return ip,
        },
        .log_not => {
            const is_true = (sp - 1)[0].isTruthy();
            sp -= 1;
            decide(self, code, &ip, &left, &sp, !is_true, 1);
            if (left == 0) return ip;
            continue :next code[ip].op;
        },
        .jump => {
            const to = code[ip].operand;
            if (to <= ip and self.heap.isDue()) return ip;
            const back = ip;
            ip = to;
            left -= 1;
            if (code[back].near != 0 and left != 0 and limit - sp >= 4 and !(@import("builtin").is_test and budget.Testing.scalar)) {
                ip = hot.run(self, chunk, env, locals, &sp, back, &left, activation);
            }
            if (left == 0) return ip;
            continue :next code[ip].op;
        },
        inline .jump_if_false, .jump_if_true => |op| {
            if ((sp - 1)[0].isTruthy() == (op == .jump_if_true)) {
                const to = code[ip].operand;
                if (to <= ip and self.heap.isDue()) return ip;
                ip = to;
            } else ip += 1;
            sp -= 1;
            left -= 1;
            if (left == 0) return ip;
            continue :next code[ip].op;
        },
        inline .jump_if_nullish, .jump_if_not_nullish => |op| {
            sp -= 1;
            ip = if (sp[0].isNullish() == (op == .jump_if_nullish)) code[ip].operand else ip + 1;
            left -= 1;
            if (left == 0) return ip;
            continue :next code[ip].op;
        },
        .get_prop => {
            const found = quick.read(self, (sp - 2)[0], (sp - 1)[0], &code[ip].near) orelse return ip;
            if (code[ip].operand == bytecode.for_call and !found.isCallable()) return ip;
            sp -= 1;
            (sp - 1)[0] = found;
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        // Where a name was found is noted at the `get_prop` that also the slow way comes to.
        inline .named, .local_named, .method_named => |op| {
            const parts = comptime op.metadata().cost;
            const get = &code[ip + parts - 1];
            const constant = &consts[code[ip + parts - 2].operand];
            // The slow way makes the string and needs room for it.
            if (constant.* != .made_string or @intFromPtr(sp + 1) >= @intFromPtr(limit) or left < parts) return ip;
            const from = if (op == .local_named) &locals[code[ip].operand] else &(sp - 1)[0];
            const found = quick.named(self, from.*, constant.made_string.made.bytes, &get.near) orelse return ip;
            if (get.operand == bytecode.for_call and !found.isCallable()) return ip;
            if (op != .named) sp += 1;
            (sp - 1)[0] = found;
            if (hasEnded(&ip, &left, parts)) return ip;
            continue :next code[ip].op;
        },
        .ref_key => {
            if ((sp - 1)[0] != .string and properties.elementIndex((sp - 1)[0]) == null or (sp - 2)[0].isNullish()) return ip;
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        .set_prop => {
            const val = (sp - 1)[0];
            if (!quick.write(self, (sp - 3)[0], (sp - 2)[0], val, &code[ip].near)) return ip;
            sp -= 2;
            (sp - 1)[0] = val;
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        .get_var => {
            if (sp == limit) return ip;
            const name = chunk.textAt(code[ip].operand);
            if (quick.variable(self, env, name, &code[ip].near)) |b| {
                if (b.is_uninit or b.is_import) return ip;
                sp[0] = b.val;
            } else {
                if (self.has_long_scope) return ip;
                sp[0] = (quick.global(self, name, &code[ip].near) orelse return ip).val;
            }
            sp += 1;
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        .set_var, .set_var_strict => {
            const name = chunk.textAt(code[ip].operand);
            if (quick.variable(self, env, name, &code[ip].near)) |b| {
                if (b.is_uninit or b.is_const or b.is_import) return ip;
                b.val = (sp - 1)[0];
            } else {
                if (self.has_long_scope) return ip;
                const p = quick.global(self, name, &code[ip].near) orelse return ip;
                if (!p.writable) return ip;
                p.val = (sp - 1)[0];
            }
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        inline .call, .call_method => |op| {
            const count = code[ip].operand;
            const args = (sp - count)[0..count];
            const callee = &(args.ptr - 1)[0];
            if (callee.* != .native_fn) return ip;
            const func = callee.native_fn.quick orelse return ip;
            // The other way asks `Limits.stop` where a call uses up the budget.
            if (left <= budget.quick_call_cost or self.raised_by != 0 or self.call_depth >= self.limits.max_call_depth) return ip;
            const this: Value = if (op == .call) .undefined else (args.ptr - 2)[0];
            const res = func(self, this, args) orelse return ip;
            sp = args.ptr - @as(usize, if (op == .call) 0 else 1);
            copy(&(sp - 1)[0], &res);
            left -= budget.quick_call_cost;
            if (hasEnded(&ip, &left, 1)) return ip;
            continue :next code[ip].op;
        },
        else => return ip,
    }
}

/// A number was most often written in two parts just before, which the processor cannot read as one
/// without waiting for both to reach the cache.
inline fn copy(to: *Value, from: *const Value) void {
    if (from.* == .number) to.* = .{ .number = from.number } else to.* = from.*;
}

/// Go on behind `count` instructions. Whether the budget ends there.
inline fn hasEnded(ip: *usize, left: *usize, comptime count: usize) bool {
    ip.* += count;
    left.* -= count;
    return left.* == 0;
}

/// Go on after a comparison of `parts` instructions: through the jump that most often follows, or
/// with the result on the stack, where the comparison has left room.
inline fn decide(self: *Vm, code: []const bytecode.Instruction, ip: *usize, left: *usize, sp: *[*]Value, is_so: bool, comptime parts: usize) void {
    const at = ip.* + parts;
    const then = code[at];
    if ((then.op == .jump_if_false or then.op == .jump_if_true) and left.* > parts) {
        const jumps = is_so == (then.op == .jump_if_true);
        if (!jumps or then.operand > at or !self.heap.isDue()) {
            ip.* = if (jumps) then.operand else at + 1;
            left.* -= parts + 1;
            return;
        }
    }
    sp.*[0] = .{ .bool_val = is_so };
    sp.* += 1;
    ip.* = at;
    left.* -= parts;
}

/// The operator of an instruction that brings its second operand.
fn second(comptime op: OpCode) OpCode {
    return @field(OpCode, @tagName(op)["const_".len..]);
}

inline fn calculate(comptime op: OpCode, x: f64, y: f64) ?f64 {
    switch (op) {
        .add => return x + y,
        .sub => return x - y,
        .mul => return x * y,
        .div => return x / y,
        .mod => return remainder(x, y),
        else => {},
    }
    const a = int32(x) orelse return null;
    const b = int32(y) orelse return null;
    const shift: u5 = @truncate(@as(u32, @bitCast(b)));
    return switch (op) {
        .bit_and => @floatFromInt(a & b),
        .bit_or => @floatFromInt(a | b),
        .bit_xor => @floatFromInt(a ^ b),
        .shl => @floatFromInt(a << shift),
        .shr => @floatFromInt(a >> shift),
        .ushr => @floatFromInt(@as(u32, @bitCast(a)) >> shift),
        else => comptime unreachable,
    };
}

inline fn compare(comptime op: OpCode, x: f64, y: f64) bool {
    return switch (op) {
        .lt => x < y,
        .lte => x <= y,
        .gt => x > y,
        .gte => x >= y,
        .strict_eq => x == y,
        .strict_neq => x != y,
        else => comptime unreachable,
    };
}

/// ECMA-262 `ToInt32`, or null for numbers so large that it takes longer.
const int32 = hot.int32;

inline fn remainder(a: f64, b: f64) f64 {
    if (a >= 0 and a <= std.math.maxInt(u32) and b >= 1 and b <= std.math.maxInt(u32)) {
        const x: u32 = @intFromFloat(a);
        const y: u32 = @intFromFloat(b);
        // What is not an integer takes longer. Zero is never negative here: `a` can be -0.
        if (@as(f64, @floatFromInt(x)) == a and @as(f64, @floatFromInt(y)) == b and x != 0) return @floatFromInt(x % y);
    }
    return numbers.remainder(a, b);
}
