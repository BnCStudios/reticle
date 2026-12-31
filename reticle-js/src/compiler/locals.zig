//! Moves variables that nothing but their own function can see from environments to
//! slots of the operand stack. Runs on finished code: a variable stays where it is when
//! a function inside uses it, or when code that is not known yet could. A function that has
//! a variable of the same name for itself does not use the one outside.
//!
//! An environment that has no variable left is not made at all.

const std = @import("std");
const bytecode = @import("../bytecode.zig");
const compiler = @import("../compiler.zig");

const Allocator = std.mem.Allocator;
const ConstVal = bytecode.ConstVal;
const Error = compiler.Error;
const Instruction = bytecode.Instruction;
const OpCode = bytecode.OpCode;

/// Of one function. The others stay in environments. `Vm.stack` has room for this many per call.
pub const max_slots = 64;

const Id = u32;
const none = std.math.maxInt(u32);

pub const Input = struct {
    code: []const Instruction,
    consts: *std.ArrayListUnmanaged(ConstVal),
    /// Where the code is entered besides its start.
    body_ip: usize,
    /// Whether the outermost variables belong to one call, which starts at 0 and gets to the end.
    is_plain: bool,
    /// Which instructions define a variable that others of its block can come before, in order.
    late_functions: []const u32,
};

pub const Output = struct {
    code: []Instruction,
    body_ip: usize,
    needs: bytecode.Needs,
};

/// What the chunks need from those around them. They have to be rewritten from the last to the
/// first, so that those inside another one come before it.
pub const Names = struct {
    scratch: Allocator,
    ids: std.StringHashMapUnmanaged(Id) = .empty,
    /// The chunks that mention an internal name, in their order, by id.
    chunks: std.ArrayListUnmanaged(std.ArrayListUnmanaged(u32)) = .empty,
    /// The chunks that use a name without having a variable for it, by id. A chunk stands here for
    /// those inside it once it was looked at. The last is the one that comes first in the code.
    open: std.ArrayListUnmanaged(std.ArrayListUnmanaged(u32)) = .empty,
    /// The last chunk inside each, itself included.
    ends: []u32 = &.{},

    /// Stands for all names.
    const any = "%any";

    pub fn collect(scratch: Allocator, inputs: []const Input) Error!Names {
        var self: Names = .{ .scratch = scratch };
        self.ends = try scratch.alloc(u32, inputs.len);
        var i = inputs.len;
        while (i > 0) {
            i -= 1;
            self.ends[i] = @intCast(i);
            for (inputs[i].consts.items) |constant| if (constant == .func_proto) {
                self.ends[i] = @max(self.ends[i], self.ends[constant.func_proto.chunk_index]);
            };
        }
        for ([_][]const u8{ any, bytecode.args_name, bytecode.this_name, bytecode.new_target_name, "arguments" }) |name| _ = try self.idOf(name);
        for (inputs, 0..) |input, chunk| for (input.code, 0..) |inst, ip| switch (inst.op) {
            .call_eval => try self.note(any, chunk),
            .get_this, .ret_derived, .call_super, .call_super_spread => try self.note(bytecode.this_name, chunk),
            .make_closure => {
                const proto = input.consts.items[inst.operand].func_proto;
                if (proto.is_arrow and proto.uses_this) try self.note(bytecode.this_name, chunk);
            },
            .get_var => if (std.mem.eql(u8, textOf(input.consts.items, inst.operand), bytecode.args_name) and !isRest(input.code, ip, input.consts.items)) try self.note(bytecode.args_name, chunk),
            else => {},
        };
        return self;
    }

    fn idOf(self: *Names, name: []const u8) Error!Id {
        const entry = try self.ids.getOrPut(self.scratch, name);
        if (!entry.found_existing) {
            entry.value_ptr.* = @intCast(self.chunks.items.len);
            try self.chunks.append(self.scratch, .empty);
            try self.open.append(self.scratch, .empty);
        }
        return entry.value_ptr.*;
    }

    fn note(self: *Names, name: []const u8, chunk: usize) Error!void {
        const list = &self.chunks.items[try self.idOf(name)];
        if (list.items.len == 0 or list.items[list.items.len - 1] != chunk) try list.append(self.scratch, @intCast(chunk));
    }

    /// Whether a chunk from `first` to `last` mentions an internal name.
    fn isIn(self: *const Names, id: Id, first: u32, last: u32) bool {
        const list = self.chunks.items[id].items;
        const at = std.sort.lowerBound(u32, list, first, orderOf);
        return at < list.len and list[at] <= last;
    }

    /// Note that `chunk` uses a variable from outside.
    fn leaveOpen(self: *Names, id: Id, chunk: u32) Error!void {
        const list = &self.open.items[id];
        if (list.getLastOrNull() != chunk) try list.append(self.scratch, chunk);
    }
};

