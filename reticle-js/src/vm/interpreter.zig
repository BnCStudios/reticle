const std = @import("std");
const bigint = @import("../bigint.zig");
const bigint_builtins = @import("../builtins/bigint.zig");
const bytecode = @import("../bytecode.zig");
const classes = @import("classes.zig");
const copy_props = @import("copy_props.zig");
const disposal = @import("disposal.zig");
const dynamic_import = @import("../modules/dynamic_import.zig");
const eval = @import("eval.zig");
const globals = @import("globals.zig");
const iteration = @import("iteration.zig");
const modules = @import("../modules.zig");
const muting = @import("muting.zig");
const objects = @import("objects.zig");
const script_calls = @import("script_calls.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");
const with_scope = @import("with_scope.zig");

const Error = vm_mod.Error;
const OwnProps = copy_props.OwnProps;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub const TryHandler = struct {
    is_finally: bool,
    catch_ip: u32,
    stack_height: usize,
    env: *value.Env,

    /// Take what the code under the handler left off the operand stack. Never makes the stack
    /// longer: what lies above its end is old and may be freed.
    pub fn cutStack(self: TryHandler, vm: *Vm) void {
        vm.stack.items.len = @min(vm.stack.items.len, self.stack_height);
    }
};

pub fn declareLets(self: *Vm, env: *value.Env, names: []const []const u8) Error!void {
    try self.chargeSearch(names.len *| (env.bindings.items.len + names.len / 2), 0);
    for (names) |name| {
        try env.declareUninit(self.heap.alloc(), name);
        self.noteScope(env, name);
    }
}

pub inline fn push(self: *Vm, val: Value) Error!void {
    if (self.stack.items.len >= self.stack.capacity) return error.StackOverflow;
    self.stack.appendAssumeCapacity(val);
}

pub fn pop(self: *Vm) Error!Value {
    if (self.stack.items.len == 0) return error.StackUnderflow;
    return self.stack.pop().?;
}

pub fn peek(self: *const Vm) Error!Value {
    if (self.stack.items.len == 0) return error.StackUnderflow;
    return self.stack.items[self.stack.items.len - 1];
}

/// The handler for `thrown`, taking those inside it off the stack.
pub fn takeHandler(self: *Vm, try_stack: *std.ArrayListUnmanaged(TryHandler)) ?TryHandler {
    while (try_stack.pop()) |handler| {
        if (handler.is_finally) return handler;
        if (self.isReturning()) continue;
        muting.forget(self);
        return handler;
    }
    return null;
}

pub fn handlerFor(self: *Vm, err: Error, try_stack: *std.ArrayListUnmanaged(TryHandler)) ?TryHandler {
    return if (err == error.JsException) self.takeHandler(try_stack) else null;
}

pub fn isReturning(self: *const Vm) bool {
    const thrown = self.thrown orelse return false;
    return thrown == .symbol and thrown.symbol == self.return_marker;
}

pub fn runChunk(
    self: *Vm,
    chunk_idx: u32,
    start_env: *value.Env,
    this_val: Value,
    current_fn: ?*value.JsFunction,
    args: ?[]const Value,
) Error!Value {
    var env = start_env;
    return try self.runCode(chunk_idx, self.chunks.items[chunk_idx].code.len, &env, this_val, current_fn, args);
}

/// Run a chunk from its start until it returns or reaches `end`. `env` is left
/// as it is there. The caller has entered the realm of the chunk, and `args` stay as
/// they are.
pub fn runCode(
    self: *Vm,
    chunk_idx: u32,
    end: usize,
    env: **value.Env,
    this_val: Value,
    current_fn: ?*value.JsFunction,
    args: ?[]const Value,
) Error!Value {
    var first: script_calls.Call = .{
        .frame = .{ .outer = null, .env = env, .handlers = undefined, .this_val = this_val, .function = current_fn, .chunk_index = chunk_idx, .base = self.stack.items.len, .args = args },
        .chunk = self.chunks.items[chunk_idx],
        .end = end,
        .env = env,
    };
    first.frame.handlers = &first.handlers;
    defer first.handlers.deinit(self.backing);
    return try script_calls.run(self, &first);
}

inline fn localsOf(self: *Vm) []Value {
    return self.stack.items[self.frames.?.base..];
}

pub inline fn isUninit(self: *const Vm, val: Value) bool {
    return val == .symbol and val.symbol == self.uninit_marker;
}

/// What the function that runs was called with. One that can be suspended has it in its environment.
fn argsOf(self: *Vm, env: *value.Env) []const Value {
    return self.frames.?.args orelse env.find(bytecode.args_name).?.val.array.items.items;
}

/// Every loop goes back somewhere, and gets a safe point there.
inline fn jump(self: *Vm, ip: *usize, target: u32) void {
    const is_back = target < ip.*;
    ip.* = target;
    if (is_back) self.safePoint();
}

/// Run one instruction. What the native stack or the operand stack has no room for ends with
/// an exception, as everything that script can do something about.
pub inline fn execInstruction(
    self: *Vm,
    chunk: *const bytecode.Chunk,
    inst: bytecode.Instruction,
    ip: *usize,
    env: **value.Env,
    this_val: Value,
    current_fn: ?*value.JsFunction,
    try_stack: *std.ArrayListUnmanaged(TryHandler),
) Error!?Value {
    return execute(self, chunk, .{ .op = inst.op.first(), .near = inst.near, .operand = inst.operand }, ip, env, this_val, current_fn, try_stack) catch |raw| failureOf(self, raw);
}

noinline fn failureOf(self: *Vm, raw: Error) Error {
    const err = self.heap.reasonFor(raw);
    return if (err == error.StackOverflow) self.throwTooDeep() else err;
}

