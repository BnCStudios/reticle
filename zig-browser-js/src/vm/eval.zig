//! Code from strings: `eval`, and the functions that `Function` and its relatives make.

const std = @import("std");
const ast = @import("../ast.zig");
const bytecode = @import("../bytecode.zig");
const compiler = @import("../compiler.zig");
const instances = @import("instances.zig");
const parser = @import("../parser.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Env = value.Env;
const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// The embedder's decision about code from strings. Without one there is none.
pub const Policy = struct {
    ctx: ?*anyopaque = null,
    /// Is asked before `source` is parsed. Script gets an EvalError if it says no.
    allows: *const fn (ctx: ?*anyopaque, kind: Kind, source: []const u8) anyerror!bool,

    pub const Kind = enum { eval, function };

    /// For embedders that run only code they trust.
    pub const always = Policy{ .allows = allowAll };

    fn allowAll(_: ?*anyopaque, _: Kind, _: []const u8) anyerror!bool {
        return true;
    }
};

/// What starting the parser and the compiler costs, in instructions.
const compile_cost = 64;
const bytes_per_instruction = 2;
const compiled_per_instruction = 4;

fn chargeInstructions(vm: *Vm, count: usize) Error!void {
    vm.instruction_count +|= count;
    if (vm.instruction_count > vm.limits.max_instructions) return error.InstructionLimitExceeded;
}

fn begin(vm: *Vm, kind: Policy.Kind, source: []const u8) Error!void {
    const allowed = if (vm.code_policy) |policy|
        policy.allows(policy.ctx, kind, source) catch |err| return vm.mapNativeError(err)
    else
        false;
    if (!allowed) return vm.throwJsError("EvalError", "Code generation from strings is not allowed");
    try chargeInstructions(vm, compile_cost + source.len / bytes_per_instruction);
}

fn throwRejected(vm: *Vm, err: (parser.Error || compiler.Error)) Error {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.InvalidSyntax, error.CompileError => vm.throwJsError("SyntaxError", "Invalid or unexpected code"),
        else => throwTooLarge(vm),
    };
}

fn throwTooLarge(vm: *Vm) Error {
    return vm.throwJsError("RangeError", "The code is too large or too deeply nested");
}

/// Add compiled code to what the VM can run. Returns its first chunk. The VM owns `unit` unless this fails.
pub fn load(vm: *Vm, unit: *bytecode.CompiledUnit) Error!u32 {
    const base: u32 = @intCast(vm.chunks.items.len);
    try vm.chunks.ensureUnusedCapacity(vm.backing, unit.chunks.len);
    try vm.units.append(vm.backing, unit.*);
    for (unit.chunks) |*chunk| {
        for (chunk.consts) |*c| if (c.* == .func_proto) {
            c.func_proto.chunk_index += base;
        };
        vm.chunks.appendAssumeCapacity(chunk.*);
    }
    return base;
}

/// Compiles on the heap's account, as the code can stay as long as the page.
fn compileCharged(vm: *Vm, prog: *const ast.Program, kind: compiler.Kind) Error!bytecode.CompiledUnit {
    var unit = compiler.compileAs(vm.heap.meter.allocator(), prog, kind) catch |err| return throwRejected(vm, err);
    errdefer unit.deinit();
    var size: usize = 0;
    for (unit.chunks) |chunk| size += chunk.code.len;
    try chargeInstructions(vm, size / compiled_per_instruction);
    for (unit.chunks) |_| try vm.heap.countObj();
    return unit;
}

/// Whether nothing can refer to `chunks` after they have run: a function would,
/// and so do the cached strings of a template and the text of a pattern.
fn isTemporary(chunks: []const bytecode.Chunk) bool {
    if (chunks.len != 1) return false;
    return for (chunks[0].code) |inst| switch (inst.op) {
        .make_closure, .call_eval, .get_template, .make_regex => break false,
        else => {},
    } else true;
}

/// Free the code of `unit_index`, the newest that is still running.
fn unload(vm: *Vm, unit_index: usize, base: u32) void {
    if (base + 1 == vm.chunks.items.len) {
        vm.chunks.items.len = base;
    } else {
        vm.chunks.items[base] = .{ .code = &.{}, .consts = &.{} };
    }
    var unit = vm.units.swapRemove(unit_index);
    unit.deinit();
}

const Caller = struct {
    env: *Env,
    this_val: Value = .undefined,
    current_fn: ?*value.JsFunction = null,
    is_derived: bool = false,
    in_with: bool = false,
};

fn evaluate(vm: *Vm, code: Value, context: parser.Context, caller: Caller) Error!Value {
    if (code != .string) return code;
    const source = code.string.bytes;
    try begin(vm, .eval, source);
    if (vm.call_depth >= vm.limits.max_call_depth) return error.CallDepthExceeded;
    vm.call_depth += 1;
    defer vm.call_depth -= 1;

    var prog = parser.parseIn(vm.backing, source, vm.limits.parser, context) catch |err| return throwRejected(vm, err);
    defer prog.deinit();
    for (prog.private_uses) |name| {
        const variable = try std.mem.concat(prog.arena.allocator(), u8, &.{ "#", name });
        if (try vm.findVar(caller.env, variable) == null) return vm.throwJsError("SyntaxError", "The private name is not declared here");
    }
    var unit = try compileCharged(vm, &prog, .{ .eval = .{ .is_derived = caller.is_derived, .in_with = caller.in_with } });
    var unit_owned = false;
    errdefer if (!unit_owned) unit.deinit();
    if (!prog.is_strict) try declareVars(vm, &prog, caller.env);
    const env = try vm.heap.newEnv(caller.env);
    env.is_var_scope = prog.is_strict;

    const is_temporary = isTemporary(unit.chunks);
    const unit_index = vm.units.items.len;
    const base = try load(vm, &unit);
    unit_owned = true;
    defer if (is_temporary) unload(vm, unit_index, base);

    // The value of the script around this one waits on the stack.
    try vm.push(vm.completion);
    vm.completion = .undefined;
    defer vm.completion = vm.stack.pop().?;
    return try vm.runChunk(base, env, caller.this_val, caller.current_fn);
}