fn orderOf(wanted: u32, chunk: u32) std.math.Order {
    return std.math.order(wanted, chunk);
}

fn textOf(consts: []const ConstVal, i: usize) []const u8 {
    return consts[i].string;
}

/// Whether the instruction at `ip` and the next make the array of a rest parameter.
fn isRest(code: []const Instruction, ip: usize, consts: []const ConstVal) bool {
    return code[ip].op == .get_var and ip + 1 < code.len and code[ip + 1].op == .array_slice_from and
        std.mem.eql(u8, textOf(consts, code[ip].operand), bytecode.args_name);
}

/// The constant with the name of the variable that `inst` uses.
fn nameConst(inst: Instruction) ?u32 {
    return switch (inst.op) {
        .get_var, .set_var, .set_var_strict, .delete_var, .with_find, .with_get, .with_get_strict, .ref_find, .ref_set, .ref_set_strict, .with_typeof, .with_typeof_strict, .with_delete, .define_eval_func => inst.operand,
        .typeof_op => if (inst.operand > 0) inst.operand - 1 else null,
        else => null,
    };
}

pub fn isJump(op: OpCode) bool {
    return switch (op) {
        .jump, .jump_if_false, .jump_if_true, .jump_if_nullish, .jump_if_not_nullish, .jump_if_not_undef, .keys_next, .iter_next, .iter_async_check, .push_try, .push_finally => true,
        else => false,
    };
}

const Binding = struct {
    /// Where it is defined or declared first.
    since: u32,
    /// The same, but without the places that a condition can leave out.
    sure_since: u32 = none,
    slot: u32 = none,
    is_const: bool = false,
    must_stay: bool = false,
};

/// An environment, by the instruction that makes it.
const Scope = struct {
    parent: u32,
    ip: u32,
    names: std.ArrayListUnmanaged(Id) = .empty,
    /// Slots of the scopes around it.
    below: u32 = 0,
    count: u32 = 0,
    stays: bool,
};

/// Where a function inside is made.
const Closure = struct { chunk: u32, ip: u32 };

