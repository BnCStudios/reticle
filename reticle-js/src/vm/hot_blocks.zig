//! Register execution for counted loops. The table belongs to the compiled
//! unit. It contains bytecode offsets and numbers, never pointers into a
//! realm, an activation or the GC heap.
const std = @import("std");
const bc = @import("../bytecode.zig");
const budget = @import("budget.zig");
const contract = @import("../jit/contract.zig");
const evaluate = @import("../jit/evaluate.zig");
const planning = @import("../jit/plan.zig");
const quick = @import("quick.zig");
const value = @import("../value.zig");
const Vm = @import("../vm.zig").Vm;
const Value = value.Value;

pub const Block = struct {
    visits: u8 = 0,
    counter: u32,
    accumulator: u32,
    end: f64,
    update: planning.Update,
    operand: f64 = 0,
    method_ip: usize = 0,
    after_call: usize = 0,
    addend: ?f64 = null,
    mask: ?i32 = null,
    periodic: ?struct { divisor: u32, residue: u32, exit: usize } = null,
    cost: usize = 0,
    /// How whole segments of it run on plain numbers, if they can.
    plan: ?planning.Plan = null,
};

/// What the running code is part of. A generator or an async function can be left in the middle and
/// go on later, so its loops stay out of the numeric kernels.
pub const Activation = enum { plain, suspendable };

/// Index zero means ordinary dispatch. A backward jump has no name hint.
pub fn index(alloc: std.mem.Allocator, code: []bc.Instruction, constants: []const bc.ConstVal) error{OutOfMemory}!?[*]Block {
    var blocks: std.ArrayList(Block) = .empty;
    for (code, 0..) |*inst, ip| {
        if (inst.op != .jump or inst.operand >= ip) continue;
        const block = recognize(code, constants, inst.operand, ip) orelse continue;
        try blocks.append(alloc, block);
        inst.near = @intCast(blocks.items.len);
        if (blocks.items.len == std.math.maxInt(u16)) break;
    }
    return if (blocks.items.len == 0) null else blocks.items.ptr;
}

const Cursor = struct {
    code: []const bc.Instruction,
    constants: []const bc.ConstVal,
    ip: usize,

    fn take(c: *Cursor, op: bc.OpCode) ?u32 {
        if (c.ip >= c.code.len or c.code[c.ip].op.first() != op) return null;
        defer c.ip += 1;
        return c.code[c.ip].operand;
    }

    fn number(c: *Cursor) ?f64 {
        const k = c.constants[c.take(.push_const) orelse return null];
        return if (k == .number) k.number else null;
    }
};

fn unsigned(n: f64) ?u32 {
    if (!(n >= 0 and n <= std.math.maxInt(u32)) or @trunc(n) != n) return null;
    return @intFromFloat(n);
}

/// Match logical instructions, including the tails left behind by fuse.mark.
/// Only the taken loop path is covered. Anything in a side arm runs normally.
fn recognize(code: []const bc.Instruction, constants: []const bc.ConstVal, head: usize, back: usize) ?Block {
    var c = Cursor{ .code = code[0..back], .constants = constants, .ip = head };
    const counter = c.take(.get_local) orelse return null;
    const bound = c.number() orelse return null;
    _ = c.take(.lt) orelse return null;
    _ = c.take(.jump_if_false) orelse return null;

    var b = Block{ .counter = counter, .end = bound, .accumulator = undefined, .update = .add_index };
    b.method_ip = c.ip;
    if (c.take(.get_var) != null) {
        _ = c.take(.dup) orelse return null;
        const name = c.take(.push_const) orelse return null;
        if (constants[name] != .string) return null;
        _ = c.take(.get_prop) orelse return null;
        b.accumulator = c.take(.get_local) orelse return null;
        b.operand = c.number() orelse return null;
        if (c.take(.call_method) != 2) return null;
        b.after_call = c.ip;
        b.update = .method;
    } else {
        b.accumulator = c.take(.get_local) orelse return null;
        if (c.take(.get_local)) |other| {
            if (other != counter) return null;
            _ = c.take(.add) orelse return null;
        } else {
            b.operand = c.number() orelse return null;
            _ = c.take(.mul) orelse return null;
            b.update = .multiply;
        }
    }
    if (counter == b.accumulator) return null;
    if (c.ip < back and code[c.ip].op == .const_add) {
        b.addend = c.number() orelse return null;
        _ = c.take(.add) orelse return null;
    }
    if (c.ip < back and code[c.ip].op == .const_bit_and) {
        b.mask = int32(c.number() orelse return null) orelse return null;
        _ = c.take(.bit_and) orelse return null;
    }
    if (c.take(.store_local) != b.accumulator) return null;
    if (c.take(.get_local)) |slot| {
        if (slot != counter or unsigned(bound) == null) return null;
        const divisor = unsigned(c.number() orelse return null) orelse return null;
        if (divisor == 0) return null;
        _ = c.take(.mod) orelse return null;
        const residue = unsigned(c.number() orelse return null) orelse return null;
        _ = c.take(.strict_eq) orelse return null;
        if ((c.take(.jump_if_false) orelse return null) != back - 1) return null;
        b.periodic = .{ .divisor = divisor, .residue = residue, .exit = c.ip };
        c.ip = back - 1;
    }
    if (c.take(.inc_local) != counter or c.ip != back) return null;
    const prefix = if (b.periodic) |p| p.exit else back - 1;
    b.cost = prefix - head + 2 + @as(usize, if (b.update == .method) budget.quick_call_cost else 0);
    b.plan = planning.of(.{ .update = b.update, .operand = b.operand, .addend = b.addend, .mask = b.mask });
    return b;
}

