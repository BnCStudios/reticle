const std = @import("std");
const bigint = @import("../bigint.zig");
const bytecode = @import("../bytecode.zig");
const convert = @import("convert.zig");
const internal = @import("../value/internal.zig");
const lazy = @import("../builtins/lazy.zig");
const objects = @import("objects.zig");
const regexp = @import("../regexp.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const OpCode = bytecode.OpCode;
const Value = value.Value;
const Vm = vm_mod.Vm;

// All of this is measured. An instruction of a budget stands for about 100 ns of a released
// program on a usual computer, whatever uses it up, so that a budget is a limit of time as well.
// Script is counted in smaller parts: what `vm/fast.zig` does in one step is one of them.
pub const parts_per_instruction = 48;
/// What a call of a native function there takes besides, in parts, as those do next to nothing.
pub const quick_call_cost = 5;
/// What each property of `new_record` and each piece of `concat` takes besides, in parts.
pub const record_member_parts = 6;
pub const piece_parts = 12;
pub const elements_per_instruction = 16;
const element_cost = @divExact(parts_per_instruction, elements_per_instruction);
/// How much of the fastest loops costs as much as an element.
const bytes_per_element = 32;
const scanned_per_element = 16;
/// How many keys, or pieces of a long key, are compared for the price of an element.
pub const compared_per_element = 2;
pub const key_piece = 64;
/// A search that looks at less than this costs no more than an instruction does.
pub const free_comparisons = 64;
/// What turning an element into text costs, in elements.
pub const text_cost = 32;
/// What listing or copying a property costs, in elements.
pub const property_cost = 16;
/// What a step of matching a regular expression costs, in elements.
const regexp_step_cost = 2;
/// What getting ready for one match and what is found takes, in steps.
const regexp_start_steps = 4;
/// What a range of a class or an instruction of its program costs, in elements.
const regexp_part_cost = 4;
/// What calling a native function costs, in elements.
pub const native_call_cost = 8;
/// What `new` of a native function costs, in elements: that makes an object.
pub const native_new_cost = 24;
/// What finding out that an object is alive costs in a collection, in elements.
const live_object_cost = 12;

/// How many instructions there are between two questions to `Limits.stop`.
pub const look_interval = 1 << 14;
/// How many steps of one match.
const look_steps = look_interval * elements_per_instruction / regexp_step_cost;

/// Asks whether the task has to end now, and uses up its instructions if so.
pub noinline fn lookAtStop(self: *Vm) void {
    const stop = self.limits.stop orelse {
        self.next_look = std.math.maxInt(usize);
        return;
    };
    self.next_look = self.instruction_count +| look_interval;
    // Work that has begun is not left halfway.
    if (self.raised_by > 0 or !stop.is_due(stop.ctx)) return;
    if (self.instruction_count < self.limits.max_instructions) self.was_stopped = true;
    self.instruction_count = @max(self.instruction_count, self.limits.max_instructions +| 1);
}

/// Charge size-dependent BigInt work against the instruction budget. Call
/// before doing the work, so an over-budget operation never runs.
pub fn chargeBigInt(self: *Vm, units: usize) Error!void {
    if (units > self.limits.max_instructions -| self.instruction_count) {
        self.instruction_count = @max(self.instruction_count, self.limits.max_instructions);
        return error.InstructionLimitExceeded;
    }
    self.instruction_count += units;
}

/// Count what a native loop did against the instruction budget. An element
/// costs far less than an instruction. A loop that calls no script and is
/// bounded by itself can leave the check to what runs next.
pub fn noteElements(self: *Vm, count: usize) void {
    self.noteParts(count *| element_cost);
}

/// Count `parts` of an instruction.
pub inline fn noteParts(self: *Vm, parts: usize) void {
    const total = self.parts_debt +| parts;
    self.instruction_count +|= total / parts_per_instruction;
    self.parts_debt = total % parts_per_instruction;
}

/// Test-only interpreter selection. A numeric reference program can supply
/// its own per-op prices without changing production billing.
pub const Testing = if (@import("builtin").is_test) struct {
    pub threadlocal var generic = false;
    pub threadlocal var scalar = false;
    pub threadlocal var price: ?*const fn (*const Vm, OpCode) ?usize = null;
} else struct {};

/// Count an instruction that `interpreter.execInstruction` is about to run, without the calls,
/// searches and copies in it, which are charged where they happen.
pub inline fn noteOp(self: *Vm, op: OpCode) void {
    if (@import("builtin").is_test) {
        if (Testing.price) |price| if (price(self, op)) |parts| return self.noteParts(parts);
    }
    self.noteParts(costOf(op.first()));
}

inline fn costOf(op: OpCode) usize {
    return switch (op) {
        // These make objects or text.
        .make_object, .new_record, .make_array, .make_closure, .make_regex, .make_class, .push_env, .clone_env => 48,
        .add, .to_piece, .typeof_op, .instanceof_op, .call_new, .call_spread, .object_set, .object_spread => 32,
        // These look further than one object, or leave the loop for a while.
        .get_prop, .set_prop, .in_op, .iter_open, .iter_next, .iter_keys, .throw_op => 20,
        else => 12,
    };
}

/// Count a collection for the script that made it necessary. With much alive, a loop
/// that makes little garbage spends nearly all of its time here.
pub fn noteCollection(self: *Vm, live_objects: usize) void {
    // Tests collect all the time.
    if (!self.heap.limits.stress) self.noteElements(live_objects *| live_object_cost);
}

/// Charge a plain copy or fill of memory, which runs no script on the way.
pub fn chargeBytes(self: *Vm, count: usize) Error!void {
    try self.chargeElements(count / bytes_per_element);
}

/// Charge a search or another tight loop over `count` elements.
pub fn chargeScan(self: *Vm, count: usize) Error!void {
    try self.chargeElements(count / scanned_per_element);
}

/// Charge the conversion of `count` bytes of text to a number, or work like it.
pub fn chargeText(self: *Vm, count: usize) Error!void {
    try self.chargeElements(count / 4);
}

/// Charge the comparison of a key of `key_len` bytes with `count` others.
pub inline fn chargeSearch(self: *Vm, count: usize, key_len: usize) Error!void {
    try self.chargeCompared(count *| (1 + key_len / key_piece));
}

/// Charge what a search of an object counted.
pub inline fn chargeCompared(self: *Vm, compared: usize) Error!void {
    if (compared >= free_comparisons) try self.chargeElements(compared / compared_per_element);
}

/// Charge the comparison of `val` with `count` other values.
pub fn chargeValueSearch(self: *Vm, count: usize, val: Value) Error!void {
    try self.chargeSearch(count, comparedBytes(val));
}

/// How many bytes comparing `val` with another value can take.
pub fn comparedBytes(val: Value) usize {
    return switch (val) {
        .string => |s| s.bytes.len,
        .bigint => |b| b.limbs.len * @sizeOf(u64),
        else => 0,
    };
}

// Searches of an object that are charged for the keys they look at.

inline fn isUnmade(found: *const ?value.Property) bool {
    if (found.*) |*p| if (p.lazy != null) {
        @branchHint(.unlikely);
        return true;
    };
    return false;
}

pub inline fn find(self: *Vm, obj: *const value.JsObject, key: []const u8) Error!?value.Property {
    var compared: usize = 0;
    const found = obj.search(key, &compared);
    try self.chargeCompared(compared);
    if (isUnmade(&found)) return try lazy.fillProperty(self, obj, key, found.?.lazy.?);
    return found orelse try findNamed(self, obj, key);
}

/// Among the `Names` of an object and of those that it inherits from.
fn findNamed(self: *Vm, obj: *const value.JsObject, key: []const u8) Error!?value.Property {
    var cur: ?*const value.JsObject = obj;
    while (cur) |o| : (cur = o.proto) if (internal.namesOf(o)) |names| {
        @branchHint(.unlikely);
        if (try names.get(self, o, key)) |found| return found;
    };
    return null;
}

pub inline fn findOwn(self: *Vm, obj: *const value.JsObject, key: []const u8) Error!?value.Property {
    var compared: usize = 0;
    const found = obj.searchOwn(key, &compared);
    try self.chargeCompared(compared);
    if (isUnmade(&found)) return try lazy.fillProperty(self, obj, key, found.?.lazy.?);
    return found;
}

/// `findOwn` for a key that was at `index` when it was listed.
pub fn findOwnNear(self: *Vm, obj: *const value.JsObject, index: usize, key: []const u8) Error!?value.Property {
    var compared: usize = 0;
    const found = obj.searchOwnNear(index, key, &compared);
    try self.chargeCompared(compared);
    if (isUnmade(&found)) return try lazy.fillProperty(self, obj, key, found.?.lazy.?);
    if (found == null) if (internal.namesOf(obj)) |names| return try names.get(self, obj, key);
    return found;
}

pub fn findSymbol(self: *Vm, obj: *const value.JsObject, sym: *const value.JsSymbol) Error!?value.SymbolProperty {
    var compared: usize = 0;
    const found = obj.searchSymbol(sym, &compared);
    try self.chargeCompared(compared);
    return found;
}

pub fn findOwnSymbol(self: *Vm, obj: *const value.JsObject, sym: *const value.JsSymbol) Error!?value.SymbolProperty {
    var compared: usize = 0;
    const found = obj.searchOwnSymbol(sym, &compared);
    try self.chargeCompared(compared);
    return found;
}

pub inline fn findVar(self: *Vm, env: *value.Env, name: []const u8) Error!?*value.Binding {
    try self.chargeVarSearch(env, name);
    return env.find(name);
}

/// Charge a search for a variable. Nearly every instruction makes one, so
/// they are only counted once a scope or a name is long.
pub inline fn chargeVarSearch(self: *Vm, env: *const value.Env, name: []const u8) Error!void {
    if (self.has_long_scope) {
        @branchHint(.unlikely);
        try chargeLongScope(self, env, name);
    }
}

noinline fn chargeLongScope(self: *Vm, env: *const value.Env, name: []const u8) Error!void {
    try self.chargeSearch(env.searchLength(name), name.len);
}

/// To be called when `env` has got the new name `name`.
pub fn noteScope(self: *Vm, env: *const value.Env, name: []const u8) void {
    const long: usize = if (env == self.realm.global_env) 512 else 32;
    if (env.bindings.items.len > long or name.len > key_piece) self.has_long_scope = true;
}

/// Set a property of an object that native code fills.
pub fn storeProp(self: *Vm, obj: *value.JsObject, key: []const u8, val: Value) Error!void {
    try self.chargeElements(property_cost);
    try self.chargeSearch(obj.props.items.len, key.len);
    try obj.set(self.heap.alloc(), key, val);
}

/// `Heap.newRegExp`, charged for the size of the pattern and of its code.
pub fn newRegExp(self: *Vm, pattern: []const u8, flags: []const u8) Error!*value.JsRegExp {
    try self.chargeElements(4 * @as(usize, @min(pattern.len, regexp.MAX_PATTERN_BYTES)));
    const re = self.heap.newRegExp(pattern, flags) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.HeapLimitExceeded => return error.HeapLimitExceeded,
        error.StringLimitExceeded => return error.StringLimitExceeded,
        else => {
            if (err == error.PatternTooComplex) try self.chargeElements(regexp_part_cost * regexp.MAX_RANGES);
            return self.throwJsError("SyntaxError", "Invalid regular expression");
        },
    };
    try self.chargeElements(regexp_part_cost *| re.compiled.cost());
    try addLastIndex(self, re);
    return re;
}