fn execute(
    self: *Vm,
    chunk: *const bytecode.Chunk,
    inst: bytecode.Instruction,
    ip: *usize,
    env: **value.Env,
    this_val: Value,
    current_fn: ?*value.JsFunction,
    try_stack: *std.ArrayListUnmanaged(TryHandler),
) Error!?Value {
    switch (inst.op) {
        .push_const => {
            switch (chunk.consts[inst.operand]) {
                .number => |n| try self.push(.{ .number = n }),
                .bigint => |raw| {
                    try self.chargeBigInt(bigint.parseCost(raw.len, self.heap.limits.max_bigint_limbs));
                    try self.heap.countObj();
                    const bi = bigint.parseLiteral(self.heap.alloc(), self.backing, raw, self.heap.limits.max_bigint_limbs) catch |e| {
                        return bigint_builtins.mapBigIntError(self, e);
                    };
                    try self.push(.{ .bigint = bi });
                },
                .made_string => |constant| try self.push(.{ .string = constant.made }),
                .string => |text| {
                    const made = try self.heap.newName(text);
                    chunk.consts[inst.operand] = .{ .made_string = .{ .text = text, .made = made } };
                    try self.push(.{ .string = made });
                },
                .regex, .template, .names, .record => return self.throwJsError("TypeError", "Unexpected constant"),
                .func_proto => return self.throwJsError("TypeError", "Unexpected func_proto constant"),
            }
        },
        .push_undef => try self.push(.undefined),
        .push_null => try self.push(.null_val),
        .push_true => try self.push(.{ .bool_val = true }),
        .push_false => try self.push(.{ .bool_val = false }),
        .push_this => try self.push(this_val),
        .get_this => {
            const this = if (try self.findVar(env.*, bytecode.this_name)) |b| b.val else .undefined;
            if (this == .undefined) return self.throwJsError("ReferenceError", "Must call super constructor before accessing 'this'");
            try self.push(this);
        },
        .pop => _ = try self.pop(),
        .pick => try self.push(self.stack.items[self.stack.items.len - 1 - inst.operand]),
        .tuck3 => {
            const c = try self.pop();
            const b = try self.pop();
            const a = try self.pop();
            for ([_]Value{ c, a, b, c }) |v| try self.push(v);
        },
        .dup => try self.push(try self.peek()),
        .swap => {
            const a = try self.pop();
            const b = try self.pop();
            try self.push(a);
            try self.push(b);
        },
        .dup2 => {
            const b = try self.pop();
            const a = try self.pop();
            try self.push(a);
            try self.push(b);
            try self.push(a);
            try self.push(b);
        },
        .nip2 => {
            const c = try self.pop();
            _ = try self.pop();
            _ = try self.pop();
            try self.push(c);
        },
        .push_env => {
            env.* = try self.heap.newEnv(env.*);
            if (inst.operand > 0) try self.declareLets(env.*, chunk.consts[inst.operand - 1].names);
        },
        .pop_env => {
            if (env.*.parent) |p| env.* = p;
        },
        .declare_lets => {
            try self.declareLets(env.*, chunk.consts[inst.operand].names);
        },
        .push_params_env => {
            const inner = try self.heap.newEnv(env.*);
            inner.is_params = true;
            if (env.*.findOwn("arguments")) |b| {
                try inner.defineKept(self.heap.alloc(), b.name, b.val, false);
                env.*.remove(b.name);
            }
            env.* = inner;
        },
        .push_vars_env => {
            const names = chunk.consts[inst.operand].names;
            const params = env.*;
            const inner = try self.heap.newEnv(params);
            inner.is_var_scope = true;
            try self.chargeSearch(names.len *| (params.bindings.items.len + names.len / 2), 0);
            for (names) |name| {
                try inner.defineKept(self.heap.alloc(), name, if (params.findOwn(name)) |b| b.val else .undefined, false);
                self.noteScope(inner, name);
            }
            env.* = inner;
        },
        .declare_script => {
            const names = chunk.consts[inst.operand..][0..3];
            const functions = names[1].names;
            const funcs: []const Value = if (functions.len > 0) (try self.peek()).array.items.items else &.{};
            try globals.declareScript(self, names[0].names, functions, funcs, names[2].names);
            if (functions.len > 0) _ = try self.pop();
        },
        .define_eval_func => {
            try eval.defineFunction(self, env.*, chunk.textAt(inst.operand), try self.pop());
        },
        .clone_env => {
            try self.chargeBytes(env.*.bindings.items.len * @sizeOf(value.Binding));
            const copy = try self.heap.newEnv(env.*.parent);
            try copy.bindings.appendSlice(self.heap.alloc(), env.*.bindings.items);
            env.* = copy;
        },
        .declare_var => {
            const name = chunk.textAt(inst.operand);
            try self.chargeSearch(2 * env.*.bindings.items.len, name.len);
            if (env.*.findOwn(name) == null) try env.*.defineKept(self.heap.alloc(), name, .undefined, false);
            self.noteScope(env.*, name);
        },
        .define_fname => {
            const name = chunk.textAt(inst.operand);
            try env.*.defineKept(self.heap.alloc(), name, try self.pop(), true);
            env.*.findOwn(name).?.is_silent = true;
        },
        .define_let, .define_const, .define_var => {
            const name = chunk.textAt(inst.operand);
            const val = try self.pop();
            try self.chargeSearch(env.*.bindings.items.len, name.len);
            if (inst.op == .define_var) {
                try env.*.defineKept(self.heap.alloc(), name, val, false);
            } else {
                try env.*.defineLexical(self.heap.alloc(), name, val, inst.op == .define_const);
            }
            self.noteScope(env.*, name);
        },
        .get_var => {
            const name = chunk.textAt(inst.operand);
            if (try self.findVar(env.*, name)) |b| {
                if (b.is_uninit) return self.throwUninit();
                try self.push(b.val);
            } else {
                try self.push(try globals.get(self, name) orelse return self.throwNamedError("ReferenceError", "{s} is not defined", name));
            }
        },
        .delete_var => {
            const name = chunk.textAt(inst.operand);
            try self.chargeVarSearch(env.*, name);
            var scope: ?*value.Env = env.*;
            const is_gone = while (scope) |s| : (scope = s.parent) {
                const b = s.findOwn(name) orelse continue;
                const deletable = b.is_deletable;
                if (deletable) s.remove(name);
                break deletable;
            } else try globals.delete(self, name);
            try self.push(.{ .bool_val = is_gone });
        },
        .import_call => {
            const options = try self.pop();
            const specifier = try self.pop();
            try self.push(try dynamic_import.start(self, chunk.module, specifier, options, inst.operand == 1));
        },
        .import_meta => try self.push(try modules.importMeta(self, chunk.module.?)),
        .set_var, .set_var_strict => {
            const name = chunk.textAt(inst.operand);
            const val = try self.peek();
            try self.chargeVarSearch(env.*, name);
            try with_scope.setVar(self, env.*, name, val, inst.op == .set_var_strict);
        },
        .push_with_env => {
            const object = try self.pop();
            if (object.isNullish()) return self.throwJsError("TypeError", "Cannot use null or undefined in 'with'");
            const scope = try self.heap.newEnv(env.*);
            scope.with_object = try self.toObject(object);
            env.* = scope;
        },
        .with_find => try self.push(try with_scope.find(self, env.*, chunk.textAt(inst.operand)) orelse .undefined),
        .with_get, .with_get_strict => {
            const name = chunk.textAt(inst.operand);
            const object = try self.pop();
            try self.push(try with_scope.get(self, env.*, object, name, inst.op == .with_get_strict));
        },
        .ref_find => try self.push(try with_scope.reference(self, env.*, chunk.textAt(inst.operand))),
        .ref_set, .ref_set_strict => {
            const val = try self.pop();
            const ref = try self.pop();
            try with_scope.set(self, env.*, ref, chunk.textAt(inst.operand), val, inst.op == .ref_set_strict);
            try self.push(val);
        },
        .with_typeof, .with_typeof_strict => {
            const object = try self.pop();
            if (object == .undefined) {
                return try self.execInstruction(chunk, .{ .op = .typeof_op, .operand = inst.operand + 1 }, ip, env, this_val, current_fn, try_stack);
            }
            const val = try with_scope.get(self, env.*, object, chunk.textAt(inst.operand), inst.op == .with_typeof_strict);
            try self.push(.{ .string = try self.heap.newString(val.typeOf()) });
        },
        .with_delete => {
            const object = try self.pop();
            if (object == .undefined) {
                return try self.execInstruction(chunk, .{ .op = .delete_var, .operand = inst.operand }, ip, env, this_val, current_fn, try_stack);
            }
            const key = Value{ .string = try self.heap.newString(chunk.textAt(inst.operand)) };
            try self.push(.{ .bool_val = try self.deleteProperty(object, key) });
        },
        .make_array => {
            const arr = try self.heap.newArray();
            if (inst.operand > 0) try arr.items.ensureTotalCapacityPrecise(self.heap.alloc(), inst.operand);
            try self.push(.{ .array = arr });
        },
        .array_hole => {
            const arr = (try self.peek()).array;
            try arr.grow(self.heap.alloc(), arr.items.items.len + 1);
        },
        .array_push => {
            const val = try self.pop();
            const arr_val = try self.peek();
            try arr_val.array.items.append(self.heap.alloc(), val);
        },
        .array_spread => {
            const iter_val = try self.pop();
            const arr_val = try self.peek();
            const collected = try self.collectIterable(iter_val);
            for (collected.items.items) |it| {
                try arr_val.array.items.append(self.heap.alloc(), it);
            }
        },
        .array_slice_from => {
            const src = try self.pop();
            const out = try self.heap.newArray();
            if (src == .array) {
                const start: usize = inst.operand;
                if (start < src.array.items.items.len) {
                    try self.chargeElements(src.array.items.items.len - start);
                    for (src.array.items.items[start..]) |it| {
                        try out.items.append(self.heap.alloc(), it);
                    }
                }
            }
            try self.push(.{ .array = out });
        },
        .make_object => {
            const obj = try self.heap.newObject(self.realm.object_proto);
            if (inst.operand > 0) try obj.props.ensureTotalCapacityPrecise(self.heap.alloc(), inst.operand);
            try self.push(.{ .object = obj });
        },
        .new_record => {
            const obj = try objects.newRecord(self, &chunk.consts[inst.operand].record);
            try self.push(.{ .object = obj });
        },
        .make_regex => {
            const literal = &chunk.consts[inst.operand].regex;
            const made = literal.made orelse try self.newRegExp(literal.pattern, literal.flags);
            literal.made = made;
            try self.push(.{ .regexp = try self.copyRegExp(made) });
        },
        .object_set => {
            const val = try self.pop();
            const key = try self.pop();
            const obj = (try self.peek()).object;
            const flags: bytecode.SetFlags = @bitCast(inst.operand);
            if (flags.names and val == .function and val.function.name.len == 0) try classes.setFunctionName(self, val, key, "");
            if (flags.is_method) val.function.home = obj;
            if (key != .string or !try objects.addMember(self, obj, key.string.bytes, val)) try self.defineData(.{ .object = obj }, key, val);
        },
        .object_accessor => {
            const fn_val = try self.pop();
            const key = try self.pop();
            const obj = (try self.peek()).object;
            try classes.defineMember(self, obj, key, fn_val, if (inst.operand == 0) .getter else .setter, true);
        },
        .object_proto => {
            const proto = try self.pop();
            const obj = (try self.peek()).object;
            if (proto == .null_val) obj.proto = null;
            if (try objects.ensureProps(self, proto)) |p| obj.proto = p;
        },
        .to_prop_key => {
            const key = try self.toPrimitive(try self.pop(), .string);
            try self.push(if (key == .symbol) key else .{ .string = try self.valueToString(key) });
        },
        .object_spread => {
            const src = try self.pop();
            const dst = try self.peek();
            if (src == .object) {
                try self.copyOwnProps(dst.object, src.object);
            } else {
                const wrapped = if (src == .string) try self.toObject(src) else src;
                if (wrapped.isObjectLike()) try self.copyOther(dst.object, wrapped, &.{});
            }
        },
        .require_object => {
            const v = try self.peek();
            if (v.isNullish()) {
                return self.throwJsError("TypeError", "Cannot destructure property of null or undefined");
            }
        },
        .object_rest => {
            const excl_val = try self.pop();
            const src = try self.pop();
            if (src.isNullish()) {
                return self.throwJsError("TypeError", "Cannot destructure property of null or undefined");
            }
            const out = try self.heap.newObject(self.realm.object_proto);
            const excl_items: []const Value = if (excl_val == .array) excl_val.array.items.items else &.{};
            if (src == .object) {
                var props = try OwnProps.init(self, src.object);
                defer props.deinit();
                next_prop: while (try props.next()) |p| {
                    try self.chargeSearch(excl_items.len, p.key.len);
                    for (excl_items) |ek| {
                        if (p.sym) |sym| {
                            if (ek == .symbol and ek.symbol.id == sym.id) continue :next_prop;
                        } else if (ek != .symbol) {
                            const ks = try self.valueToString(ek);
                            if (std.mem.eql(u8, ks.bytes, p.key)) continue :next_prop;
                        }
                    }
                    const v = try props.read(p);
                    if (p.sym) |sym| {
                        try self.chargeSearch(out.symbol_props.items.len, 0);
                        try out.setSymbol(self.heap.alloc(), sym, v);
                    } else {
                        try self.storeProp(out, p.key, v);
                    }
                }
            } else if (src.isObjectLike() or src == .string) {
                try self.copyOther(out, try self.toObject(src), excl_items);
            }
            try self.push(.{ .object = out });
        },
        .get_prop => {
            const key = try self.pop();
            const obj = try self.pop();
            const found = try self.getProperty(obj, key);
            if (inst.operand == bytecode.for_call and !found.isCallable()) self.missing.note(self.stack.items.len, key);
            try self.push(found);
        },
        .ref_key => {
            const key = try self.peek();
            const obj = self.stack.items[self.stack.items.len - 2];
            if (obj.isNullish()) return self.throwJsError("TypeError", "Cannot read properties of null or undefined");
            const converted = try self.propertyKey(key);
            _ = try self.pop();
            try self.push(converted);
        },
        .get_super_prop => {
            const key = try self.pop();
            const this = try self.pop();
            try self.push(try classes.superProperty(self, current_fn, this, key));
        },
        .super_base => self.stack.items[self.stack.items.len - 2] = classes.superBase(current_fn),
        .get_super_ref => {
            const this = try self.pop();
            const key = try self.pop();
            const base = try self.pop();
            if (base == .null_val) return self.throwJsError("TypeError", "Cannot read properties of null");
            try self.push(try self.getPropertyWithReceiver(base, key, this));
        },
        .set_super_ref => {
            const this = try self.pop();
            const val = try self.pop();
            const key = try self.pop();
            const base = try self.pop();
            if (base == .null_val) return self.throwJsError("TypeError", "Cannot set properties of null");
            if (!try self.setPropertyChecked(base, key, val, this) and inst.operand == 1) {
                return self.throwJsError("TypeError", "Cannot assign to a read-only property");
            }
            try self.push(val);
        },
        .set_prop => {
            const val = try self.pop();
            const key = try self.pop();
            const obj = try self.pop();
            if (!try self.setPropertyChecked(obj, key, val, obj) and inst.operand == 1) {
                return self.throwJsError("TypeError", "Cannot assign to a read-only property");
            }
            try self.push(val);
        },
        .delete_super => return self.throwJsError("ReferenceError", "Cannot delete a property of 'super'"),
        .delete_prop => {
            const key_val = try self.pop();
            const obj = try self.pop();
            const deleted = try self.deleteProperty(obj, key_val);
            if (!deleted and inst.operand == 1) return self.throwJsError("TypeError", "Cannot delete property");
            try self.push(.{ .bool_val = deleted });
        },
        .make_closure => {
            const fp = chunk.consts[inst.operand].func_proto;
            const has_proto = fp.is_generator or !(fp.is_arrow or fp.is_async or fp.is_method);
            const parent = if (!fp.is_generator) self.realm.object_proto else if (fp.is_async) self.realm.async_generator_proto else self.realm.generator_proto;
            const proto = if (has_proto) try self.heap.newObject(parent) else null;
            const links_back = has_proto and !fp.is_generator;
            if (links_back) try proto.?.props.ensureTotalCapacityPrecise(self.heap.alloc(), 1);
            const func = try self.heap.newFunction(.{
                .name = fp.name,
                .chunk_index = fp.chunk_index,
                .param_count = fp.param_count,
                .is_arrow = fp.is_arrow,
                .is_async = fp.is_async,
                .is_generator = fp.is_generator,
                .is_method = fp.is_method,
                .is_class = fp.is_class,
                .is_derived = fp.is_derived,
                .is_strict = fp.is_strict,
                .uses_arguments = fp.uses_arguments,
                .uses_new_target = fp.uses_new_target,
                .uses_this = fp.uses_this,
                .env = env.*,
                .prototype = proto,
            });
            if (fp.is_arrow) if (current_fn) |cf| {
                func.home = cf.home;
                func.class_fn = if (cf.is_class) cf else cf.class_fn;
            };
            if (links_back) proto.?.props.appendAssumeCapacity(.{ .key = "constructor", .val = .{ .function = func }, .enumerable = false });
            try self.push(.{ .function = func });
        },
        .make_class => {
            const ctor = try self.pop();
            ctor.function.home = ctor.function.prototype.?;
            if (inst.operand == 1) try classes.setSuperclass(self, ctor, try self.pop());
            try self.push(ctor);
        },
        .set_home => {
            const fn_val = try self.pop();
            fn_val.function.home = try classes.homeOf(self, try self.peek(), inst.operand == 1);
            try self.push(fn_val);
        },
        .set_fields_init => {
            const init_fn = (try self.pop()).function;
            const ctor = (try self.peek()).function;
            init_fn.home = ctor.prototype.?;
            (try ctor.ensureClass(self.heap.alloc())).fields_init = init_fn;
        },
        .run_static_init => {
            const init_fn = try self.pop();
            const ctor = try self.peek();
            init_fn.function.home = try classes.homeOf(self, ctor, true);
            _ = try self.callVisible(init_fn, ctor, &.{});
        },
        .make_private => {
            const name = chunk.textAt(inst.operand);
            const sym = try self.heap.newSymbol(name);
            sym.is_private = true;
            // Its environment is new, and the compiler emits each name once.
            try env.*.bindings.append(self.heap.alloc(), .{ .name = name, .val = .{ .symbol = sym }, .is_const = true });
            self.noteScope(env.*, name);
        },
        .define_field => {
            const val = try self.pop();
            const key = try self.pop();
            const obj = try self.pop();
            const flags: bytecode.SetFlags = @bitCast(inst.operand);
            if (flags.names) try classes.setFunctionName(self, val, key, "");
            try self.defineData(obj, key, val);
        },
        .add_private => {
            const val = try self.pop();
            const name = try self.pop();
            try classes.addPrivate(self, try self.pop(), name.symbol, val, @fromBackingInt(@intCast(inst.operand)));
        },
        .get_template => {
            const constant = &chunk.consts[inst.operand];
            if (self.template_cache.get(constant)) |arr| {
                try self.push(.{ .array = arr });
            } else {
                const strings = try self.heap.newArray();
                const raws = try self.heap.newArray();
                for (constant.template.cooked, constant.template.raw) |cooked, raw| {
                    try strings.items.append(self.heap.alloc(), if (cooked) |text| .{ .string = try self.heap.newString(text) } else .undefined);
                    try raws.items.append(self.heap.alloc(), .{ .string = try self.heap.newString(raw) });
                }
                const raw_key = Value{ .string = try self.heap.newString("raw") };
                _ = try objects.defineOwnProperty(self, .{ .array = strings }, raw_key, .constant(.{ .array = raws }));
                for ([_]*value.JsArray{ strings, raws }) |arr| {
                    arr.frozen = true;
                    arr.sealed = true;
                    arr.extensible = false;
                    if (arr.props) |pr| pr.freeze();
                }
                try self.template_cache.put(self.backing, constant, strings);
                try self.push(.{ .array = strings });
            }
        },
        .set_method, .set_static_method, .set_getter, .set_setter, .set_static_getter, .set_static_setter => {
            const fn_val = try self.pop();
            try classes.defineClassMember(self, try self.peek(), .{ .string = try self.heap.newString(chunk.textAt(inst.operand)) }, fn_val, switch (inst.op) {
                .set_method, .set_static_method => .method,
                .set_getter, .set_static_getter => .getter,
                else => .setter,
            }, inst.op == .set_static_method or inst.op == .set_static_getter or inst.op == .set_static_setter);
        },
        .set_computed_method, .set_computed_static_method, .set_computed_getter, .set_computed_setter, .set_computed_static_getter, .set_computed_static_setter => {
            const fn_val = try self.pop();
            const key_val = try self.pop();
            try classes.defineClassMember(self, try self.peek(), key_val, fn_val, switch (inst.op) {
                .set_computed_method, .set_computed_static_method => .method,
                .set_computed_getter, .set_computed_static_getter => .getter,
                else => .setter,
            }, inst.op == .set_computed_static_method or inst.op == .set_computed_static_getter or inst.op == .set_computed_static_setter);
        },
        .await_op => {
            // Handled directly in stepAsyncFrame; outside async functions, await is invalid.
            return self.throwJsError("SyntaxError", "await is only valid in async functions");
        },
        .yield_op, .yield_star_op => {
            return self.throwJsError("SyntaxError", "yield is only valid in generator functions");
        },
        .get_arg => {
            const args = argsOf(self, env.*);
            try self.push(if (inst.operand < args.len) args[inst.operand] else .undefined);
        },
        .rest_args => {
            const args = argsOf(self, env.*);
            const rest = args[@min(inst.operand, args.len)..];
            const out = try self.heap.newArray();
            try self.chargeElements(rest.len);
            try out.items.appendSlice(self.heap.alloc(), rest);
            try self.push(.{ .array = out });
        },
        .reserve_locals => {
            if (inst.operand > self.stack.capacity - self.stack.items.len) return error.StackOverflow;
            self.stack.appendNTimesAssumeCapacity(.undefined, inst.operand);
        },
        .uninit_locals => {
            const slots: bytecode.Slots = @bitCast(inst.operand);
            @memset(localsOf(self)[slots.first..][0..slots.count], .{ .symbol = self.uninit_marker });
        },
        .get_local => {
            const val = localsOf(self)[inst.operand];
            if (self.isUninit(val)) return self.throwUninit();
            try self.push(val);
        },
        .set_local, .store_local => {
            const val = try self.peek();
            const to = &localsOf(self)[inst.operand];
            if (self.isUninit(to.*)) return self.throwUninit();
            to.* = val;
            if (inst.op == .store_local) _ = try self.pop();
        },
        .inc_local, .dec_local => {
            const before = localsOf(self)[inst.operand];
            if (self.isUninit(before)) return self.throwUninit();
            const n = try self.toNumeric(before);
            localsOf(self)[inst.operand] = if (n == .bigint)
                try self.bigIntUnary(if (inst.op == .inc_local) .inc else .dec, n.bigint)
            else
                .{ .number = n.toNumber() + @as(f64, if (inst.op == .inc_local) 1 else -1) };
        },
        .init_local => localsOf(self)[inst.operand] = try self.pop(),
        // `execInstruction` has put the first of their parts in their place.
        .local_const, .local_local, .local_named, .named, .method_named => unreachable,
        .const_add, .const_sub, .const_mul, .const_div, .const_mod => unreachable,
        .const_bit_and, .const_bit_or, .const_bit_xor, .const_shl, .const_shr, .const_ushr => unreachable,
        .const_lt, .const_lte, .const_gt, .const_gte, .const_strict_eq, .const_strict_neq => unreachable,
        .const_local => {
            if (self.isUninit(localsOf(self)[inst.operand])) return self.throwUninit();
            return self.throwJsError("TypeError", "Assignment to constant variable");
        },
        .call, .call_new => {
            const argc: usize = inst.operand;
            if (self.stack.items.len < argc + 1) return error.StackUnderflow;
            const at = self.stack.items.len - argc - 1;
            const callee = self.stack.items[at];
            const args = self.stack.items[at + 1 ..];
            const res = if (inst.op == .call_new) try self.constructVisible(callee, args, callee) else try self.callVisible(callee, .undefined, args);
            self.stack.items.len = at;
            try self.push(res);
        },
        .call_eval => {
            const site: bytecode.EvalSite = @bitCast(inst.operand);
            const argc: usize = if (site.has_spread) 1 else site.arg_count;
            if (self.stack.items.len < argc + 1 + @intFromBool(site.in_with)) return error.StackUnderflow;
            const args_start = self.stack.items.len - argc;
            const slice = if (site.has_spread) self.stack.items[args_start].array.items.items else self.stack.items[args_start..];
            try self.chargeBytes(slice.len * @sizeOf(Value));
            const args = try self.backing.dupe(Value, slice);
            defer self.backing.free(args);
            self.stack.items.len = args_start;
            const callee = try self.pop();
            const receiver: Value = if (site.in_with) try self.pop() else .undefined;
            const res = if (eval.isEval(self, callee))
                try eval.direct(self, if (args.len > 0) args[0] else .undefined, site, env.*, this_val, current_fn)
            else
                try self.callVisible(callee, receiver, args);
            try self.push(res);
        },
        .call_method => {
            const argc: usize = inst.operand;
            if (self.stack.items.len < argc + 2) return error.StackUnderflow;
            const at = self.stack.items.len - argc - 1;
            const callee = self.stack.items[at];
            if (!callee.isCallable() and self.missing.slot == at) {
                return self.throwNamedError("TypeError", "{s} is not a function", self.missing.buf[0..self.missing.len]);
            }
            const res = try self.callVisible(callee, self.stack.items[at - 1], self.stack.items[at + 1 ..]);
            self.stack.items.len = at - 1;
            try self.push(res);
        },
        .call_spread => {
            const args_arr = try self.pop();
            const callee = try self.pop();
            const receiver = try self.pop();
            const slice = if (args_arr == .array) args_arr.array.items.items else &[_]Value{};
            try self.chargeBytes(slice.len * @sizeOf(Value));
            const args = try self.backing.dupe(Value, slice);
            defer self.backing.free(args);
            const res = if (inst.operand == 1)
                try self.constructVisible(callee, args, callee)
            else
                try self.callVisible(callee, receiver, args);
            try self.push(res);
        },
        .super_ctor => try self.push(try classes.superConstructor(self, current_fn)),
        .call_super => {
            const argc: usize = inst.operand;
            if (self.stack.items.len < argc + 1) return error.StackUnderflow;
            const args_start = self.stack.items.len - argc;
            const args = try self.backing.dupe(Value, self.stack.items[args_start..]);
            defer self.backing.free(args);
            self.stack.items.len = args_start;
            const res = try classes.callSuper(self, current_fn, env.*, try self.pop(), args);
            try self.push(res);
        },
        .call_super_spread => {
            const args_arr = try self.pop();
            const slice = if (args_arr == .array) args_arr.array.items.items else &[_]Value{};
            try self.chargeBytes(slice.len * @sizeOf(Value));
            const args = try self.backing.dupe(Value, slice);
            defer self.backing.free(args);
            const res = try classes.callSuper(self, current_fn, env.*, try self.pop(), args);
            try self.push(res);
        },
        .ret => {
            return try self.pop();
        },
        .ret_derived => {
            const res = try self.pop();
            if (res.isObjectLike()) return res;
            // The function is over, so its own `catch` does not see these.
            try_stack.clearRetainingCapacity();
            if (res != .undefined) return self.throwJsError("TypeError", "Derived constructors may only return an object or undefined");
            const this = if (try self.findVar(env.*, bytecode.this_name)) |b| b.val else .undefined;
            if (this == .undefined) return self.throwJsError("ReferenceError", "Must call super constructor before returning");
            return this;
        },
        .add => {
            const b_val = try self.pop();
            const a = try self.toPrimitive(try self.pop(), .default);
            const b = try self.toPrimitive(b_val, .default);
            if (a == .string or b == .string) {
                const sa = try self.valueToString(a);
                const sb = try self.valueToString(b);
                try self.push(.{ .string = try self.concat(sa, sb) });
            } else {
                try self.push(try self.arithmetic(.add, a, b));
            }
        },
        .sub, .mul, .div, .mod, .pow, .bit_and, .bit_or, .bit_xor, .shl, .shr, .ushr => {
            const b = try self.pop();
            const a = try self.pop();
            try self.push(try self.arithmetic(inst.op, a, b));
        },
        .neg => {
            const a = try self.toNumeric(try self.pop());
            if (a == .bigint) {
                try self.push(try self.bigIntUnary(.neg, a.bigint));
            } else {
                try self.push(.{ .number = -a.toNumber() });
            }
        },
        .pos => {
            try self.push(.{ .number = try self.toNumber(try self.pop()) });
        },
        .to_numeric => {
            try self.push(try self.toNumeric(try self.pop()));
        },
        .inc => {
            const a = try self.toNumeric(try self.pop());
            if (a == .bigint) {
                try self.push(try self.bigIntUnary(.inc, a.bigint));
            } else {
                try self.push(.{ .number = a.toNumber() + 1.0 });
            }
        },
        .dec => {
            const a = try self.toNumeric(try self.pop());
            if (a == .bigint) {
                try self.push(try self.bigIntUnary(.dec, a.bigint));
            } else {
                try self.push(.{ .number = a.toNumber() - 1.0 });
            }
        },
        .bit_not => {
            const a = try self.toNumeric(try self.pop());
            if (a == .bigint) {
                try self.push(try self.bigIntUnary(.bit_not, a.bigint));
            } else {
                try self.push(.{ .number = @floatFromInt(~a.toInt32()) });
            }
        },
        .log_not => {
            const a = try self.pop();
            try self.push(.{ .bool_val = !a.isTruthy() });
        },
        .typeof_op => {
            if (inst.operand > 0) {
                const name = chunk.textAt(inst.operand - 1);
                const b = try self.findVar(env.*, name);
                if (b != null and b.?.is_uninit) return self.throwUninit();
                const v = if (b) |found| found.val else try globals.get(self, name) orelse .undefined;
                try self.push(.{ .string = try self.heap.newString(v.typeOf()) });
            } else {
                const a = try self.pop();
                try self.push(.{ .string = try self.heap.newString(a.typeOf()) });
            }
        },
        .eq => {
            const b = try self.pop();
            const a = try self.pop();
            try self.push(.{ .bool_val = try self.looseEqualsCharged(a, b) });
        },
        .neq => {
            const b = try self.pop();
            const a = try self.pop();
            try self.push(.{ .bool_val = !(try self.looseEqualsCharged(a, b)) });
        },
        .strict_eq => {
            const b = try self.pop();
            const a = try self.pop();
            try self.push(.{ .bool_val = try self.strictEqualsCharged(a, b) });
        },
        .strict_neq => {
            const b = try self.pop();
            const a = try self.pop();
            try self.push(.{ .bool_val = !(try self.strictEqualsCharged(a, b)) });
        },
        .lt, .lte, .gt, .gte => {
            const b = try self.pop();
            const a = try self.pop();
            try self.push(.{ .bool_val = try self.compareRelational(inst.op, a, b) });
        },
        .in_op => {
            const obj = try self.pop();
            const key_val = try self.pop();
            if (!obj.isObjectLike()) {
                return self.throwJsError("TypeError", "Cannot use 'in' operator to search for property in non-object");
            }
            const found = try self.hasProperty(obj, key_val);
            try self.push(.{ .bool_val = found });
        },
        .instanceof_op => {
            const ctor = try self.pop();
            const obj = try self.pop();
            try self.push(.{ .bool_val = try self.instanceOf(obj, ctor) });
        },
        .to_piece => {
            const val = try self.peek();
            const kind: bytecode.PieceKind = @fromBackingInt(@intCast(inst.operand));
            const piece: Value = if (!val.isObjectLike()) val else switch (kind) {
                .operand_of_add => try self.toPrimitive(val, .default),
                .template => .{ .string = try self.valueToString(val) },
            };
            // Only of this the conversion to text fails.
            if (piece == .symbol) _ = try self.valueToString(piece);
            self.stack.items[self.stack.items.len - 1] = piece;
        },
        .concat => {
            const at = self.stack.items.len - inst.operand;
            const joined = try self.joinPieces(self.stack.items[at..]);
            self.stack.items.len = at;
            try self.push(.{ .string = joined });
        },
        .set_completion => self.completion = try self.pop(),
        .clear_completion => self.completion = .undefined,
        .get_completion => try self.push(self.completion),
        .jump => {
            jump(self, ip, inst.operand);
        },
        .jump_if_false => {
            const v = try self.pop();
            if (!v.isTruthy()) jump(self, ip, inst.operand);
        },
        .jump_if_true => {
            const v = try self.pop();
            if (v.isTruthy()) jump(self, ip, inst.operand);
        },
        .jump_if_nullish => {
            const v = try self.pop();
            if (v.isNullish()) ip.* = inst.operand;
        },
        .jump_if_not_nullish => {
            const v = try self.pop();
            if (!v.isNullish()) ip.* = inst.operand;
        },
        .jump_if_not_undef => {
            const v = try self.pop();
            if (v != .undefined) ip.* = inst.operand;
        },
        .iter_open => try self.openIterator(),
        .iter_step => {
            try self.push(try self.stepIterator(self.stack.items.len - 1 - inst.operand) orelse .undefined);
        },
        .iter_rest => {
            const slot = self.stack.items.len - 1 - inst.operand;
            const out = try self.heap.newArray();
            try self.push(.{ .array = out });
            while (try self.stepIterator(slot)) |val| {
                if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
                self.instruction_count += 1;
                try self.appendTo(out, val);
            }
        },
        .iter_close => {
            try self.closeIterator(self.stack.items.len - 1);
            self.stack.items.len -= 2;
        },
        .iter_close_at => try self.closeIterator(self.stack.items.len - 1 - inst.operand),
        .iter_abort => {
            const exception = try self.pop();
            const is_return = exception == .symbol and exception.symbol == self.return_marker;
            self.closeIterator(self.stack.items.len - 1) catch |err| {
                // The first exception wins over one from closing.
                if (err != error.JsException or is_return) return err;
                self.thrown = null;
            };
            self.stack.items.len -= 2;
            try self.push(exception);
        },
        .iter_keys => {
            const obj = try self.pop();
            const arr = try self.heap.newArray();
            try arr.items.append(self.heap.alloc(), obj);
            try objects.inheritedKeys(self, obj, arr);
            try self.push(.{ .array = arr });
            try self.push(.{ .number = 1 });
        },
        .iter_next => {
            if (try self.stepIterator(self.stack.items.len - 1)) |val| {
                try self.push(val);
            } else {
                ip.* = inst.operand;
            }
        },
        .keys_next => {
            if (try iteration.nextKey(self, self.stack.items.len - 1)) |key| {
                try self.push(key);
            } else {
                ip.* = inst.operand;
            }
        },
        .iter_async_init => {
            const iter = try self.getAsyncIterator(try self.pop());
            const next_fn = try self.getNamed(iter, "next");
            try self.push(iter);
            try self.push(next_fn);
        },
        .iter_async_next => {
            const slot = self.stack.items.len - 1;
            const next_fn = self.stack.items[slot];
            // It is not closed when it fails.
            self.stack.items[slot] = .undefined;
            try self.push(next_fn);
            try self.push(try self.callVisible(next_fn, self.stack.items[slot - 1], &.{}));
        },
        .iter_async_check => {
            const step = try self.pop();
            if (!step.isObjectLike()) return self.throwJsError("TypeError", "Iterator result is not an object");
            const is_done = (try self.getNamed(step, "done")).isTruthy();
            const val = if (is_done) .undefined else try self.getNamed(step, "value");
            const next_fn = try self.pop();
            if (is_done) {
                ip.* = inst.operand;
            } else {
                self.stack.items[self.stack.items.len - 1] = next_fn;
                try self.push(val);
            }
        },
        .iter_async_close => {
            const slot = self.stack.items.len - 1 - inst.operand;
            const iter = self.stack.items[slot - 1];
            const is_open = self.stack.items[slot] != .undefined;
            self.stack.items[slot] = .undefined;
            const return_fn = if (is_open) try self.getNamed(iter, "return") else .undefined;
            const is_called = !return_fn.isNullish();
            try self.push(if (is_called) try self.callVisible(return_fn, iter, &.{}) else .undefined);
            try self.push(.{ .bool_val = is_called });
        },
        .iter_async_closed => {
            if (!(try self.peek()).isObjectLike()) return self.throwJsError("TypeError", "Iterator result is not an object");
        },
        .iter_first_error => {
            const from_closing = try self.pop();
            const first = try self.pop();
            // A generator that is made to return has not failed yet.
            const is_return = first == .symbol and first.symbol == self.return_marker;
            try self.push(if (is_return) from_closing else first);
        },
        .push_try, .push_finally => {
            try try_stack.append(self.backing, .{
                .is_finally = inst.op == .push_finally,
                .catch_ip = inst.operand,
                .stack_height = self.stack.items.len,
                .env = env.*,
            });
        },
        .pop_try => {
            if (try_stack.items.len > 0) _ = try_stack.pop();
        },
        .throw_op => {
            const val = try self.pop();
            self.thrown = val;
            return error.JsException;
        },
        .dispose_start => try self.push(try disposal.openScope(self)),
        .dispose_add => {
            const resources = disposal.Scope.of(try self.pop()).?;
            try resources.add(self, try self.peek(), if (inst.operand == 1) .async else .sync);
        },
        .dispose_next => {
            const to_await = try disposal.Scope.of(try self.pop()).?.next(self);
            try self.push(to_await orelse .undefined);
            try self.push(.{ .bool_val = to_await != null });
        },
        .dispose_fail => {
            const resources = disposal.Scope.of(try self.pop()).?;
            try resources.fail(self, try self.pop());
        },
        .dispose_end => try disposal.Scope.of(try self.pop()).?.finish(self),
        .get_caught => {
            const exc = self.thrown orelse .undefined;
            self.thrown = null;
            try self.push(exc);
        },
    }
    return null;
}