const Method = struct {
    receiver: Value,
    func: *const fn (*anyopaque, Value, []const Value) ?Value,
    intrinsic: value.JsNativeFn.Intrinsic,
};

fn resolve(vm: *Vm, env: *value.Env, chunk: *const bc.Chunk, ip: usize) ?Method {
    if (vm.has_long_scope or vm.raised_by != 0 or vm.call_depth >= vm.limits.max_call_depth) return null;
    const code = chunk.code[ip..];
    const name = chunk.textAt(code[0].operand);
    const obj = if (quick.variable(vm, env, name, &code[0].near)) |binding| blk: {
        if (binding.is_uninit or binding.is_import) return null;
        break :blk binding.val;
    } else (quick.global(vm, name, &code[0].near) orelse return null).val;
    if (obj != .object) return null;
    const key = chunk.consts[code[2].operand];
    if (key != .made_string) return null;
    const method = quick.cachedData(obj.object, key.made_string.made.bytes, code[3].near) orelse return null;
    if (method != .native_fn) return null;
    return .{ .receiver = obj, .func = method.native_fn.quick orelse return null, .intrinsic = method.native_fn.intrinsic };
}

pub inline fn int32(n: f64) ?i32 {
    if (!(@abs(n) < 9007199254740992)) return null;
    return @truncate(@as(i64, @intFromFloat(n)));
}

/// Whether nothing can come between the rounds of a segment. No kernel makes anything, so a collection
/// that is not due before it is not due in it. `method` was looked up for this entry.
fn runsSegments(vm: *const Vm, b: *const Block, activation: Activation, method: Method) bool {
    if (@import("builtin").is_test and evaluate.Testing.off) return false;
    const plan = b.plan orelse return false;
    if (activation != .plain or vm.heap.limits.stress or vm.heap.isDue()) return false;
    return !plan.needs_imul or method.intrinsic == .math_imul;
}

pub noinline fn run(vm: *Vm, chunk: *const bc.Chunk, env: *value.Env, locals: [*]Value, sp: *[*]Value, back: usize, remaining: *usize, activation: Activation) usize {
    const jump = chunk.code[back];
    const head = jump.operand;
    const block = &chunk.blocks.?[jump.near - 1];
    if (block.visits < 8) {
        block.visits += 1;
        return head;
    }
    const b = block.*;
    var left = remaining.*;
    const index_slot = &locals[b.counter];
    const acc = &locals[b.accumulator];
    if (index_slot.* != .number or acc.* != .number or left < b.cost) return head;
    var i = index_slot.number;
    var x = acc.number;
    // The counter advances by exactly one between side exits. Compute the
    // next match once, while it is known to stay in the exact u32 range.
    const side_at: f64 = if (b.periodic) |p| side: {
        const start = unsigned(i) orelse return head;
        if (p.residue >= p.divisor) break :side b.end;
        const rem = start % p.divisor;
        const delta = if (p.residue >= rem) p.residue - rem else p.divisor - (rem - p.residue);
        break :side i + @as(f64, @floatFromInt(delta));
    } else b.end;
    // No script, allocation or safepoint between this lookup and spilling
    // both locals. Reacquire the method even after a single side exit.
    const method = if (b.update == .method) resolve(vm, env, chunk, b.method_ip) orelse return head else undefined;
    const plan = if (runsSegments(vm, &b, activation, method)) b.plan else null;
    var args = [_]Value{ undefined, .{ .number = b.operand } };
    defer {
        remaining.* = left;
        index_slot.number = i;
        acc.number = x;
    }
    while (i < b.end and left >= b.cost) {
        if (plan) |*p| if (p.admits(x)) {
            const segment = planning.segment(i, b.end, if (b.periodic != null) side_at else null, left, b.cost);
            if (segment.trips > 0) {
                x = evaluate.run(vm.limits.code_memory, p, x, @intFromFloat(i), segment.trips);
                i += @floatFromInt(segment.trips);
                left -= contract.debit(segment.trips, b.cost);
                continue;
            }
        };
        var called: Value = undefined;
        var next = switch (b.update) {
            .add_index => x + i,
            .multiply => x * b.operand,
            .method => n: {
                args[0] = .{ .number = x };
                called = method.func(vm, method.receiver, &args) orelse break;
                if (called != .number) return resumeAfterCall(&b, head, sp, &left, called);
                break :n called.number;
            },
        };
        if (b.addend) |a| next += a;
        if (b.mask) |mask| {
            const bits = int32(next) orelse {
                if (b.update == .method) return resumeAfterCall(&b, head, sp, &left, called);
                break;
            };
            next = @floatFromInt(bits & mask);
        }
        x = next;
        if (i == side_at) {
            left -= b.cost - 2;
            return b.periodic.?.exit;
        }
        i += 1;
        left -= b.cost;
        if (vm.heap.isDue()) {
            left += 1;
            return back;
        }
    }
    return head;
}

/// A successful quick call must never be repeated, even if its result
/// cannot stay in a numeric register. Materialize exactly its stack result.
fn resumeAfterCall(b: *const Block, head: usize, sp: *[*]Value, left: *usize, result: Value) usize {
    sp.*[0] = result;
    sp.* += 1;
    left.* -= b.after_call - head + budget.quick_call_cost;
    return b.after_call;
}