/// A new regular expression like `re`, which does not compile it again.
pub fn copyRegExp(self: *Vm, re: *const value.JsRegExp) Error!*value.JsRegExp {
    const copy = try self.heap.copyRegExp(re);
    try addLastIndex(self, copy);
    return copy;
}

/// Being the first property of its own, and there forever, it is always at the start.
fn addLastIndex(self: *Vm, re: *value.JsRegExp) Error!void {
    const props = (try objects.ensureProps(self, .{ .regexp = re })).?;
    try props.append(self.heap.alloc(), .{ .key = "lastIndex", .val = .{ .number = 0 }, .enumerable = false, .configurable = false });
}

/// The first match from `from` on, or only one that starts there, charged for the
/// steps it takes. What it needs to go back has to fit in the heap, but is not kept.
/// The caller frees the match with `vm.backing`.
pub fn execRegExp(self: *Vm, re: *const value.JsRegExp, input: value.string.Units, from: usize, only_here: bool) Error!?regexp.Match {
    const affordable = (self.limits.max_instructions -| self.instruction_count) *| (elements_per_instruction / regexp_step_cost);
    const heap_bytes = self.limits.heap.max_heap_bytes -| self.heap.cells.held_bytes -| self.heap.cells.temporary_bytes;
    var limits: regexp.ExecLimits = .{ .max_steps = affordable };
    if (self.limits.stop) |stop| limits.pause = .{ .ctx = stop.ctx, .is_due = stop.is_due, .steps = look_steps };
    const heap_is_short = heap_bytes < limits.max_backtrack_bytes;
    if (heap_is_short) limits.max_backtrack_bytes = heap_bytes;
    var steps: usize = 0;
    const result = regexp.execCounted(self.backing, re.compiled, input, from, only_here, limits, &steps);
    self.chargeElements((steps +| regexp_start_steps) *| regexp_step_cost) catch |err| {
        if (result catch null) |found| found.deinit(self.backing);
        return err;
    };
    return result catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.RegExpBudgetExceeded => {
            if (steps < affordable) self.was_stopped = true;
            self.instruction_count = @max(self.instruction_count, self.limits.max_instructions +| 1);
            return error.InstructionLimitExceeded;
        },
        error.RegExpMemoryExceeded => if (heap_is_short) error.HeapLimitExceeded else self.throwJsError("RangeError", "Maximum call stack size exceeded"),
    };
}