/// `eval(code)` where it is called by that name.
pub fn direct(
    vm: *Vm,
    code: Value,
    site: bytecode.EvalSite,
    env: *Env,
    this_val: Value,
    current_fn: ?*value.JsFunction,
) Error!Value {
    return try evaluate(vm, code, .{
        .is_strict = site.is_strict,
        .new_target = site.new_target,
        .super_property = site.super_property,
        .super_call = site.super_call,
        .no_arguments = site.no_arguments,
        .lists_private_names = true,
    }, .{ .env = env, .this_val = this_val, .current_fn = current_fn, .is_derived = site.is_derived, .in_with = site.in_with });
}

/// The function `eval`, called in any other way: the code is a script of its own.
pub fn indirect(vm_opaque: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm: *Vm = @ptrCast(@alignCast(vm_opaque));
    return try evaluate(vm, if (args.len > 0) args[0] else .undefined, .{}, .{ .env = vm.global_env });
}

pub fn isEval(vm: *const Vm, callee: Value) bool {
    return callee == .native_fn and callee.native_fn == vm.eval_fn;
}

/// ECMA-262 `EvalDeclarationInstantiation` for code that is not strict: declare
/// its variables in the function around `caller_env`, or globally.
fn declareVars(vm: *Vm, prog: *const ast.Program, caller_env: *Env) Error!void {
    const names = prog.var_names;
    if (names.len == 0) return;
    const scope = caller_env.varScope();
    var cur = caller_env;
    while (true) : (cur = cur.parent.?) {
        try vm.chargeElements(1);
        try vm.chargeSearch(names.len *| cur.bindings.items.len, 0);
        for (names) |name| {
            const b = cur.findOwn(name) orelse continue;
            if (b.is_lexical or cur.is_params) return vm.throwJsError("SyntaxError", "A variable of this name has already been declared");
        }
        if (cur == scope) break;
    }
    if (scope == vm.global_env) for (prog.stmts) |st| {
        if (st.* != .func_decl) continue;
        if (scope.findOwn(st.func_decl.name)) |b| {
            if (b.is_const) return vm.throwJsError("TypeError", "The global property cannot be replaced by a function");
        }
    };
    try vm.chargeSearch(names.len *| (2 * (scope.bindings.items.len + names.len / 2)), 0);
    for (names) |name| {
        if (scope.findOwn(name) != null) continue;
        // The name has to outlive the code.
        try scope.defineDeletable(vm.heap.alloc(), name, .undefined);
        vm.noteScope(scope, name);
    }
}

/// Give a function that evaluated code declares to its variable.
pub fn defineFunction(vm: *Vm, env: *Env, name: []const u8, func: Value) Error!void {
    const scope = env.varScope();
    try vm.chargeSearch(scope.bindings.items.len, name.len);
    if (scope.findOwn(name)) |b| {
        b.val = func;
        // It takes the place of a built-in that was not made.
        b.lazy = null;
        b.is_uninit = false;
    } else {
        try scope.defineDeletable(vm.heap.alloc(), name, func);
        vm.noteScope(scope, name);
    }
}

/// ECMA-262 `CreateDynamicFunction`: the last argument is the body, the others are parameters.
/// `proto` is the prototype that functions of this kind have.
pub fn makeFunction(
    vm: *Vm,
    comptime is_async: bool,
    comptime is_generator: bool,
    comptime proto: instances.Intrinsic,
    args: []const Value,
) Error!Value {
    const new_target = instances.takeNewTarget(vm);
    // Strings of the heap, which stay as they are while others are converted.
    const texts = try vm.backing.alloc([]const u8, args.len);
    defer vm.backing.free(texts);
    var size: usize = 0;
    for (args, texts) |arg, *text| {
        text.* = (try vm.valueToString(arg)).bytes;
        size +|= text.len + 1;
    }
    if (size > vm.limits.parser.lexer.max_input_bytes) return throwTooLarge(vm);
    const body = if (texts.len > 0) texts[texts.len - 1] else "";
    const params = try std.mem.join(vm.backing, ",", texts[0..texts.len -| 1]);
    defer vm.backing.free(params);
    const name = "anonymous";
    const whole = try std.fmt.allocPrint(vm.backing, (if (is_async) "async " else "") ++ "function" ++
        (if (is_generator) "*" else "") ++ " " ++ name ++ "({s}\n) {{\n{s}\n}}", .{
        params,
        body,
    });
    defer vm.backing.free(whole);
    try begin(vm, .function, whole);

    var prog = parser.parseFunction(vm.backing, .{
        .params = params,
        .body = body,
        .whole = whole,
        .is_async = is_async,
        .is_generator = is_generator,
    }, vm.limits.parser) catch |err| return throwRejected(vm, err);
    defer prog.deinit();
    const func_proto = try instances.instanceProto(vm, new_target, proto);
    var unit = try compileCharged(vm, &prog, .{ .function = .{ .name = name } });
    const base = load(vm, &unit) catch |err| {
        unit.deinit();
        return err;
    };
    const func = try vm.runChunk(base, vm.global_env, .undefined, null);
    try instances.setInstanceProto(vm, func, func_proto);
    return func;
}