const Pass = struct {
    scratch: Allocator,
    input: Input,
    names: *Names,
    chunk: u32,
    scopes: std.ArrayListUnmanaged(Scope) = .empty,
    bindings: std.AutoHashMapUnmanaged([2]u32, Binding) = .empty,
    /// The scope before each instruction, or `none` where none was found.
    scope_at: []u32,
    /// The scope that an instruction makes.
    made_at: []u32,
    /// The variable that an instruction uses by its name, if it is one of these.
    uses: []?*Binding,
    /// In the order of the code, which is also that of their chunks.
    closures: std.ArrayListUnmanaged(Closure) = .empty,
    is_target: std.DynamicBitSetUnmanaged,
    /// The last instruction that jumps back to each, or 0.
    loop_ends: []u32,
    /// The loops around the instruction that `connect` is at, by their starts. One that is over
    /// can still stand below another.
    loops: std.ArrayListUnmanaged(u32) = .empty,
    todo: std.ArrayListUnmanaged(u32) = .empty,

    fn text(self: *const Pass, i: u32) []const u8 {
        return textOf(self.input.consts.items, i);
    }

    /// Note that `ip` is reached in `scope`. False when it was in another one.
    fn reach(self: *Pass, ip: u32, scope: u32) Error!bool {
        if (ip >= self.input.code.len) return false;
        if (self.scope_at[ip] == none) {
            self.scope_at[ip] = scope;
            try self.todo.append(self.scratch, ip);
            return true;
        }
        return self.scope_at[ip] == scope;
    }

    fn declare(self: *Pass, scope: u32, name: []const u8, ip: u32, is_const: bool, must_stay: bool) Error!void {
        const id = try self.names.idOf(name);
        const entry = try self.bindings.getOrPut(self.scratch, .{ scope, id });
        if (!entry.found_existing) {
            entry.value_ptr.* = .{ .since = ip };
            try self.scopes.items[scope].names.append(self.scratch, id);
        }
        const b = entry.value_ptr;
        b.since = @min(b.since, ip);
        if (std.sort.binarySearch(u32, self.input.late_functions, ip, orderOf) == null) b.sure_since = @min(b.sure_since, ip);
        if (is_const) b.is_const = true;
        if (must_stay) b.must_stay = true;
    }

    fn noteJump(self: *Pass, ip: u32, target: u32) void {
        self.is_target.set(target);
        if (target <= ip) self.loop_ends[target] = @max(self.loop_ends[target], ip);
    }

    /// Go on to `ip` in `loops`.
    fn enterLoops(self: *Pass, ip: u32) Error!void {
        while (self.loops.getLastOrNull()) |start| {
            if (self.loop_ends[start] > ip) break;
            _ = self.loops.pop();
        }
        if (self.loop_ends[ip] > ip) try self.loops.append(self.scratch, ip);
    }

    /// Whether the instruction that `connect` is at can run again in the same `scope`. A loop
    /// around the whole scope makes another one each time.
    fn runsAgain(self: *const Pass, scope: u32) bool {
        const start = self.loops.getLastOrNull() orelse return false;
        return self.scopes.items[scope].parent == none or start > self.scopes.items[scope].ip;
    }

    /// Find the scope of every instruction and what is declared in it. False when the code
    /// does something that this does not follow.
    fn walk(self: *Pass) Error!bool {
        try self.scopes.append(self.scratch, .{ .parent = none, .ip = 0, .stays = true });
        if (!try self.reach(0, 0)) return false;
        while (self.todo.pop()) |ip| {
            const inst = self.input.code[ip];
            var scope = self.scope_at[ip];
            const outermost_stays = scope == 0 and !self.input.is_plain;
            switch (inst.op) {
                .push_env => {
                    try self.scopes.append(self.scratch, .{ .parent = scope, .ip = ip, .stays = false });
                    scope = @intCast(self.scopes.items.len - 1);
                    self.made_at[ip] = scope;
                    if (inst.operand > 0) for (self.input.consts.items[inst.operand - 1].names) |name| try self.declare(scope, name, ip, false, false);
                },
                .pop_env => {
                    scope = self.scopes.items[scope].parent;
                    if (scope == none) return false;
                },
                .declare_lets => for (self.input.consts.items[inst.operand].names) |name| try self.declare(scope, name, ip, false, outermost_stays),
                .declare_var => {
                    if (scope != 0) return false;
                    try self.declare(scope, self.text(inst.operand), ip, false, outermost_stays);
                },
                .define_let, .define_const, .define_var => try self.declare(scope, self.text(inst.operand), ip, inst.op == .define_const, outermost_stays),
                // Nothing runs between making the function, two instructions before, and naming it.
                .define_fname => try self.declare(scope, self.text(inst.operand), ip - 2, true, false),
                .make_private => try self.declare(scope, self.text(inst.operand), ip, true, true),
                .call_eval, .push_params_env, .push_vars_env, .define_eval_func, .push_with_env => return false,
                .with_find, .with_get, .with_get_strict, .with_typeof, .with_typeof_strict, .with_delete => return false,
                .ref_find, .ref_set, .ref_set_strict => return false,
                .ret, .ret_derived, .throw_op => continue,
                .jump => {
                    self.noteJump(ip, inst.operand);
                    if (!try self.reach(inst.operand, scope)) return false;
                    continue;
                },
                else => {},
            }
            if (isJump(inst.op)) {
                if (inst.operand >= self.input.code.len) return false;
                self.noteJump(ip, inst.operand);
                if (!try self.reach(inst.operand, scope)) return false;
            }
            if (!try self.reach(ip + 1, scope)) return false;
        }
        return true;
    }

    /// The variable that a name means at `ip`, or null when it can be none of these. What only the
    /// search at run time can tell apart stays in environments, and so does what a function made
    /// there finds, as that can run later.
    fn resolve(self: *Pass, id: Id, ip: u32, by_closure: bool) ?*Binding {
        var is_searched = by_closure;
        var scope = self.scope_at[ip];
        while (scope != none) : (scope = self.scopes.items[scope].parent) {
            const b = self.bindings.getPtr(.{ scope, id }) orelse continue;
            const is_sure = b.sure_since <= ip;
            // A definition further on can have run in an earlier round of a loop.
            if (is_searched or (!is_sure and (b.since <= ip or self.runsAgain(scope)))) b.must_stay = true;
            if (is_sure) return b;
            // Up to there the name means a variable further out.
            is_searched = true;
        }
        return null;
    }

    /// Find what every name means, here and in the functions inside.
    fn connect(self: *Pass) Error!void {
        const consts = self.input.consts.items;
        for (self.input.code, 0..) |inst, i| {
            const ip: u32 = @intCast(i);
            try self.enterLoops(ip);
            if (self.scope_at[i] == none) continue;
            if (inst.op == .make_closure) try self.closures.append(self.scratch, .{ .chunk = consts[inst.operand].func_proto.chunk_index, .ip = ip });
            const id = try self.names.idOf(textOf(consts, nameConst(inst) orelse continue));
            self.uses[i] = self.resolve(id, ip, false);
            if (self.uses[i] == null) try self.names.leaveOpen(id, self.chunk);
        }
        for (self.scopes.items) |scope| for (scope.names.items) |id| try self.closeName(id);
    }

    /// Find what a name means that functions inside leave open.
    fn closeName(self: *Pass, id: Id) Error!void {
        const open = &self.names.open.items[id];
        const end = self.names.ends[self.chunk];
        var stays_open = false;
        while (open.getLastOrNull()) |user| {
            if (user > end) break;
            _ = open.pop();
            if (user == self.chunk or self.resolve(id, self.madeAt(user) orelse {
                stays_open = true;
                continue;
            }, true) == null) stays_open = true;
        }
        if (stays_open) try self.names.leaveOpen(id, self.chunk);
    }

    /// Where the function is made that `chunk` is, or is in. Null when no code gets there.
    fn madeAt(self: *const Pass, chunk: u32) ?u32 {
        const at = std.sort.upperBound(Closure, self.closures.items, chunk, struct {
            fn order(wanted: u32, closure: Closure) std.math.Order {
                return std.math.order(wanted, closure.chunk);
            }
        }.order);
        if (at == 0) return null;
        const closure = self.closures.items[at - 1];
        return if (chunk <= self.names.ends[closure.chunk]) closure.ip else null;
    }

    /// Give slots to the variables that can have one. Returns how many there are at most at a time.
    fn place(self: *Pass) u32 {
        var most: u32 = 0;
        // A scope comes after the one around it.
        for (self.scopes.items, 0..) |*scope, n| {
            if (scope.parent != none) scope.below = self.scopes.items[scope.parent].below + self.scopes.items[scope.parent].count;
            for (scope.names.items) |id| {
                const b = self.bindings.getPtr(.{ @intCast(n), id }).?;
                // The first names are those that a call defines itself.
                const is_internal = n == 0 and id < 5;
                // The parameters of a generator are bound before it runs.
                const is_early = !self.input.is_plain and scope.ip < self.input.body_ip;
                if (b.must_stay or is_internal or is_early or scope.below + scope.count >= max_slots) {
                    scope.stays = true;
                    continue;
                }
                b.slot = scope.below + scope.count;
                scope.count += 1;
            }
            most = @max(most, scope.below + scope.count);
        }
        return most;
    }
};

