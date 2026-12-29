//! Code from strings: `eval`, and the functions that `Function` and its relatives make.

const std = @import("std");
const ast = @import("../ast.zig");
const bytecode = @import("../bytecode.zig");
const compiler = @import("../compiler.zig");
const globals = @import("globals.zig");
const instances = @import("instances.zig");
const origins = @import("origins.zig");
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
    const allowed = if (vm.realm.code_policy) |policy|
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

/// Compile into what the VM can run; returns the number of the first chunk.
fn load(vm: *Vm, prog: *const ast.Program, kind: compiler.Kind, is_handler: bool) Error!u32 {
    // The text of an event handler is in the document, where the page can read it.
    const origin: bytecode.Origin = if (is_handler) .{} else .{ .host = try origins.activeHost(vm), .has_muted_errors = origins.ofNow(vm).has_muted_errors };
    const added = vm.units.add(&vm.chunks, vm.heap.cells, prog, kind) catch |err| return throwRejected(vm, err);
    var size: usize = 0;
    for (vm.chunks.items[added.base..][0..added.len]) |*chunk| {
        chunk.origin = origin;
        chunk.realm = vm.realm.id;
        size += chunk.code.len;
    }
    try chargeInstructions(vm, size / compiled_per_instruction);
    return added.base;
}

const Caller = struct {
    env: *Env,
    this_val: Value = .undefined,
    current_fn: ?*value.JsFunction = null,
    is_direct: bool = false,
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
    const chunk = try load(vm, &prog, .{ .eval = .{ .is_direct = caller.is_direct, .is_derived = caller.is_derived, .in_with = caller.in_with } }, false);
    if (!prog.is_strict) try declareVars(vm, &prog, caller.env);
    const env = try vm.heap.newEnv(caller.env);
    env.is_var_scope = prog.is_strict;

    // The value of the script around this one waits on the stack.
    try vm.push(vm.completion);
    vm.completion = .undefined;
    defer vm.completion = vm.stack.pop().?;
    return try vm.runChunk(chunk, env, caller.this_val, caller.current_fn, null);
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
    }, .{ .env = env, .this_val = this_val, .current_fn = current_fn, .is_direct = true, .is_derived = site.is_derived, .in_with = site.in_with });
}

/// The function `eval`, called in any other way: the code is a script of its own.
pub fn indirect(vm_opaque: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm: *Vm = @ptrCast(@alignCast(vm_opaque));
    return try evaluate(vm, if (args.len > 0) args[0] else .undefined, .{}, .{
        .env = vm.realm.global_env,
        .this_val = .{ .object = vm.realm.global_object },
    });
}

pub fn isEval(vm: *const Vm, callee: Value) bool {
    return callee == .native_fn and callee.native_fn == vm.realm.eval_fn;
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
            if (b.is_lexical or cur.is_params) return globals.throwDeclared(vm);
        }
        if (cur == scope) break;
    }
    if (scope == vm.realm.global_env) {
        for (prog.stmts) |st| if (st.* == .func_decl) try globals.checkDeclarable(vm, st.func_decl.name, true);
        for (names) |name| try globals.checkDeclarable(vm, name, false);
        for (names) |name| try globals.declareVar(vm, name, true);
        return;
    }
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
    if (scope == vm.realm.global_env) return try globals.defineFunction(vm, name, func, true);
    try vm.chargeSearch(scope.bindings.items.len, name.len);
    if (scope.findOwn(name)) |b| {
        b.val = func;
    } else {
        try scope.defineDeletable(vm.heap.alloc(), name, func);
        vm.noteScope(scope, name);
    }
}

/// The function that an embedder makes of the text of an event handler: HTML, "getting the current
/// value of the event handler". Its free names are first looked for in the properties of `objects`,
/// from the last one on. Whether such text may run has been decided before.
pub fn functionWithin(vm: *Vm, name: []const u8, params: []const u8, body: []const u8, objects: []const Value) Error!Value {
    vm.blind += 1;
    defer vm.blind -= 1;
    if (body.len > vm.limits.parser.lexer.max_input_bytes) return throwTooLarge(vm);
    const whole = try std.fmt.allocPrint(vm.backing, "function {s}({s}) {{\n{s}\n}}", .{ name, params, body });
    defer vm.backing.free(whole);
    try chargeInstructions(vm, compile_cost + whole.len / bytes_per_instruction);
    var prog = parser.parseFunction(vm.backing, .{
        .params = params,
        .body = body,
        .whole = whole,
        .is_async = false,
        .is_generator = false,
    }, vm.limits.parser) catch |err| return throwRejected(vm, err);
    defer prog.deinit();
    const chunk = try load(vm, &prog, .{ .function = .{ .name = name, .in_with = objects.len > 0 } }, true);
    var env = vm.realm.global_env;
    for (objects) |object| {
        env = try vm.heap.newEnv(env);
        env.with_object = object;
    }
    return try vm.runChunk(chunk, env, .undefined, null, null);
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
    const chunk = try load(vm, &prog, .{ .function = .{ .name = name } }, false);
    const func = try vm.runChunk(chunk, vm.realm.global_env, .undefined, null, null);
    try instances.setInstanceProto(vm, func, func_proto);
    return func;
}
