const ast = @import("../ast.zig");
const bytecode = @import("../bytecode.zig");
const compiler = @import("../compiler.zig");
const names_mod = @import("names.zig");
const patterns = @import("patterns.zig");

const Compiler = compiler.Compiler;
const Error = compiler.Error;
const FuncProto = bytecode.FuncProto;
const Names = names_mod.Names;
const args_name = bytecode.args_name;

pub fn compileFuncDecl(self: *Compiler, cidx: u32, func: *const ast.Func) Error!void {
    try self.compileClosure(cidx, func, func.name);
    const cb = &self.chunks.items[cidx];
    const op: bytecode.OpCode = if (cb.depths.env > 0) .define_let else if (cb.declares_in_caller) .define_eval_func else .define_var;
    try self.emit(cidx, op, try self.addStringConst(cidx, func.name));
}

/// Push a new function object.
pub fn compileClosure(self: *Compiler, cidx: u32, func: *const ast.Func, name: []const u8) Error!void {
    const proto = try compileFunctionBody(self, cidx, func, name);
    try self.emit(cidx, .make_closure, try self.addConst(cidx, .{ .func_proto = proto }));
}

fn compileFunctionBody(self: *Compiler, outer: u32, func: *const ast.Func, name: []const u8) Error!FuncProto {
    const fn_chunk = try self.newChunk();
    const outer_labels = self.pending_labels;
    self.pending_labels = .empty;
    defer self.pending_labels = outer_labels;
    {
        const cb = &self.chunks.items[fn_chunk];
        cb.is_strict = func.is_strict;
        cb.in_with = self.chunks.items[outer].in_with;
        // It can call code of a function around it that declares variables there.
        cb.has_eval = (func.has_eval and !func.is_strict) or self.chunks.items[outer].has_eval;
        cb.source = self.source[func.source_start..func.source_end];
        cb.is_derived_ctor = func.is_derived;
        cb.is_plain = !func.is_generator;
        cb.awaits_returned = func.is_async and func.is_generator;
        cb.is_derived = func.is_derived or (func.is_arrow and self.chunks.items[outer].is_derived);
    }
    var length: u16 = 0;
    var counting = true;

    // Bind parameters from the `args_name` array pushed by VM call setup.
    // VM defines `args_name` (JsArray) in the function's new Env before executing.
    const args_sym = try self.addStringConst(fn_chunk, args_name);
    const simple = for (func.params) |param| {
        if (param.is_rest or param.default_val != null or param.pattern.* != .ident) break false;
    } else true;
    if (func.params_have_eval and !func.is_strict) try self.emit(fn_chunk, .push_params_env, 0);
    if (!simple) {
        var names: Names = .empty;
        for (func.params) |param| try self.addPatternNames(&names, param.pattern);
        try self.declareLets(fn_chunk, names);
    }
    for (func.params, 0..) |param, idx| {
        if (param.is_rest) {
            try self.emit(fn_chunk, .get_var, args_sym);
            try self.emit(fn_chunk, .array_slice_from, @intCast(idx));
            try self.compilePatternBind(fn_chunk, param.pattern, .param_kind);
            break;
        }
        counting = counting and param.default_val == null;
        if (counting) length += 1;
        try self.emit(fn_chunk, .get_arg, @intCast(idx));
        try self.compileDefault(fn_chunk, param.default_val, patterns.patternName(param.pattern));
        try self.compilePatternBind(fn_chunk, param.pattern, .param_kind);
    }

    // Parameters with expressions are in an environment around that of the body.
    // Only a closure in them or `eval` in the body can tell.
    const has_body_env = func.params_have_closures or
        (func.has_eval and !func.is_strict and for (func.params) |param| {
            if (param.default_val != null or patterns.hasExpression(param.pattern)) break true;
        } else false);
    if (!has_body_env) try self.declareVars(fn_chunk, func.var_names);
    self.chunks.items[fn_chunk].body_ip = self.currentIp(fn_chunk);
    if (has_body_env) try names_mod.pushVars(self, fn_chunk, func.var_names);
    try self.compileStmts(fn_chunk, func.body);
    try self.emit(fn_chunk, .push_undef, 0);
    try self.emit(fn_chunk, if (func.is_derived) .ret_derived else .ret, 0);

    return .{
        .name = try self.alloc.dupe(u8, name),
        .chunk_index = fn_chunk,
        .param_count = length,
        .is_arrow = func.is_arrow,
        .is_async = func.is_async,
        .is_generator = func.is_generator,
        .is_method = func.is_method,
        .is_class = func.is_class,
        .is_derived = func.is_derived,
        .is_strict = func.is_strict,
        .uses_arguments = func.uses_arguments and !func.is_arrow,
        .uses_new_target = func.uses_new_target and !func.is_arrow,
        .uses_this = func.uses_this,
    };
}

pub fn isAnonymousFunction(expr: *const ast.Expr) bool {
    return switch (expr.*) {
        .func_expr => |f| f.name.len == 0,
        .class_expr => |c| c.name == null,
        else => false,
    };
}

/// Compile a value that is stored under `name`, which an anonymous function takes.
pub fn compileNamed(self: *Compiler, cidx: u32, expr: *const ast.Expr, name: ?[]const u8) Error!void {
    if (name) |n| switch (expr.*) {
        .func_expr => |f| if (f.name.len == 0) return try self.compileClosure(cidx, f, n),
        .class_expr => |c| if (c.name == null) return try self.compileClassDef(cidx, c, n),
        else => {},
    };
    try self.compileExpr(cidx, expr);
}