const Writer = struct {
    alloc: Allocator,
    code: std.ArrayListUnmanaged(Instruction) = .empty,

    fn put(self: *Writer, op: OpCode, operand: u32) Error!void {
        try self.code.append(self.alloc, .{ .op = op, .operand = operand });
    }
};

/// A small leaf whose only reads follow their definitions needs no scope
/// graph or capture analysis. Reject the whole shortcut on the first
/// unknown name, branch, mutation, closure or special binding.
pub fn straight(alloc: Allocator, input: Input) Error!?Output {
    if (!input.is_plain or input.code.len > 48) return null;
    var names: [8][]const u8 = undefined;
    var written: [49]Instruction = undefined;
    var count: usize = 0;
    const constants = input.consts.items;
    for (input.code, 0..) |inst, ip| {
        written[ip + 1] = switch (inst.op) {
            .define_var, .define_let, .define_const => def: {
                const name = textOf(constants, inst.operand);
                if (count == names.len or std.mem.eql(u8, name, "arguments") or name[0] == '%') return null;
                for (names[0..count]) |other| if (std.mem.eql(u8, name, other)) return null;
                names[count] = name;
                count += 1;
                break :def .{ .op = .init_local, .operand = @intCast(count - 1) };
            },
            .get_var => read: {
                const name = textOf(constants, inst.operand);
                for (names[0..count], 0..) |other, slot| {
                    if (std.mem.eql(u8, name, other)) break :read .{ .op = .get_local, .operand = @intCast(slot) };
                }
                return null;
            },
            .declare_lets => lets: {
                const declared = constants[inst.operand].names;
                if (declared.len > names.len - count) return null;
                break :lets .{ .op = .uninit_locals, .operand = @bitCast(bytecode.Slots{ .first = @intCast(count), .count = @intCast(declared.len) }) };
            },
            .get_arg, .push_const, .push_undef, .push_null, .push_true, .push_false, .add, .sub, .mul, .div, .mod, .neg, .pos, .bit_and, .bit_or, .bit_xor, .to_piece, .concat, .new_record, .ret => inst,
            else => return null,
        };
    }
    // A declaration can follow an early return. Check that even unreachable
    // declarations have exactly the slots we reserved.
    for (written[1..][0..input.code.len]) |inst| {
        if (inst.op != .uninit_locals) continue;
        const slots: bytecode.Slots = @bitCast(inst.operand);
        if (slots.first + slots.count > count) return null;
    }
    written[0] = .{ .op = .reserve_locals, .operand = @intCast(count) };
    const skip: usize = @intFromBool(count == 0);
    return .{
        .code = try alloc.dupe(Instruction, written[skip .. input.code.len + 1]),
        .body_ip = input.body_ip + 1 - skip,
        .needs = .{ .args = false, .this = false, .env = false },
    };
}

