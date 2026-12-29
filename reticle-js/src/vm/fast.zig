//! The instructions that script spends most of its time in, with the operands they nearly
//! always have. Whatever takes more than that is left to `interpreter.execInstruction`,
//! which can do all of them: nothing here fails, calls script or makes anything.

const std = @import("std");
const budget = @import("budget.zig");
const bytecode = @import("../bytecode.zig");
const numbers = @import("../numbers.zig");
const properties = @import("properties.zig");
const quick = @import("quick.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;

/// What calling a native function costs besides the instruction.
const call_cost = @divExact(budget.native_call_cost, budget.elements_per_instruction);

/// Run `code` from `start` until an instruction that is not for this. Returns where that is.
/// Every instruction is counted like the others; the limit is left to the caller.
pub noinline fn run(self: *Vm, chunk: *const bytecode.Chunk, start: usize, base: usize, env: *value.Env, this_val: *const Value) usize {
    const code = chunk.code;
    const consts = chunk.consts;
    const stack = self.stack.allocatedSlice();
    const room = @min(self.stack_room, stack.len);
    const locals = stack[base..].ptr;
    var ip = start;
    // The next free place. Operands are the places before it.
    var sp = stack.ptr + self.stack.items.len;
    const limit = stack.ptr + room;
    // Whatever comes first: the end of the budget or a question to `Limits.stop`.
    const allowed = @min(self.limits.max_instructions, self.next_look) -| self.instruction_count;
    var left = allowed;
    defer {
        self.instruction_count += allowed - left;
        self.stack.items.len = sp - stack.ptr;
    }

    while (left > 0) {
        std.debug.assert(@intFromPtr(sp) >= @intFromPtr(locals) and @intFromPtr(sp) <= @intFromPtr(limit));
        const inst = code[ip];
        switch (inst.op) {
            .get_local => {
                const val = &locals[inst.operand];
                if (val.* == .symbol or sp == limit) return ip;
                sp[0] = val.*;
                sp += 1;
            },
            .store_local => {
                const to = &locals[inst.operand];
                if (to.* == .symbol) return ip;
                sp -= 1;
                to.* = sp[0];
            },
            .set_local => {
                const to = &locals[inst.operand];
                if (to.* == .symbol) return ip;
                to.* = (sp - 1)[0];
            },
            .inc_local, .dec_local => {
                const val = &locals[inst.operand];
                if (val.* != .number) return ip;
                val.number += if (inst.op == .inc_local) 1 else -1;
            },
            .init_local => {
                sp -= 1;
                locals[inst.operand] = sp[0];
            },
            .push_const => {
                if (sp == limit) return ip;
                switch (consts[inst.operand]) {
                    .number => |n| sp[0] = .{ .number = n },
                    .made_string => |constant| sp[0] = .{ .string = constant.made },
                    else => return ip,
                }
                sp += 1;
            },
            .push_undef, .push_null, .push_true, .push_false, .push_this => {
                if (sp == limit) return ip;
                sp[0] = switch (inst.op) {
                    .push_undef => .undefined,
                    .push_null => .null_val,
                    .push_true => .{ .bool_val = true },
                    .push_false => .{ .bool_val = false },
                    else => this_val.*,
                };
                sp += 1;
            },
            .pop => sp -= 1,
            .dup => {
                if (sp == limit) return ip;
                sp[0] = (sp - 1)[0];
                sp += 1;
            },
            .dup2 => {
                if (@intFromPtr(sp + 1) >= @intFromPtr(limit)) return ip;
                sp[0..2].* = (sp - 2)[0..2].*;
                sp += 2;
            },
            .swap => std.mem.swap(Value, &(sp - 1)[0], &(sp - 2)[0]),
            .add, .sub, .mul, .div, .mod => {
                const a = &(sp - 2)[0];
                const b = &(sp - 1)[0];
                if (a.* != .number or b.* != .number) return ip;
                const x = a.number;
                const y = b.number;
                a.number = switch (inst.op) {
                    .add => x + y,
                    .sub => x - y,
                    .mul => x * y,
                    .div => x / y,
                    else => remainder(x, y),
                };
                sp -= 1;
            },
            .bit_and, .bit_or, .bit_xor, .shl, .shr, .ushr => {
                const a = &(sp - 2)[0];
                const b = &(sp - 1)[0];
                if (a.* != .number or b.* != .number) return ip;
                const x = int32(a.number) orelse return ip;
                const y = int32(b.number) orelse return ip;
                const shift: u5 = @truncate(@as(u32, @bitCast(y)));
                a.number = switch (inst.op) {
                    .bit_and => @floatFromInt(x & y),
                    .bit_or => @floatFromInt(x | y),
                    .bit_xor => @floatFromInt(x ^ y),
                    .shl => @floatFromInt(x << shift),
                    .shr => @floatFromInt(x >> shift),
                    else => @floatFromInt(@as(u32, @bitCast(x)) >> shift),
                };
                sp -= 1;
            },
            .lt, .lte, .gt, .gte => {
                const a = &(sp - 2)[0];
                const b = &(sp - 1)[0];
                if (a.* != .number or b.* != .number) return ip;
                const x = a.number;
                const y = b.number;
                const is_so = switch (inst.op) {
                    .lt => x < y,
                    .lte => x <= y,
                    .gt => x > y,
                    else => x >= y,
                };
                a.* = .{ .bool_val = is_so };
                sp -= 1;
            },
            .eq, .neq, .strict_eq, .strict_neq => {
                const a = &(sp - 2)[0];
                const b = &(sp - 1)[0];
                const is_loose = inst.op == .eq or inst.op == .neq;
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
                a.* = .{ .bool_val = same == (inst.op == .eq or inst.op == .strict_eq) };
                sp -= 1;
            },
            .inc, .dec, .neg, .bit_not => {
                const a = &(sp - 1)[0];
                if (a.* != .number) return ip;
                a.number = switch (inst.op) {
                    .inc => a.number + 1,
                    .dec => a.number - 1,
                    .neg => -a.number,
                    else => @floatFromInt(~(int32(a.number) orelse return ip)),
                };
            },
            .pos, .to_numeric => if ((sp - 1)[0] != .number) return ip,
            .log_not => {
                const is_true = (sp - 1)[0].isTruthy();
                (sp - 1)[0] = .{ .bool_val = !is_true };
            },
            .jump => {
                if (inst.operand <= ip and self.heap.isDue()) return ip;
                ip = inst.operand;
                left -= 1;
                continue;
            },
            .jump_if_false, .jump_if_true => {
                if ((sp - 1)[0].isTruthy() == (inst.op == .jump_if_true)) {
                    if (inst.operand <= ip and self.heap.isDue()) return ip;
                    sp -= 1;
                    ip = inst.operand;
                    left -= 1;
                    continue;
                }
                sp -= 1;
            },
            .jump_if_nullish, .jump_if_not_nullish => {
                sp -= 1;
                if (sp[0].isNullish() == (inst.op == .jump_if_nullish)) {
                    ip = inst.operand;
                    left -= 1;
                    continue;
                }
            },
            .get_prop => {
                const found = quick.read(self, (sp - 2)[0], (sp - 1)[0], &code[ip].near) orelse return ip;
                if (inst.operand == bytecode.for_call and !found.isCallable()) return ip;
                sp -= 1;
                (sp - 1)[0] = found;
            },
            .ref_key => if ((sp - 1)[0] != .string and properties.elementIndex((sp - 1)[0]) == null or (sp - 2)[0].isNullish()) return ip,
            .set_prop => {
                const val = (sp - 1)[0];
                if (!quick.write(self, (sp - 3)[0], (sp - 2)[0], val, &code[ip].near)) return ip;
                sp -= 2;
                (sp - 1)[0] = val;
            },
            .get_var => {
                if (sp == limit) return ip;
                const name = chunk.textAt(inst.operand);
                if (quick.variable(self, env, name, &code[ip].near)) |b| {
                    if (b.is_uninit or b.is_import) return ip;
                    sp[0] = b.val;
                } else {
                    if (self.has_long_scope) return ip;
                    sp[0] = (quick.global(self, name, &code[ip].near) orelse return ip).val;
                }
                sp += 1;
            },
            .set_var, .set_var_strict => {
                const name = chunk.textAt(inst.operand);
                if (quick.variable(self, env, name, &code[ip].near)) |b| {
                    if (b.is_uninit or b.is_const or b.is_import) return ip;
                    b.val = (sp - 1)[0];
                } else {
                    if (self.has_long_scope) return ip;
                    const p = quick.global(self, name, &code[ip].near) orelse return ip;
                    if (!p.writable) return ip;
                    p.val = (sp - 1)[0];
                }
            },
            .call, .call_method => {
                const args = (sp - inst.operand)[0..inst.operand];
                const callee = &(args.ptr - 1)[0];
                if (callee.* != .native_fn) return ip;
                const func = callee.native_fn.quick orelse return ip;
                // The other way asks `Limits.stop` where a call uses up the budget.
                if (left <= call_cost or self.raised_by != 0 or self.call_depth >= self.limits.max_call_depth) return ip;
                const this: Value = if (inst.op == .call) .undefined else (args.ptr - 2)[0];
                const res = func(self, this, args) orelse return ip;
                sp = args.ptr - @as(usize, if (inst.op == .call) 1 else 2);
                sp[0] = res;
                sp += 1;
                left -= call_cost;
            },
            else => return ip,
        }
        ip += 1;
        left -= 1;
    }
    return ip;
}

/// ECMA-262 `ToInt32`, or null for numbers so large that it takes longer.
inline fn int32(n: f64) ?i32 {
    if (!(@abs(n) < 9007199254740992)) return null;
    return @truncate(@as(i64, @intFromFloat(n)));
}

inline fn remainder(a: f64, b: f64) f64 {
    if (a >= 0 and a <= std.math.maxInt(u32) and b >= 1 and b <= std.math.maxInt(u32)) {
        const x: u32 = @intFromFloat(a);
        const y: u32 = @intFromFloat(b);
        // What is not an integer takes longer. Zero is never negative here: `a` can be -0.
        if (@as(f64, @floatFromInt(x)) == a and @as(f64, @floatFromInt(y)) == b and x != 0) return @floatFromInt(x % y);
    }
    return numbers.remainder(a, b);
}