pub fn chargeElements(self: *Vm, count: usize) Error!void {
    if (count == 0) return;
    self.noteElements(count);
    if (self.instruction_count >= self.next_look) {
        @branchHint(.unlikely);
        self.lookAtStop();
    }
    if (self.instruction_count > self.limits.max_instructions) return error.InstructionLimitExceeded;
}

/// Begin native work whose steps together move the elements of an object. None
/// may be lost when the budget runs out, as script can go on using the object
/// once it is renewed. So the budget is raised by `cost` until `finish`; the
/// instruction after that stops. Accessors and traps that the work calls do not
/// get what it is raised by: when they use up the budget, the work stops
/// halfway, as when they throw.
pub fn begin(self: *Vm, cost: usize) Error!void {
    std.debug.assert(self.raised_by == 0);
    const budget = self.limits.max_instructions;
    if (self.instruction_count > budget) return error.InstructionLimitExceeded;
    self.limits.max_instructions +|= cost;
    self.raised_by = self.limits.max_instructions - budget;
}

pub fn finish(self: *Vm) void {
    self.limits.max_instructions -= self.raised_by;
    self.raised_by = 0;
}

/// `callValue` from work that has begun.
pub noinline fn callWithin(self: *Vm, callee: Value, this_val: Value, args: []const Value) Error!Value {
    const raised_by = self.raised_by;
    self.finish();
    defer {
        // A host function can have changed the budget.
        const budget = self.limits.max_instructions;
        self.limits.max_instructions +|= raised_by;
        self.raised_by = self.limits.max_instructions - budget;
    }
    return try self.callValue(callee, this_val, args);
}

pub fn chargeBigIntFormat(self: *Vm, val: Value) Error!void {
    const bi = convert.bigIntData(val) orelse return;
    try self.chargeBigInt(bigint.toStringCost(bi, 10));
}