/// The code of `inputs[chunk]` with slots. `alloc` keeps what is part of the code.
pub fn rewrite(alloc: Allocator, scratch: Allocator, inputs: []const Input, chunk: u32, names: *Names) Error!Output {
    const input = inputs[chunk];
    const end = names.ends[chunk];
    var pass: Pass = .{
        .scratch = scratch,
        .input = input,
        .names = names,
        .chunk = chunk,
        .scope_at = try scratch.alloc(u32, input.code.len),
        .made_at = try scratch.alloc(u32, input.code.len),
        .uses = try scratch.alloc(?*Binding, input.code.len),
        .is_target = try .initEmpty(scratch, input.code.len + 1),
        .loop_ends = try scratch.alloc(u32, input.code.len),
    };
    @memset(pass.loop_ends, 0);
    @memset(pass.scope_at, none);
    @memset(pass.uses, null);
    if (names.isIn(names.ids.get(Names.any).?, chunk, end) or !try pass.walk()) {
        // Any of its names can mean something outside.
        for (input.code) |inst| if (nameConst(inst)) |c| try names.leaveOpen(try names.idOf(textOf(input.consts.items, c)), chunk);
        return .{ .code = try alloc.dupe(Instruction, input.code), .body_ip = input.body_ip, .needs = .{} };
    }
    try pass.connect();
    const count = pass.place();
    const written = try write(&pass, alloc, count);
    const args = names.isIn(names.ids.get(bytecode.args_name).?, chunk, end);
    const this = names.isIn(names.ids.get(bytecode.this_name).?, chunk, end);
    const outermost = &pass.scopes.items[0];
    const env = args or this or for (outermost.names.items) |id| {
        if (pass.bindings.get(.{ 0, id }).?.slot == none) break true;
    } else false;
    return .{ .code = written.code, .body_ip = written.body_ip, .needs = .{ .args = args, .this = this, .env = env } };
}

fn write(pass: *Pass, alloc: Allocator, count: u32) Error!struct { code: []Instruction, body_ip: usize } {
    const scratch = pass.scratch;
    const input = pass.input;
    var out: Writer = .{ .alloc = scratch };
    const new_ip = try scratch.alloc(u32, input.code.len + 1);
    const entry = if (input.is_plain) 0 else input.body_ip;
    var body_ip: usize = 0;
    var skip: usize = 0;
    for (input.code, 0..) |inst, i| {
        if (i == input.body_ip) body_ip = out.code.items.len;
        if (i == entry and count > 0) try out.put(.reserve_locals, count);
        new_ip[i] = @intCast(out.code.items.len);
        if (skip > 0) {
            skip -= 1;
            continue;
        }
        // Nothing gets there.
        if (pass.scope_at[i] == none) continue;
        const scope = pass.scope_at[i];
        switch (inst.op) {
            .push_env => {
                const made = pass.made_at[i];
                const names = if (inst.operand > 0) input.consts.items[inst.operand - 1].names else &.{};
                const kept = try declare(pass, alloc, &out, made, names);
                if (pass.scopes.items[made].stays) try out.put(.push_env, if (kept) |c| c + 1 else 0);
            },
            .pop_env => if (pass.scopes.items[scope].stays) try out.put(.pop_env, 0),
            .clone_env => if (pass.scopes.items[scope].stays) try out.put(.clone_env, 0),
            .declare_lets => if (try declare(pass, alloc, &out, scope, input.consts.items[inst.operand].names)) |c| try out.put(.declare_lets, c),
            .declare_var, .define_let, .define_const, .define_var, .define_fname => {
                const b = pass.bindings.get(.{ scope, pass.names.ids.get(pass.text(inst.operand)).? }).?;
                if (b.slot == none) {
                    try out.put(inst.op, inst.operand);
                } else if (inst.op != .declare_var) try out.put(.init_local, b.slot);
            },
            .get_var => if (slotOf(pass, i)) |b| {
                if (if (b.is_const) null else changeAt(pass, i)) |change| {
                    try out.put(change.op, b.slot);
                    skip = change.len - 1;
                } else try out.put(.get_local, b.slot);
            } else if (isRest(input.code, i, input.consts.items) and !pass.is_target.isSet(i + 1)) {
                try out.put(.rest_args, input.code[i + 1].operand);
                skip = 1;
            } else try out.put(.get_var, inst.operand),
            .set_var, .set_var_strict => if (slotOf(pass, i)) |b| {
                if (b.is_const) {
                    try out.put(.const_local, b.slot);
                } else if (i + 1 < input.code.len and input.code[i + 1].op == .pop and !pass.is_target.isSet(i + 1)) {
                    try out.put(.store_local, b.slot);
                    skip = 1;
                } else try out.put(.set_local, b.slot);
            } else try out.put(inst.op, inst.operand),
            .typeof_op => if (inst.operand == 0) {
                try out.put(.typeof_op, 0);
            } else if (slotOf(pass, i)) |b| {
                try out.put(.get_local, b.slot);
                try out.put(.typeof_op, 0);
            } else try out.put(.typeof_op, inst.operand),
            .delete_var => if (slotOf(pass, i)) |_| try out.put(.push_false, 0) else try out.put(.delete_var, inst.operand),
            else => try out.put(inst.op, inst.operand),
        }
    }
    new_ip[input.code.len] = @intCast(out.code.items.len);
    for (out.code.items) |*inst| {
        if (isJump(inst.op)) inst.operand = new_ip[inst.operand];
    }
    return .{ .code = try alloc.dupe(Instruction, out.code.items), .body_ip = body_ip };
}

/// Whether the instructions from `at` on, which gets a variable, add 1 to it or subtract 1 for
/// nobody who uses the result.
fn changeAt(pass: *const Pass, at: usize) ?struct { op: OpCode, len: usize } {
    for ([_][]const ?OpCode{ &.{ .get_var, .to_numeric, .dup, null, .set_var, .pop, .pop }, &.{ .get_var, null, .set_var, .pop } }) |shape| {
        if (at + shape.len > pass.input.code.len) continue;
        var op: OpCode = undefined;
        const fits = for (pass.input.code[at..][0..shape.len], shape, at..) |inst, wanted, i| {
            if (i > at and pass.is_target.isSet(i)) break false;
            const is_same = if (wanted) |want| switch (want) {
                .set_var => (inst.op == .set_var or inst.op == .set_var_strict) and inst.operand == pass.input.code[at].operand,
                else => inst.op == want,
            } else inst.op == .inc or inst.op == .dec;
            if (!is_same) break false;
            if (wanted == null) op = if (inst.op == .inc) .inc_local else .dec_local;
        } else true;
        if (fits) return .{ .op = op, .len = shape.len };
    }
    return null;
}

/// The variable that the instruction at `ip` uses, if it is in a slot.
fn slotOf(pass: *const Pass, ip: usize) ?Binding {
    const b = pass.uses[ip] orelse return null;
    return if (b.slot == none) null else b.*;
}

/// Make the slots among `names` unusable until they are defined. Returns a constant with the others.
fn declare(pass: *Pass, alloc: Allocator, out: *Writer, scope: u32, names: []const []const u8) Error!?u32 {
    var kept: std.ArrayListUnmanaged([]const u8) = .empty;
    var first: u32 = 0;
    var count: u32 = 0;
    for (names) |name| {
        const b = pass.bindings.get(.{ scope, pass.names.ids.get(name).? }).?;
        if (b.slot == none) {
            try kept.append(pass.scratch, name);
        } else if (count > 0 and b.slot == first + count) {
            count += 1;
        } else {
            if (count > 0) try out.put(.uninit_locals, @bitCast(bytecode.Slots{ .first = @intCast(first), .count = @intCast(count) }));
            first = b.slot;
            count = 1;
        }
    }
    if (count > 0) try out.put(.uninit_locals, @bitCast(bytecode.Slots{ .first = @intCast(first), .count = @intCast(count) }));
    if (kept.items.len == 0) return null;
    const consts = pass.input.consts;
    if (consts.items.len >= std.math.maxInt(u32)) return error.TooManyConstants;
    try consts.append(alloc, .{ .names = try alloc.dupe([]const u8, kept.items) });
    return @intCast(consts.items.len - 1);
}
