//! AST-to-bytecode compiler emitting compact instruction chunks.

const std = @import("std");
const parser = @import("parser.zig");

/// Internal variables. Their names start with a character that no identifier
/// contains, so script can neither read nor replace them.
pub const args_name = "%args";
pub const this_name = "%this";
pub const new_target_name = "%new_target";
const destructure_name = "%destructure";
const rest_keys_name = "%rest_keys";

pub const Error = error{
    OutOfMemory,
    CompileError,
    TooManyConstants,
    TooManyInstructions,
};

pub const OpCode = enum(u8) {
    // Stack & constants
    push_const,
    push_undef,
    push_null,
    push_true,
    push_false,
    push_this,
    get_this, // the `this` of a derived constructor, which `super()` sets
    pop,
    dup,
    swap,
    tuck3, // stack: [a, b, c] -> [c, a, b, c]

    // Environments & variables
    push_env,
    pop_env,
    clone_env, // continue in a copy of the innermost environment
    declare_var, // operand = const idx (name); undefined unless already bound here
    define_fname, // the name of a function expression, seen only by itself
    define_let,
    define_const,
    define_var,
    declare_lets, // operand: names const; they cannot be used before they are defined
    get_var,
    set_var,
    set_var_strict, // does not create a global

    // Objects & arrays
    make_array,
    array_push,
    array_hole, // stack: [arr] -> [arr], one missing element longer
    array_spread,
    array_slice_from,
    make_object,
    make_regex,
    object_set, // operand = ObjectSetFlags; stack: [obj, key, val] -> [obj]
    object_accessor, // operand = 0 getter, 1 setter; stack: [obj, key, fn] -> [obj]
    object_proto, // stack: [obj, val] -> [obj]
    object_spread,
    object_rest, // stack: [src_obj, excluded_keys_array] -> [rest_obj]
    require_object, // stack: [val] -> [val] (throws TypeError if null/undefined)
    get_prop,
    set_prop, // operand = 1 when failure throws
    delete_prop, // operand = 1 when failure throws
    to_prop_key, // stack: [val] -> [string or symbol]

    // Functions & classes
    /// Push the argument with this index.
    get_arg,
    make_closure,
    make_class, // operand = has_super (0 or 1); stack: [super?, ctor_fn] -> [ctor_fn]
    set_method, // operand = const idx (name); stack: [ctor, fn] -> [ctor]
    set_static_method, // operand = const idx (name); stack: [ctor, fn] -> [ctor]
    set_getter, // operand = const idx (name); stack: [ctor, fn] -> [ctor]
    set_setter, // operand = const idx (name); stack: [ctor, fn] -> [ctor]
    set_static_getter, // operand = const idx (name); stack: [ctor, fn] -> [ctor]
    set_static_setter, // operand = const idx (name); stack: [ctor, fn] -> [ctor]
    set_computed_method, // stack: [ctor, key, fn] -> [ctor]
    set_computed_static_method, // stack: [ctor, key, fn] -> [ctor]
    set_computed_getter, // stack: [ctor, key, fn] -> [ctor]
    set_computed_setter, // stack: [ctor, key, fn] -> [ctor]
    set_computed_static_getter, // stack: [ctor, key, fn] -> [ctor]
    set_computed_static_setter, // stack: [ctor, key, fn] -> [ctor]
    set_home, // operand = is_static; stack: [ctor, fn] -> [ctor, fn]
    set_fields_init, // stack: [ctor, fn] -> [ctor]
    run_static_init, // stack: [ctor, fn] -> [ctor]
    make_private, // operand = const idx (name); defines a private name here
    define_field, // operand = FieldFlags; stack: [obj, key, val] -> []
    add_private, // operand = PrivateKind; stack: [obj, private name, val] -> []
    get_template, // operand = const idx; stack: [] -> [strings array]
    await_op, // stack: [val] -> [resolved_val] (suspends AsyncFrame)
    yield_op, // stack: [val] -> [sent_val] (suspends JsGenerator)
    yield_star_op, // stack: [iterable] -> [final_val] (delegates JsGenerator)
    call, // operand = arg count; stack: [callee, arg0..argN-1] -> [res]
    call_method, // operand = arg count; stack: [this_val, callee, arg0..argN-1] -> [res]
    call_new, // operand = arg count; stack: [callee, arg0..argN-1] -> [res]
    call_spread, // stack: [this_val, callee, args_array] -> [res] (operand: 0=normal, 1=new)
    call_super, // operand = arg count; stack: [arg0..argN-1] -> [res]
    call_super_spread, // stack: [args_array] -> [res]
    get_super_prop, // operand = const idx (name); stack: [] -> [val]
    get_super_prop_dyn, // stack: [key] -> [val]
    ret,
    ret_derived, // like `ret`, for a constructor whose `this` comes from `super()`

    // Operators
    add,
    sub,
    mul,
    div,
    mod,
    pow,
    neg,
    pos,
    to_numeric, // stack: [a] -> [ToNumeric(a)]
    inc,
    dec,
    bit_not,
    log_not,
    typeof_op,
    eq,
    neq,
    strict_eq,
    strict_neq,
    lt,
    lte,
    gt,
    gte,
    bit_and,
    bit_or,
    bit_xor,
    shl,
    shr,
    ushr,
    in_op,
    instanceof_op,
    to_string,

    // Control flow
    jump,
    jump_if_false,
    jump_if_true,
    jump_if_nullish,
    jump_if_not_nullish,
    jump_if_not_undef,

    // Iteration
    // An iterator takes two slots: the array and the next index, or the iterator
    // object and its `next` function. The second is undefined once it is finished.
    iter_open, // stack: [iterable] -> [iter, next]
    iter_step, // stack: [iter, next] -> [iter, next, val or undefined]
    iter_rest, // stack: [iter, next] -> [iter, undefined, array_of_values]
    iter_close, // stack: [iter, next] -> []
    iter_close_at, // operand = slots above; closes and marks it finished in place
    iter_abort, // stack: [iter, next, exception] -> [exception]
    iter_keys, // stack: [object] -> [array_of_keys, idx=0]
    iter_next, // operand = jump target on done; stack: [arr, idx] -> [arr, idx+1, val]
    iter_async_init, // stack: [iterable] -> [async_iter]
    iter_async_next, // stack: [async_iter] -> [async_iter, next_promise_or_result]
    iter_async_check, // operand = jump target on done; stack: [async_iter, step_obj] -> [async_iter, val] (or jumps on done)
    dup2, // stack: [a, b] -> [a, b, a, b]
    nip2, // stack: [a, b, c] -> [c]

    // Exceptions
    push_try, // operand = catch_ip
    push_finally, // like `push_try`, also taken when a generator is made to return
    pop_try,
    throw_op,
    delete_var, // operand: name const; pushes whether it is gone
    import_call, // stack: [specifier, options] -> [promise]
    get_caught, // pushes current caught exception value
};

/// Operand of `object_set` and `define_field`.
pub const SetFlags = packed struct(u32) {
    /// The value is an anonymous function, to be named after the key.
    names: bool = false,
    is_method: bool = false,
    _: u30 = 0,
};

pub const PrivateKind = enum(u32) { field, method, getter, setter };

pub const Instruction = struct {
    op: OpCode,
    operand: u32 = 0,
};

pub const FuncProto = struct {
    name: []const u8,
    chunk_index: u32,
    /// The parameters before the first with a default value: `length`.
    param_count: u16,
    is_arrow: bool = false,
    is_async: bool = false,
    is_generator: bool = false,
    is_method: bool = false,
    is_class: bool = false,
    is_derived: bool = false,
    is_strict: bool = false,
    uses_arguments: bool = false,
    uses_new_target: bool = false,
    uses_this: bool = false,
};

pub const ConstVal = union(enum) {
    number: f64,
    bigint: []const u8,
    string: []const u8,
    regex: struct {
        pattern: []const u8,
        flags: []const u8,
    },
    func_proto: FuncProto,
    names: []const []const u8,
    template: struct { cooked: []?[]const u8, raw: [][]const u8 },
};

pub const Chunk = struct {
    code: []Instruction,
    consts: []ConstVal,
    /// Where the body of a function starts, after its parameters are bound.
    body_ip: usize = 0,
    /// Whether no function is made in it, which would keep the variables.
    is_leaf: bool = false,
    /// The text of a function, for `Function.prototype.toString`.
    source: []const u8 = "",
};

pub const CompiledUnit = struct {
    arena: std.heap.ArenaAllocator,
    chunks: []Chunk,

    pub fn deinit(self: *CompiledUnit) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

const LoopCtx = struct {
    breaks: std.ArrayListUnmanaged(usize) = .empty,
    continues: std.ArrayListUnmanaged(usize) = .empty,
    /// What `break` and `continue` without a label refer to.
    kind: enum { loop, switch_stmt, block } = .loop,
    labels: []const []const u8 = &.{},
    depths: Depths,
    finally_count: usize,
};

/// What the code at the current position has open at run time, besides the
/// operands of the expression being evaluated.
const Depths = struct {
    /// Block environments.
    env: usize = 0,
    /// Exception handlers.
    handlers: usize = 0,
    /// Operand stack slots held by enclosing statements: loop iterators, switch
    /// values, and the pending value or exception while a `finally` block runs.
    slots: usize = 0,
};

const FinallyEntry = struct {
    /// Null for a loop that closes the iterator in the last two slots of `depths`.
    stmts: ?[]*parser.Stmt,
    /// The position of the whole `try` statement.
    depths: Depths,
    loop_count: usize,
};

const ChunkBuilder = struct {
    code: std.ArrayListUnmanaged(Instruction) = .empty,
    consts: std.ArrayListUnmanaged(ConstVal) = .empty,
    loops: std.ArrayListUnmanaged(LoopCtx) = .empty,
    finally_stack: std.ArrayListUnmanaged(FinallyEntry) = .empty,
    depths: Depths = .{},
    is_strict: bool = false,
    /// `this` is not known before `super()` returns.
    is_derived: bool = false,
    is_derived_ctor: bool = false,
    body_ip: usize = 0,
    source: []const u8 = "",
};

pub fn compile(allocator: std.mem.Allocator, prog: *const parser.Program) Error!CompiledUnit {
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();

    var comp = Compiler{
        .alloc = arena.allocator(),
        .source = try arena.allocator().dupe(u8, prog.source),
    };
    const root_idx = try comp.newChunk();
    comp.chunks.items[root_idx].is_strict = prog.is_strict;
    try comp.declareVars(root_idx, prog.var_names);
    try comp.compileStmts(root_idx, prog.stmts, true);
    try comp.emit(root_idx, .ret, 0);

    const out_chunks = try comp.alloc.alloc(Chunk, comp.chunks.items.len);
    for (comp.chunks.items, 0..) |*cb, i| {
        const is_leaf = for (cb.code.items) |inst| {
            if (inst.op == .make_closure) break false;
        } else true;
        out_chunks[i] = .{
            .code = try cb.code.toOwnedSlice(comp.alloc),
            .consts = try cb.consts.toOwnedSlice(comp.alloc),
            .is_leaf = is_leaf,
            .body_ip = cb.body_ip,
            .source = cb.source,
        };
    }
    return .{ .arena = arena, .chunks = out_chunks };
}

/// Several times what the parser lets through without copies.
const max_code_len = 2_000_000;

const Compiler = struct {
    alloc: std.mem.Allocator,
    /// Kept with the code, for `Function.prototype.toString`.
    source: []const u8,
    chunks: std.ArrayListUnmanaged(ChunkBuilder) = .empty,
    temp_counter: u32 = 0,
    /// Instructions of all chunks. Leaving a `try` compiles its `finally` block
    /// again, with the functions in it.
    code_len: usize = 0,
    /// Labels of the statement compiled next.
    pending_labels: std.ArrayListUnmanaged([]const u8) = .empty,

    fn declareVars(self: *Compiler, cidx: u32, names: []const []const u8) Error!void {
        for (names) |name| try self.emit(cidx, .declare_var, try self.addStringConst(cidx, name));
    }

    const Names = std.ArrayListUnmanaged([]const u8);

    /// Create variables that cannot be used until they are defined.
    fn declareLets(self: *Compiler, cidx: u32, names: Names) Error!void {
        if (names.items.len == 0) return;
        const owned = try self.alloc.alloc([]const u8, names.items.len);
        for (owned, names.items) |*to, name| to.* = try self.alloc.dupe(u8, name);
        const operand = try self.addConst(cidx, .{ .names = owned });
        const code = self.chunks.items[cidx].code.items;
        // The two always go together at the start of a block: no jump leads between.
        if (code.len > 0 and code[code.len - 1].op == .push_env and code[code.len - 1].operand == 0) {
            code[code.len - 1].operand = operand + 1;
        } else {
            try self.emit(cidx, .declare_lets, operand);
        }
    }

    fn addPatternNames(self: *Compiler, names: *Names, pat: *const parser.Pattern) Error!void {
        switch (pat.*) {
            .ident => |name| try names.append(self.alloc, name),
            .array => |a| for (a.elems) |elem| if (elem.pattern) |p| try self.addPatternNames(names, p),
            .object => |o| for (o.props) |prop| try self.addPatternNames(names, prop.pattern),
        }
    }

    /// The names that `let`, `const` and `class` declare directly in `st`.
    fn addLexicalNames(self: *Compiler, names: *Names, st: *const parser.Stmt) Error!void {
        switch (st.*) {
            .var_decl => |vd| if (vd.kind != .var_kind) {
                for (vd.decls) |d| try self.addPatternNames(names, d.pattern);
            },
            .class_decl => |class| try names.append(self.alloc, class.name.?),
            else => {},
        }
    }

    /// An internal variable that no other code uses.
    fn tempName(self: *Compiler, prefix: []const u8) Error![]const u8 {
        self.temp_counter += 1;
        return try std.fmt.allocPrint(self.alloc, "{s}{d}", .{ prefix, self.temp_counter });
    }

    fn strictFlag(self: *const Compiler, cidx: u32) u32 {
        return @intFromBool(self.chunks.items[cidx].is_strict);
    }

    fn setVarOp(self: *const Compiler, cidx: u32) OpCode {
        return if (self.chunks.items[cidx].is_strict) .set_var_strict else .set_var;
    }

    fn newChunk(self: *Compiler) Error!u32 {
        const idx: u32 = @intCast(self.chunks.items.len);
        try self.chunks.append(self.alloc, .{});
        return idx;
    }

    fn emit(self: *Compiler, cidx: u32, op: OpCode, operand: u32) Error!void {
        const cb = &self.chunks.items[cidx];
        if (cb.code.items.len >= 500_000 or self.code_len >= max_code_len) return error.TooManyInstructions;
        self.code_len += 1;
        try cb.code.append(self.alloc, .{ .op = op, .operand = operand });
    }

    fn currentIp(self: *Compiler, cidx: u32) u32 {
        return @intCast(self.chunks.items[cidx].code.items.len);
    }

    fn emitJump(self: *Compiler, cidx: u32, op: OpCode) Error!usize {
        const pos = self.chunks.items[cidx].code.items.len;
        try self.emit(cidx, op, 0);
        return pos;
    }

    fn patchJump(self: *Compiler, cidx: u32, pos: usize) void {
        const target: u32 = @intCast(self.chunks.items[cidx].code.items.len);
        self.chunks.items[cidx].code.items[pos].operand = target;
    }

    fn addConst(self: *Compiler, cidx: u32, val: ConstVal) Error!u32 {
        const cb = &self.chunks.items[cidx];
        if (cb.consts.items.len >= 65_535) return error.TooManyConstants;
        const idx: u32 = @intCast(cb.consts.items.len);
        try cb.consts.append(self.alloc, val);
        return idx;
    }

    fn addStringConst(self: *Compiler, cidx: u32, s: []const u8) Error!u32 {
        const owned = try self.alloc.dupe(u8, s);
        return try self.addConst(cidx, .{ .string = owned });
    }

    fn addBigIntConst(self: *Compiler, cidx: u32, raw: []const u8) Error!u32 {
        const duped = try self.alloc.dupe(u8, raw);
        return try self.addConst(cidx, .{ .bigint = duped });
    }

    fn defineOp(kind: parser.VarKind) OpCode {
        return switch (kind) {
            .let_kind => .define_let,
            .const_kind => .define_const,
            .var_kind => .define_var,
        };
    }

    fn compileStmts(self: *Compiler, cidx: u32, stmts: []*parser.Stmt, keep_last_val: bool) Error!void {
        var names: Names = .empty;
        for (stmts) |st| try self.addLexicalNames(&names, st);
        try self.declareLets(cidx, names);

        // Hoist function declarations first.
        for (stmts) |st| {
            if (st.* == .func_decl) {
                try self.compileFuncDecl(cidx, st.func_decl);
            }
        }

        if (keep_last_val) {
            try self.emit(cidx, .push_undef, 0);
        }

        for (stmts) |st| {
            if (st.* == .func_decl) continue;
            if (keep_last_val and st.* == .expr_stmt) {
                try self.emit(cidx, .pop, 0);
                try self.compileExpr(cidx, st.expr_stmt);
            } else {
                try self.compileStmt(cidx, st);
            }
        }
    }

    fn compileFuncDecl(self: *Compiler, cidx: u32, func: *const parser.Func) Error!void {
        try self.compileClosure(cidx, func, func.name);
        try self.emit(cidx, .define_var, try self.addStringConst(cidx, func.name));
    }

    /// Push a new function object.
    fn compileClosure(self: *Compiler, cidx: u32, func: *const parser.Func, name: []const u8) Error!void {
        const proto = try self.compileFunctionBody(cidx, func, name);
        try self.emit(cidx, .make_closure, try self.addConst(cidx, .{ .func_proto = proto }));
    }

    fn compileFunctionBody(self: *Compiler, outer: u32, func: *const parser.Func, name: []const u8) Error!FuncProto {
        const fn_chunk = try self.newChunk();
        const outer_labels = self.pending_labels;
        self.pending_labels = .empty;
        defer self.pending_labels = outer_labels;
        {
            const cb = &self.chunks.items[fn_chunk];
            cb.is_strict = func.is_strict;
            cb.source = self.source[func.source_start..func.source_end];
            cb.is_derived_ctor = func.is_derived;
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
        if (!simple) {
            var names: Names = .empty;
            for (func.params) |param| try self.addPatternNames(&names, param.pattern);
            try self.declareLets(fn_chunk, names);
        }
        for (func.params, 0..) |param, idx| {
            if (param.is_rest) {
                try self.emit(fn_chunk, .get_var, args_sym);
                try self.emit(fn_chunk, .array_slice_from, @intCast(idx));
                try self.compilePatternBind(fn_chunk, param.pattern, .let_kind);
                break;
            }
            counting = counting and param.default_val == null;
            if (counting) length += 1;
            try self.emit(fn_chunk, .get_arg, @intCast(idx));
            try self.compileDefault(fn_chunk, param.default_val, patternName(param.pattern));
            try self.compilePatternBind(fn_chunk, param.pattern, .let_kind);
        }

        try self.declareVars(fn_chunk, func.var_names);
        self.chunks.items[fn_chunk].body_ip = self.currentIp(fn_chunk);
        try self.compileStmts(fn_chunk, func.body, false);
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

    fn patternName(pat: *const parser.Pattern) ?[]const u8 {
        return if (pat.* == .ident) pat.ident else null;
    }

    /// Replace an undefined value on top of the stack by the default, if there is one.
    fn compileDefault(self: *Compiler, cidx: u32, default_val: ?*const parser.Expr, name: ?[]const u8) Error!void {
        const def_e = default_val orelse return;
        try self.emit(cidx, .dup, 0);
        const skip = try self.emitJump(cidx, .jump_if_not_undef);
        try self.emit(cidx, .pop, 0);
        try self.compileNamed(cidx, def_e, name);
        self.patchJump(cidx, skip);
    }

    fn isAnonymousFunction(expr: *const parser.Expr) bool {
        return switch (expr.*) {
            .func_expr => |f| f.name.len == 0,
            .class_expr => |c| c.name == null,
            else => false,
        };
    }

    /// Compile a value that is stored under `name`, which an anonymous function takes.
    fn compileNamed(self: *Compiler, cidx: u32, expr: *const parser.Expr, name: ?[]const u8) Error!void {
        if (name) |n| switch (expr.*) {
            .func_expr => |f| if (f.name.len == 0) return try self.compileClosure(cidx, f, n),
            .class_expr => |c| if (c.name == null) return try self.compileClassDef(cidx, c, n),
            else => {},
        };
        try self.compileExpr(cidx, expr);
    }

    /// Start using the two slots on top of the stack as an iterator. Returns the
    /// jump to pass to `endIterator`.
    fn beginIterator(self: *Compiler, cidx: u32) Error!usize {
        try self.emit(cidx, .iter_open, 0);
        self.chunks.items[cidx].depths.handlers += 1;
        return try self.emitJump(cidx, .push_finally);
    }

    /// Close the iterator, also when something in between threw.
    fn endIterator(self: *Compiler, cidx: u32, handler: usize) Error!void {
        try self.emitPopTry(cidx);
        try self.emit(cidx, .iter_close, 0);
        const done = try self.emitJump(cidx, .jump);
        self.patchJump(cidx, handler);
        try self.emit(cidx, .get_caught, 0);
        try self.emit(cidx, .iter_abort, 0);
        try self.emit(cidx, .throw_op, 0);
        self.patchJump(cidx, done);
    }

    /// Consumes top-of-stack value and binds (if `kind != null`) or assigns (if `kind == null`) to `pat`.
    fn compilePatternBind(self: *Compiler, cidx: u32, pat: *const parser.Pattern, kind: ?parser.VarKind) Error!void {
        switch (pat.*) {
            .ident => |name| {
                const ni = try self.addStringConst(cidx, name);
                if (kind != null and kind != .var_kind) {
                    try self.emit(cidx, defineOp(kind.?), ni);
                } else {
                    // The function declared it when it started.
                    try self.emit(cidx, self.setVarOp(cidx), ni);
                    try self.emit(cidx, .pop, 0);
                }
            },
            .array => |arr_pat| {
                const handler = try self.beginIterator(cidx);
                for (arr_pat.elems) |elem| {
                    try self.emit(cidx, if (elem.is_rest) .iter_rest else .iter_step, 0);
                    if (elem.pattern) |p| {
                        try self.compileDefault(cidx, elem.default_val, patternName(p));
                        try self.compilePatternBind(cidx, p, kind);
                    } else {
                        try self.emit(cidx, .pop, 0);
                    }
                }
                try self.endIterator(cidx, handler);
            },
            .object => |obj_pat| {
                try self.emit(cidx, .require_object, 0);
                var has_rest = false;
                for (obj_pat.props) |prop| {
                    if (prop.is_rest) {
                        has_rest = true;
                        break;
                    }
                }
                var rest_keys_sym: u32 = 0;
                if (has_rest) {
                    const rk_name = try self.tempName(rest_keys_name);
                    try self.emit(cidx, .make_array, 0);
                    rest_keys_sym = try self.addStringConst(cidx, rk_name);
                    try self.emit(cidx, .define_let, rest_keys_sym);
                }
                for (obj_pat.props) |prop| {
                    try self.emit(cidx, .dup, 0);
                    if (prop.is_rest) {
                        try self.emit(cidx, .get_var, rest_keys_sym);
                        try self.emit(cidx, .object_rest, 0);
                        try self.compilePatternBind(cidx, prop.pattern, kind);
                        break;
                    }
                    if (prop.key_expr) |ke| {
                        try self.compileExpr(cidx, ke);
                    } else {
                        const kc = try self.addStringConst(cidx, prop.key);
                        try self.emit(cidx, .push_const, kc);
                    }
                    if (has_rest) {
                        try self.emit(cidx, .to_prop_key, 0);
                        // Record the excluded key without losing [obj, key].
                        try self.emit(cidx, .dup, 0);
                        try self.emit(cidx, .get_var, rest_keys_sym);
                        try self.emit(cidx, .swap, 0);
                        try self.emit(cidx, .array_push, 0);
                        try self.emit(cidx, .pop, 0);
                    }
                    try self.emit(cidx, .get_prop, 0);
                    try self.compileDefault(cidx, prop.default_val, patternName(prop.pattern));
                    try self.compilePatternBind(cidx, prop.pattern, kind);
                }
                try self.emit(cidx, .pop, 0);
            },
        }
    }

    fn emitPushEnv(self: *Compiler, cidx: u32) Error!void {
        self.chunks.items[cidx].depths.env += 1;
        try self.emit(cidx, .push_env, 0);
    }

    fn emitPopEnv(self: *Compiler, cidx: u32) Error!void {
        self.chunks.items[cidx].depths.env -= 1;
        try self.emit(cidx, .pop_env, 0);
    }

    fn emitPushTry(self: *Compiler, cidx: u32) Error!usize {
        self.chunks.items[cidx].depths.handlers += 1;
        return try self.emitJump(cidx, .push_try);
    }

    fn emitPopTry(self: *Compiler, cidx: u32) Error!void {
        self.chunks.items[cidx].depths.handlers -= 1;
        try self.emit(cidx, .pop_try, 0);
    }

    /// Emit a jump out of enclosing statements to the end or the next round of
    /// `loops[loop_index]`. The code that follows is compiled as if it was not there.
    fn emitLoopJump(self: *Compiler, cidx: u32, loop_index: usize) Error!usize {
        const cb = &self.chunks.items[cidx];
        const saved = cb.depths;
        const target = cb.loops.items[loop_index].depths;
        try self.emitFinallyBlocks(cidx, cb.loops.items[loop_index].finally_count);
        try self.emitLeave(cidx, target);
        var slots = saved.slots;
        while (slots > target.slots) : (slots -= 1) try self.emit(cidx, .pop, 0);
        const pos = try self.emitJump(cidx, .jump);
        self.chunks.items[cidx].depths = saved;
        return pos;
    }

    /// Close environments and exception handlers down to `target`.
    fn emitLeave(self: *Compiler, cidx: u32, target: Depths) Error!void {
        while (self.chunks.items[cidx].depths.env > target.env) try self.emitPopEnv(cidx);
        while (self.chunks.items[cidx].depths.handlers > target.handlers) try self.emitPopTry(cidx);
    }

    /// Emit the `finally` blocks of the enclosing `try` statements, innermost
    /// first, until `keep` of them are left. Each block is compiled at the
    /// position of its own `try`. The caller restores `depths`.
    fn emitFinallyBlocks(self: *Compiler, cidx: u32, keep: usize) Error!void {
        const pending = try self.alloc.dupe(FinallyEntry, self.chunks.items[cidx].finally_stack.items[keep..]);
        var i = pending.len;
        while (i > 0) {
            i -= 1;
            const entry = pending[i];
            try self.emitLeave(cidx, entry.depths);
            const cb = &self.chunks.items[cidx];
            cb.finally_stack.items.len = keep + i;
            const inner_loops = try self.alloc.dupe(LoopCtx, cb.loops.items[entry.loop_count..]);
            cb.loops.items.len = entry.loop_count;
            if (entry.stmts) |stmts| {
                try self.compileFinallyBlock(cidx, stmts);
            } else {
                try self.emit(cidx, .iter_close_at, @intCast(cb.depths.slots - entry.depths.slots));
            }
            try self.chunks.items[cidx].loops.appendSlice(self.alloc, inner_loops);
        }
        try self.chunks.items[cidx].finally_stack.appendSlice(self.alloc, pending);
    }

    fn compileFinallyBlock(self: *Compiler, cidx: u32, stmts: []*parser.Stmt) Error!void {
        try self.emitPushEnv(cidx);
        try self.compileStmts(cidx, stmts, false);
        try self.emitPopEnv(cidx);
    }

    fn pushLoop(self: *Compiler, cidx: u32, kind: @FieldType(LoopCtx, "kind"), labels: []const []const u8) Error!void {
        const cb = &self.chunks.items[cidx];
        try cb.loops.append(self.alloc, .{
            .kind = kind,
            .labels = labels,
            .depths = cb.depths,
            .finally_count = cb.finally_stack.items.len,
        });
    }

    fn popLoop(self: *Compiler, cidx: u32, break_target: u32, continue_target: u32) void {
        const cb = &self.chunks.items[cidx];
        var ctx = cb.loops.pop().?;
        for (ctx.breaks.items) |pos| cb.code.items[pos].operand = break_target;
        for (ctx.continues.items) |pos| cb.code.items[pos].operand = continue_target;
        ctx.breaks.deinit(self.alloc);
        ctx.continues.deinit(self.alloc);
    }

    fn takeLabels(self: *Compiler) Error![]const []const u8 {
        const labels = try self.alloc.dupe([]const u8, self.pending_labels.items);
        self.pending_labels.clearRetainingCapacity();
        return labels;
    }

    /// The statement a `break` or `continue` refers to.
    fn findJumpTarget(self: *Compiler, cidx: u32, label: ?[]const u8, is_continue: bool) Error!usize {
        const loops = self.chunks.items[cidx].loops.items;
        var i = loops.len;
        while (i > 0) {
            i -= 1;
            if (label) |name| {
                const found = for (loops[i].labels) |l| {
                    if (std.mem.eql(u8, l, name)) break true;
                } else false;
                if (!found) continue;
                if (is_continue and loops[i].kind != .loop) return error.CompileError;
                return i;
            }
            if (loops[i].kind == .loop or (loops[i].kind == .switch_stmt and !is_continue)) return i;
        }
        return error.CompileError;
    }

    fn compileStmt(self: *Compiler, cidx: u32, stmt: *const parser.Stmt) Error!void {
        const labels = try self.takeLabels();
        switch (stmt.*) {
            .empty => {},
            .expr_stmt => |e| {
                try self.compileExpr(cidx, e);
                try self.emit(cidx, .pop, 0);
            },
            .labeled => |ls| {
                for (labels) |l| if (std.mem.eql(u8, l, ls.label)) return error.CompileError;
                for (self.chunks.items[cidx].loops.items) |ctx| {
                    for (ctx.labels) |l| if (std.mem.eql(u8, l, ls.label)) return error.CompileError;
                }
                try self.pending_labels.appendSlice(self.alloc, labels);
                try self.pending_labels.append(self.alloc, ls.label);
                switch (ls.body.*) {
                    .labeled, .while_stmt, .do_while_stmt, .for_stmt, .for_of_stmt => try self.compileStmt(cidx, ls.body),
                    else => {
                        try self.pushLoop(cidx, .block, try self.takeLabels());
                        try self.compileStmt(cidx, ls.body);
                        const end = self.currentIp(cidx);
                        self.popLoop(cidx, end, end);
                    },
                }
            },
            .block => |stmts| {
                const declares = for (stmts) |st| switch (st.*) {
                    .func_decl, .class_decl, .labeled => break true,
                    .var_decl => |vd| if (vd.kind != .var_kind) break true,
                    else => {},
                } else false;
                if (declares) try self.emitPushEnv(cidx);
                try self.compileStmts(cidx, stmts, false);
                if (declares) try self.emitPopEnv(cidx);
            },
            .var_decl => |vd| {
                for (vd.decls) |d| {
                    if (d.init) |ie| {
                        try self.compileNamed(cidx, ie, patternName(d.pattern));
                    } else if (vd.kind == .var_kind) {
                        continue;
                    } else {
                        try self.emit(cidx, .push_undef, 0);
                    }
                    try self.compilePatternBind(cidx, d.pattern, vd.kind);
                }
            },
            .if_stmt => |is| {
                try self.compileExpr(cidx, is.cond);
                const else_jmp = try self.emitJump(cidx, .jump_if_false);
                try self.compileStmt(cidx, is.then_branch);
                if (is.else_branch) |eb| {
                    const end_jmp = try self.emitJump(cidx, .jump);
                    self.patchJump(cidx, else_jmp);
                    try self.compileStmt(cidx, eb);
                    self.patchJump(cidx, end_jmp);
                } else {
                    self.patchJump(cidx, else_jmp);
                }
            },
            .while_stmt => |ws| {
                try self.pushLoop(cidx, .loop, labels);
                const loop_start = self.currentIp(cidx);
                try self.compileExpr(cidx, ws.cond);
                const exit_jmp = try self.emitJump(cidx, .jump_if_false);
                try self.compileStmt(cidx, ws.body);
                try self.emit(cidx, .jump, loop_start);
                self.patchJump(cidx, exit_jmp);
                const loop_end = self.currentIp(cidx);
                self.popLoop(cidx, loop_end, loop_start);
            },
            .do_while_stmt => |dw| {
                try self.pushLoop(cidx, .loop, labels);
                const loop_start = self.currentIp(cidx);
                try self.compileStmt(cidx, dw.body);
                const cond_ip = self.currentIp(cidx);
                try self.compileExpr(cidx, dw.cond);
                try self.emit(cidx, .jump_if_true, loop_start);
                const loop_end = self.currentIp(cidx);
                self.popLoop(cidx, loop_end, cond_ip);
            },
            .for_stmt => |fs| {
                try self.emitPushEnv(cidx);
                if (fs.init) |init_st| {
                    var names: Names = .empty;
                    try self.addLexicalNames(&names, init_st);
                    try self.declareLets(cidx, names);
                    try self.compileStmt(cidx, init_st);
                }
                try self.pushLoop(cidx, .loop, labels);
                const cond_ip = self.currentIp(cidx);
                var exit_jmp: ?usize = null;
                if (fs.cond) |cond_e| {
                    try self.compileExpr(cidx, cond_e);
                    exit_jmp = try self.emitJump(cidx, .jump_if_false);
                }
                try self.compileStmt(cidx, fs.body);
                const update_ip = self.currentIp(cidx);
                if (fs.has_closures) try self.emit(cidx, .clone_env, 0);
                if (fs.update) |upd_e| {
                    try self.compileExpr(cidx, upd_e);
                    try self.emit(cidx, .pop, 0);
                }
                try self.emit(cidx, .jump, cond_ip);
                if (exit_jmp) |ej| self.patchJump(cidx, ej);
                const loop_end = self.currentIp(cidx);
                self.popLoop(cidx, loop_end, update_ip);
                try self.emitPopEnv(cidx);
            },
            .for_of_stmt => |fo| {
                if (fo.is_await) {
                    try self.emitPushEnv(cidx);
                    try self.declareLoopNames(cidx, fo.pattern, fo.kind);
                    try self.compileExpr(cidx, fo.iter);
                    try self.emit(cidx, .iter_async_init, 0);
                    self.chunks.items[cidx].depths.slots += 1;
                    try self.pushLoop(cidx, .loop, labels);
                    const loop_start = self.currentIp(cidx);
                    try self.emit(cidx, .iter_async_next, 0);
                    try self.emit(cidx, .await_op, 0);
                    const done_jmp = try self.emitJump(cidx, .iter_async_check);
                    try self.emit(cidx, .await_op, 0);
                    try self.emitPushEnv(cidx);
                    try self.compileLoopTarget(cidx, fo.pattern, fo.kind, fo.target);
                    try self.compileStmt(cidx, fo.body);
                    try self.emitPopEnv(cidx);
                    try self.emit(cidx, .jump, loop_start);
                    self.patchJump(cidx, done_jmp);
                    const loop_end = self.currentIp(cidx);
                    self.popLoop(cidx, loop_end, loop_start);
                    try self.emit(cidx, .pop, 0); // pop async iterator
                    self.chunks.items[cidx].depths.slots -= 1;
                    try self.emitPopEnv(cidx);
                } else {
                    try self.emitPushEnv(cidx);
                    try self.declareLoopNames(cidx, fo.pattern, fo.kind);
                    try self.compileExpr(cidx, fo.iter);
                    var handler: usize = undefined;
                    if (fo.is_in) try self.emit(cidx, .iter_keys, 0);
                    const outside = self.chunks.items[cidx].depths;
                    if (!fo.is_in) handler = try self.beginIterator(cidx);
                    {
                        const cb = &self.chunks.items[cidx];
                        cb.depths.slots += 2;
                        // A `return` or a jump further out also closes the iterator.
                        if (!fo.is_in) try cb.finally_stack.append(self.alloc, .{
                            .stmts = null,
                            .depths = .{ .env = outside.env, .handlers = outside.handlers, .slots = cb.depths.slots },
                            .loop_count = cb.loops.items.len,
                        });
                    }
                    try self.pushLoop(cidx, .loop, labels);
                    const loop_start = self.currentIp(cidx);
                    const done_jmp = try self.emitJump(cidx, .iter_next);
                    try self.emitPushEnv(cidx);
                    try self.compileLoopTarget(cidx, fo.pattern, fo.kind, fo.target);
                    try self.compileStmt(cidx, fo.body);
                    try self.emitPopEnv(cidx);
                    try self.emit(cidx, .jump, loop_start);
                    self.patchJump(cidx, done_jmp);
                    const loop_end = self.currentIp(cidx);
                    self.popLoop(cidx, loop_end, loop_start);
                    if (fo.is_in) {
                        try self.emit(cidx, .pop, 0);
                        try self.emit(cidx, .pop, 0);
                    } else {
                        _ = self.chunks.items[cidx].finally_stack.pop();
                        try self.endIterator(cidx, handler);
                    }
                    self.chunks.items[cidx].depths.slots -= 2;
                    try self.emitPopEnv(cidx);
                }
            },
            .switch_stmt => |sw| {
                try self.compileExpr(cidx, sw.discriminant);
                self.chunks.items[cidx].depths.slots += 1;
                try self.pushLoop(cidx, .switch_stmt, labels);
                // The cases share one block.
                try self.emitPushEnv(cidx);

                var names: Names = .empty;
                for (sw.cases) |c| for (c.body) |bs| try self.addLexicalNames(&names, bs);
                try self.declareLets(cidx, names);
                for (sw.cases) |c| for (c.body) |bs| {
                    if (bs.* == .func_decl) try self.compileFuncDecl(cidx, bs.func_decl);
                };
                var case_jmps = try self.alloc.alloc(usize, sw.cases.len);
                var default_idx: ?usize = null;

                for (sw.cases, 0..) |c, i| {
                    if (c.test_expr) |te| {
                        try self.emit(cidx, .dup, 0);
                        try self.compileExpr(cidx, te);
                        try self.emit(cidx, .strict_eq, 0);
                        case_jmps[i] = try self.emitJump(cidx, .jump_if_true);
                    } else {
                        default_idx = i;
                        case_jmps[i] = 0;
                    }
                }
                const no_match_jmp = try self.emitJump(cidx, .jump);

                for (sw.cases, 0..) |c, i| {
                    if (c.test_expr != null) {
                        self.patchJump(cidx, case_jmps[i]);
                    } else {
                        self.patchJump(cidx, no_match_jmp);
                    }
                    for (c.body) |bs| {
                        if (bs.* != .func_decl) try self.compileStmt(cidx, bs);
                    }
                }
                if (default_idx == null) {
                    self.patchJump(cidx, no_match_jmp);
                }

                try self.emitPopEnv(cidx);
                const end_ip = self.currentIp(cidx);
                self.popLoop(cidx, end_ip, end_ip);
                try self.emit(cidx, .pop, 0); // pop discriminant
                self.chunks.items[cidx].depths.slots -= 1;
            },
            .break_stmt => |label| {
                const i = try self.findJumpTarget(cidx, label, false);
                const pos = try self.emitLoopJump(cidx, i);
                try self.chunks.items[cidx].loops.items[i].breaks.append(self.alloc, pos);
            },
            .continue_stmt => |label| {
                const i = try self.findJumpTarget(cidx, label, true);
                const pos = try self.emitLoopJump(cidx, i);
                try self.chunks.items[cidx].loops.items[i].continues.append(self.alloc, pos);
            },
            .return_stmt => |val_opt| {
                if (val_opt) |ve| {
                    try self.compileExpr(cidx, ve);
                } else {
                    try self.emit(cidx, .push_undef, 0);
                }
                const saved = self.chunks.items[cidx].depths;
                self.chunks.items[cidx].depths.slots += 1;
                try self.emitFinallyBlocks(cidx, 0);
                self.chunks.items[cidx].depths = saved;
                try self.emit(cidx, if (self.chunks.items[cidx].is_derived_ctor) .ret_derived else .ret, 0);
            },
            .throw_stmt => |te| {
                try self.compileExpr(cidx, te);
                try self.emit(cidx, .throw_op, 0);
            },
            .try_stmt => |ts| {
                const finally_block = ts.finally_block orelse {
                    try self.compileTryCatch(cidx, ts.block, ts.catch_param, ts.catch_block.?);
                    return;
                };
                // An outer handler runs the block when anything inside throws. Every
                // `return`, `break` and `continue` that leaves carries its own copy.
                const cb = &self.chunks.items[cidx];
                try cb.finally_stack.append(self.alloc, .{
                    .stmts = finally_block,
                    .depths = cb.depths,
                    .loop_count = cb.loops.items.len,
                });
                self.chunks.items[cidx].depths.handlers += 1;
                const outer_catch = try self.emitJump(cidx, .push_finally);
                if (ts.catch_block) |catch_stmts| {
                    try self.compileTryCatch(cidx, ts.block, ts.catch_param, catch_stmts);
                } else {
                    try self.emitPushEnv(cidx);
                    try self.compileStmts(cidx, ts.block, false);
                    try self.emitPopEnv(cidx);
                }
                _ = self.chunks.items[cidx].finally_stack.pop();
                try self.emitPopTry(cidx);
                try self.compileFinallyBlock(cidx, finally_block);
                const done_fin = try self.emitJump(cidx, .jump);

                self.patchJump(cidx, outer_catch);
                try self.emit(cidx, .get_caught, 0);
                self.chunks.items[cidx].depths.slots += 1;
                try self.compileFinallyBlock(cidx, finally_block);
                try self.emit(cidx, .throw_op, 0);
                self.chunks.items[cidx].depths.slots -= 1;

                self.patchJump(cidx, done_fin);
            },
            .func_decl => |func| try self.compileFuncDecl(cidx, func),
            .class_decl => |class| {
                try self.compileClassDef(cidx, class, class.name.?);
                try self.emit(cidx, .define_let, try self.addStringConst(cidx, class.name.?));
            },
        }
    }

    /// The iterated expression sees the variables of the loop, but cannot use them.
    fn declareLoopNames(self: *Compiler, cidx: u32, pattern: *const parser.Pattern, kind: ?parser.VarKind) Error!void {
        const k = kind orelse return;
        if (k == .var_kind) return;
        var names: Names = .empty;
        try self.addPatternNames(&names, pattern);
        try self.declareLets(cidx, names);
    }

    /// Give the value on top of the stack to the variables of a `for` round.
    fn compileLoopTarget(self: *Compiler, cidx: u32, pattern: *const parser.Pattern, kind: ?parser.VarKind, target: ?*const parser.Expr) Error!void {
        if (target) |expr| return try self.compileExprDestructureAssign(cidx, expr);
        try self.compilePatternBind(cidx, pattern, kind);
    }

    fn compileTryCatch(self: *Compiler, cidx: u32, block: []*parser.Stmt, param: ?*const parser.Pattern, catch_stmts: []*parser.Stmt) Error!void {
        const catch_jmp = try self.emitPushTry(cidx);
        try self.emitPushEnv(cidx);
        try self.compileStmts(cidx, block, false);
        try self.emitPopEnv(cidx);
        try self.emitPopTry(cidx);
        const skip_catch = try self.emitJump(cidx, .jump);

        self.patchJump(cidx, catch_jmp);
        try self.emitPushEnv(cidx);
        if (param) |pat| {
            try self.emit(cidx, .get_caught, 0);
            try self.compilePatternBind(cidx, pat, .let_kind);
            try self.emitPushEnv(cidx);
        }
        try self.compileStmts(cidx, catch_stmts, false);
        if (param != null) try self.emitPopEnv(cidx);
        try self.emitPopEnv(cidx);
        self.patchJump(cidx, skip_catch);
    }

    /// Push the constructor of `class`, whose `name` property is `name`.
    fn compileClassDef(self: *Compiler, cidx: u32, class: *const parser.Class, name: []const u8) Error!void {
        // One environment holds the private names, the computed keys of fields and
        // the class itself, for use by its members.
        try self.emitPushEnv(cidx);
        const was_strict = self.chunks.items[cidx].is_strict;
        self.chunks.items[cidx].is_strict = true;
        defer self.chunks.items[cidx].is_strict = was_strict;
        var declared: std.StringHashMapUnmanaged(void) = .empty;
        for (class.elems) |elem| {
            if (elem.key != .private) continue;
            // A getter and a setter share their name.
            if (!(try declared.getOrPut(self.alloc, elem.key.private)).found_existing) try self.emit(cidx, .make_private, try self.privateConst(cidx, "#", elem.key.private));
        }

        const uses_name_early = class.super_expr != null or for (class.elems) |elem| {
            if (elem.key == .computed) break true;
        } else false;
        if (uses_name_early) if (class.name) |own_name| {
            var names: Names = .empty;
            try names.append(self.alloc, own_name);
            try self.declareLets(cidx, names);
        };
        if (class.super_expr) |se| try self.compileExpr(cidx, se);
        const ctor = for (class.elems) |elem| {
            if (elem.kind == .constructor) break elem.func.?;
        } else try self.defaultConstructor(class.super_expr != null);
        var whole = ctor.*;
        whole.source_start = class.source_start;
        whole.source_end = class.source_end;
        try self.compileClosure(cidx, &whole, name);
        try self.emit(cidx, .make_class, if (class.super_expr != null) 1 else 0);

        const key_names = try self.alloc.alloc([]const u8, class.elems.len);
        for (class.elems, key_names) |elem, *key_name| switch (elem.kind) {
            .constructor, .static_block => {},
            .field => if (elem.key == .computed) {
                key_name.* = try self.tempName("%key");
                try self.compileExpr(cidx, elem.key.computed);
                try self.emit(cidx, .to_prop_key, 0);
                try self.emit(cidx, .define_const, try self.addStringConst(cidx, key_name.*));
            },
            .method, .getter, .setter => try self.compileClassMethod(cidx, elem),
        };
        if (class.name) |own_name| {
            try self.emit(cidx, .dup, 0);
            try self.emit(cidx, .define_const, try self.addStringConst(cidx, own_name));
        }
        if (try self.compileInitializer(cidx, class, key_names, false)) {
            try self.emit(cidx, .set_fields_init, 0);
        }
        if (try self.compileInitializer(cidx, class, key_names, true)) {
            try self.emit(cidx, .run_static_init, 0);
        }
        try self.emitPopEnv(cidx);
    }

    /// The variable of a private name (`#`), or of its method or accessor.
    fn privateConst(self: *Compiler, cidx: u32, comptime prefix: []const u8, name: []const u8) Error!u32 {
        return try self.addConst(cidx, .{ .string = try std.mem.concat(self.alloc, u8, &.{ prefix, name }) });
    }

    fn defaultConstructor(self: *Compiler, is_derived: bool) Error!*const parser.Func {
        const func = try self.alloc.create(parser.Func);
        func.* = .{ .is_class = true, .is_derived = is_derived, .is_strict = true };
        if (is_derived) {
            // Pass on all arguments: `super(...args)`.
            const Expr = parser.Expr;
            const exprs = try self.alloc.alloc(Expr, 3);
            exprs[0] = .super_expr;
            exprs[1] = .{ .ident = args_name };
            const args = try self.alloc.alloc(parser.ArrayElem, 1);
            args[0] = .{ .expr = &exprs[1], .is_spread = true };
            exprs[2] = .{ .call = .{ .callee = &exprs[0], .args = args, .optional = false, .is_new = false } };
            const stmt = try self.alloc.create(parser.Stmt);
            stmt.* = .{ .expr_stmt = &exprs[2] };
            func.body = try self.alloc.alloc(*parser.Stmt, 1);
            func.body[0] = stmt;
        }
        return func;
    }

    /// The constructor is on top of the stack and stays there.
    fn compileClassMethod(self: *Compiler, cidx: u32, elem: parser.ClassElem) Error!void {
        const func = elem.func.?;
        switch (elem.key) {
            .private => |name| {
                // Kept in a variable until an instance is made.
                try self.compileClosure(cidx, func, switch (elem.kind) {
                    .getter => try std.mem.concat(self.alloc, u8, &.{ "get ", func.name }),
                    .setter => try std.mem.concat(self.alloc, u8, &.{ "set ", func.name }),
                    else => func.name,
                });
                try self.emit(cidx, .set_home, @intFromBool(elem.is_static));
                try self.emit(cidx, .define_const, switch (elem.kind) {
                    .getter => try self.privateConst(cidx, "%get#", name),
                    .setter => try self.privateConst(cidx, "%set#", name),
                    else => try self.privateConst(cidx, "%method#", name),
                });
            },
            .computed => |key| {
                try self.compileExpr(cidx, key);
                try self.emit(cidx, .to_prop_key, 0);
                try self.compileClosure(cidx, func, "");
                try self.emit(cidx, switch (elem.kind) {
                    .getter => if (elem.is_static) .set_computed_static_getter else .set_computed_getter,
                    .setter => if (elem.is_static) .set_computed_static_setter else .set_computed_setter,
                    else => if (elem.is_static) .set_computed_static_method else .set_computed_method,
                }, 0);
            },
            .name => |name| {
                try self.compileClosure(cidx, func, name);
                try self.emit(cidx, switch (elem.kind) {
                    .getter => if (elem.is_static) .set_static_getter else .set_getter,
                    .setter => if (elem.is_static) .set_static_setter else .set_setter,
                    else => if (elem.is_static) .set_static_method else .set_method,
                }, try self.addStringConst(cidx, name));
            },
        }
    }

    /// Push a function that adds the private methods and fields of an instance, or
    /// of the class itself, to its `this`. Returns false if there is nothing to add.
    fn compileInitializer(self: *Compiler, cidx: u32, class: *const parser.Class, key_names: []const []const u8, is_static: bool) Error!bool {
        const needed = for (class.elems) |elem| {
            if (elem.is_static != is_static) continue;
            if (elem.kind == .field or elem.kind == .static_block) break true;
            if (elem.key == .private) break true;
        } else false;
        if (!needed) return false;

        const chunk = try self.newChunk();
        self.chunks.items[chunk].is_strict = true;
        for (class.elems) |elem| {
            if (elem.is_static != is_static or elem.key != .private) continue;
            const kind: PrivateKind, const source = switch (elem.kind) {
                .method => .{ .method, try self.privateConst(chunk, "%method#", elem.key.private) },
                .getter => .{ .getter, try self.privateConst(chunk, "%get#", elem.key.private) },
                .setter => .{ .setter, try self.privateConst(chunk, "%set#", elem.key.private) },
                else => continue,
            };
            try self.emit(chunk, .push_this, 0);
            try self.emit(chunk, .get_var, try self.privateConst(chunk, "#", elem.key.private));
            try self.emit(chunk, .get_var, source);
            try self.emit(chunk, .add_private, @backingInt(kind));
        }
        for (class.elems, key_names) |elem, key_name| {
            if (elem.is_static != is_static) continue;
            if (elem.kind == .static_block) {
                try self.emit(chunk, .push_this, 0);
                try self.compileClosure(chunk, elem.func.?, "");
                try self.emit(chunk, .set_home, 1);
                try self.emit(chunk, .call_method, 0);
                try self.emit(chunk, .pop, 0);
                continue;
            }
            if (elem.kind != .field) continue;
            try self.emit(chunk, .push_this, 0);
            const name: []const u8 = switch (elem.key) {
                .name => |name| name,
                .private => |name| try std.mem.concat(self.alloc, u8, &.{ "#", name }),
                .computed => "",
            };
            switch (elem.key) {
                .name => try self.emit(chunk, .push_const, try self.addStringConst(chunk, name)),
                .private => try self.emit(chunk, .get_var, try self.addStringConst(chunk, name)),
                .computed => try self.emit(chunk, .get_var, try self.addStringConst(chunk, key_name)),
            }
            if (elem.init) |init_e| {
                try self.compileNamed(chunk, init_e, name);
            } else {
                try self.emit(chunk, .push_undef, 0);
            }
            if (elem.key == .private) {
                try self.emit(chunk, .add_private, @backingInt(PrivateKind.field));
            } else {
                const names = elem.key == .computed and elem.init != null and isAnonymousFunction(elem.init.?);
                try self.emit(chunk, .define_field, @bitCast(SetFlags{ .names = names }));
            }
        }
        try self.emit(chunk, .push_undef, 0);
        try self.emit(chunk, .ret, 0);
        try self.emit(cidx, .make_closure, try self.addConst(cidx, .{ .func_proto = .{
            .name = "",
            .chunk_index = chunk,
            .param_count = 0,
            .is_method = true,
            .is_strict = true,
            .uses_new_target = class.uses_new_target,
        } }));
        return true;
    }

    fn compileExpr(self: *Compiler, cidx: u32, expr: *const parser.Expr) Error!void {
        switch (expr.*) {
            .number => |n| {
                const ci = try self.addConst(cidx, .{ .number = n });
                try self.emit(cidx, .push_const, ci);
            },
            .bigint => |raw| {
                const ci = try self.addBigIntConst(cidx, raw);
                try self.emit(cidx, .push_const, ci);
            },
            .string => |s| {
                const ci = try self.addStringConst(cidx, s);
                try self.emit(cidx, .push_const, ci);
            },
            .regex_lit => |rx| {
                const pat = try self.alloc.dupe(u8, rx.pattern);
                const flg = try self.alloc.dupe(u8, rx.flags);
                const ci = try self.addConst(cidx, .{ .regex = .{ .pattern = pat, .flags = flg } });
                try self.emit(cidx, .make_regex, ci);
            },
            .bool_lit => |b| try self.emit(cidx, if (b) .push_true else .push_false, 0),
            .null_lit => try self.emit(cidx, .push_null, 0),
            .this_expr => try self.emit(cidx, self.thisOp(cidx), 0),
            .private_name => |name| try self.emit(cidx, .get_var, try self.privateConst(cidx, "#", name)),
            .new_target => try self.emit(cidx, .get_var, try self.addStringConst(cidx, new_target_name)),
            .tagged => |t| try self.compileTagged(cidx, t.tag, t.cooked, t.raw, t.exprs),
            .super_expr => try self.emit(cidx, self.thisOp(cidx), 0),
            .ident => |name| {
                const ni = try self.addStringConst(cidx, name);
                try self.emit(cidx, .get_var, ni);
            },
            .template => |tpl| {
                const c0 = try self.addStringConst(cidx, tpl.quasis[0]);
                try self.emit(cidx, .push_const, c0);
                for (tpl.exprs, 0..) |e, i| {
                    try self.compileExpr(cidx, e);
                    try self.emit(cidx, .to_string, 0);
                    try self.emit(cidx, .add, 0);
                    if (tpl.quasis[i + 1].len > 0) {
                        const cq = try self.addStringConst(cidx, tpl.quasis[i + 1]);
                        try self.emit(cidx, .push_const, cq);
                        try self.emit(cidx, .add, 0);
                    }
                }
            },
            .array_lit => |elems| {
                try self.emit(cidx, .make_array, 0);
                for (elems) |el| {
                    if (el.expr.* == .elision) {
                        try self.emit(cidx, .array_hole, 0);
                        continue;
                    }
                    try self.compileExpr(cidx, el.expr);
                    try self.emit(cidx, if (el.is_spread) .array_spread else .array_push, 0);
                }
            },
            .object_lit => |props| {
                try self.emit(cidx, .make_object, 0);
                for (props) |p| {
                    switch (p) {
                        .key_val => |kv| {
                            try self.compileExpr(cidx, kv.key_expr);
                            const literal: ?[]const u8 = if (kv.key_expr.* == .string) kv.key_expr.string else null;
                            if (literal == null) try self.emit(cidx, .to_prop_key, 0);
                            try self.compileNamed(cidx, kv.val, literal);
                            try self.emit(cidx, .object_set, @bitCast(SetFlags{ .names = isAnonymousFunction(kv.val) }));
                        },
                        .method => |m| {
                            try self.compileExpr(cidx, m.key_expr);
                            if (m.key_expr.* != .string) try self.emit(cidx, .to_prop_key, 0);
                            try self.compileClosure(cidx, m.func, m.func.name);
                            switch (m.kind) {
                                .method => try self.emit(cidx, .object_set, @bitCast(SetFlags{ .names = true, .is_method = true })),
                                .getter => try self.emit(cidx, .object_accessor, 0),
                                .setter => try self.emit(cidx, .object_accessor, 1),
                            }
                        },
                        .proto_again => return error.CompileError,
                        .proto => |val| {
                            try self.compileExpr(cidx, val);
                            try self.emit(cidx, .object_proto, 0);
                        },
                        .shorthand_default => return error.CompileError,
                        .spread => |se| {
                            try self.compileExpr(cidx, se);
                            try self.emit(cidx, .object_spread, 0);
                        },
                    }
                }
            },
            .unary => |u| {
                if (u.op == .delete_op and u.operand.* == .member) {
                    const m = u.operand.member;
                    try self.compileExpr(cidx, m.object);
                    try self.compileExpr(cidx, m.property);
                    try self.emit(cidx, .delete_prop, self.strictFlag(cidx));
                    return;
                }
                if (u.op == .typeof_op and u.operand.* == .ident) {
                    // `typeof undeclaredVar` returns "undefined" without throwing.
                    const ni = try self.addStringConst(cidx, u.operand.ident);
                    try self.emit(cidx, .typeof_op, ni + 1); // operand > 0 signals safe ident typeof
                    return;
                }
                if (u.op == .delete_op and u.operand.* == .ident) {
                    try self.emit(cidx, .delete_var, try self.addStringConst(cidx, u.operand.ident));
                    return;
                }
                try self.compileExpr(cidx, u.operand);
                switch (u.op) {
                    .neg => try self.emit(cidx, .neg, 0),
                    .pos => try self.emit(cidx, .pos, 0),
                    .log_not => try self.emit(cidx, .log_not, 0),
                    .bit_not => try self.emit(cidx, .bit_not, 0),
                    .typeof_op => try self.emit(cidx, .typeof_op, 0),
                    .void_op => {
                        try self.emit(cidx, .pop, 0);
                        try self.emit(cidx, .push_undef, 0);
                    },
                    .delete_op => {
                        try self.emit(cidx, .pop, 0);
                        // This is not a reference.
                        try self.emit(cidx, .push_true, 0);
                    },
                }
            },
            .update => |upd| {
                const op: OpCode = if (upd.is_inc) .inc else .dec;
                switch (upd.target.*) {
                    .ident => |name| {
                        const ni = try self.addStringConst(cidx, name);
                        try self.emit(cidx, .get_var, ni);
                        if (!upd.is_prefix) {
                            // The expression yields the old value after conversion.
                            try self.emit(cidx, .to_numeric, 0);
                            try self.emit(cidx, .dup, 0);
                        }
                        try self.emit(cidx, op, 0);
                        try self.emit(cidx, self.setVarOp(cidx), ni);
                        if (!upd.is_prefix) try self.emit(cidx, .pop, 0);
                    },
                    .member => |m| {
                        try self.compileExpr(cidx, m.object);
                        try self.compileExpr(cidx, m.property);
                        if (m.computed) try self.emit(cidx, .to_prop_key, 0);
                        try self.emit(cidx, .dup2, 0);
                        try self.emit(cidx, .get_prop, 0);
                        if (!upd.is_prefix) {
                            // The expression yields the old value after conversion.
                            try self.emit(cidx, .to_numeric, 0);
                            try self.emit(cidx, .tuck3, 0);
                        }
                        try self.emit(cidx, op, 0);
                        try self.emit(cidx, .set_prop, self.strictFlag(cidx));
                        if (!upd.is_prefix) try self.emit(cidx, .pop, 0);
                    },
                    else => return error.CompileError,
                }
            },
            .binary => |b| {
                if (b.op == .log_and) {
                    try self.compileExpr(cidx, b.left);
                    try self.emit(cidx, .dup, 0);
                    const end_jmp = try self.emitJump(cidx, .jump_if_false);
                    try self.emit(cidx, .pop, 0);
                    try self.compileExpr(cidx, b.right);
                    self.patchJump(cidx, end_jmp);
                    return;
                }
                if (b.op == .log_or) {
                    try self.compileExpr(cidx, b.left);
                    try self.emit(cidx, .dup, 0);
                    const end_jmp = try self.emitJump(cidx, .jump_if_true);
                    try self.emit(cidx, .pop, 0);
                    try self.compileExpr(cidx, b.right);
                    self.patchJump(cidx, end_jmp);
                    return;
                }
                if (b.op == .nullish) {
                    try self.compileExpr(cidx, b.left);
                    try self.emit(cidx, .dup, 0);
                    const end_jmp = try self.emitJump(cidx, .jump_if_not_nullish);
                    try self.emit(cidx, .pop, 0);
                    try self.compileExpr(cidx, b.right);
                    self.patchJump(cidx, end_jmp);
                    return;
                }
                try self.compileExpr(cidx, b.left);
                try self.compileExpr(cidx, b.right);
                const op: OpCode = switch (b.op) {
                    .add => .add,
                    .sub => .sub,
                    .mul => .mul,
                    .div => .div,
                    .mod => .mod,
                    .pow => .pow,
                    .eq => .eq,
                    .neq => .neq,
                    .strict_eq => .strict_eq,
                    .strict_neq => .strict_neq,
                    .lt => .lt,
                    .lte => .lte,
                    .gt => .gt,
                    .gte => .gte,
                    .bit_and => .bit_and,
                    .bit_or => .bit_or,
                    .bit_xor => .bit_xor,
                    .shl => .shl,
                    .shr => .shr,
                    .ushr => .ushr,
                    .in_op => .in_op,
                    .instanceof_op => .instanceof_op,
                    .log_and, .log_or, .nullish => unreachable,
                };
                try self.emit(cidx, op, 0);
            },
            .assign => |a| {
                try self.compileAssign(cidx, a.op, a.left, a.right);
            },
            .ternary => |t| {
                try self.compileExpr(cidx, t.cond);
                const else_jmp = try self.emitJump(cidx, .jump_if_false);
                try self.compileExpr(cidx, t.then_expr);
                const end_jmp = try self.emitJump(cidx, .jump);
                self.patchJump(cidx, else_jmp);
                try self.compileExpr(cidx, t.else_expr);
                self.patchJump(cidx, end_jmp);
            },
            .import_call => |args| {
                for (args) |arg| try self.compileExpr(cidx, arg.expr);
                if (args.len == 1) try self.emit(cidx, .push_undef, 0);
                try self.emit(cidx, .import_call, 0);
            },
            .member => |m| {
                if (hasOptionalInChain(expr)) {
                    try self.compileOptionalChainRoot(cidx, expr);
                    return;
                }
                if (m.object.* == .super_expr) {
                    if (!m.computed and m.property.* == .string) {
                        const ni = try self.addStringConst(cidx, m.property.string);
                        try self.emit(cidx, .get_super_prop, ni);
                    } else {
                        try self.compileExpr(cidx, m.property);
                        try self.emit(cidx, .get_super_prop_dyn, 0);
                    }
                    return;
                }
                try self.compileExpr(cidx, m.object);
                try self.compileExpr(cidx, m.property);
                try self.emit(cidx, .get_prop, 0);
            },
            .call => |c| {
                if (!c.is_new and hasOptionalInChain(expr)) {
                    try self.compileOptionalChainRoot(cidx, expr);
                    return;
                }
                var has_spread = false;
                for (c.args) |arg| {
                    if (arg.is_spread) {
                        has_spread = true;
                        break;
                    }
                }

                // A class without a constructor passes on its arguments as they are.
                if (c.callee.* == .super_expr and c.args.len == 1 and c.args[0].is_spread and
                    c.args[0].expr.* == .ident and std.mem.eql(u8, c.args[0].expr.ident, args_name))
                {
                    try self.compileExpr(cidx, c.args[0].expr);
                    try self.emit(cidx, .call_super_spread, 0);
                    return;
                }

                // `super(args...)` call inside derived class constructor.
                if (c.callee.* == .super_expr) {
                    if (has_spread) {
                        try self.emit(cidx, .make_array, 0);
                        for (c.args) |arg| {
                            try self.compileExpr(cidx, arg.expr);
                            try self.emit(cidx, if (arg.is_spread) .array_spread else .array_push, 0);
                        }
                        try self.emit(cidx, .call_super_spread, 0);
                    } else {
                        for (c.args) |arg| try self.compileExpr(cidx, arg.expr);
                        try self.emit(cidx, .call_super, @intCast(c.args.len));
                    }
                    return;
                }

                if (has_spread) {
                    if (!c.is_new and c.callee.* == .member) {
                        const m = c.callee.member;
                        if (m.object.* == .super_expr) {
                            try self.emit(cidx, self.thisOp(cidx), 0);
                            if (!m.computed and m.property.* == .string) {
                                const ni = try self.addStringConst(cidx, m.property.string);
                                try self.emit(cidx, .get_super_prop, ni);
                            } else {
                                try self.compileExpr(cidx, m.property);
                                try self.emit(cidx, .get_super_prop_dyn, 0);
                            }
                        } else {
                            try self.compileExpr(cidx, m.object);
                            try self.emit(cidx, .dup, 0);
                            try self.compileExpr(cidx, m.property);
                            try self.emit(cidx, .get_prop, 0);
                        }
                    } else {
                        try self.emit(cidx, .push_undef, 0);
                        try self.compileExpr(cidx, c.callee);
                    }
                    try self.emit(cidx, .make_array, 0);
                    for (c.args) |arg| {
                        try self.compileExpr(cidx, arg.expr);
                        try self.emit(cidx, if (arg.is_spread) .array_spread else .array_push, 0);
                    }
                    try self.emit(cidx, .call_spread, if (c.is_new) 1 else 0);
                    return;
                }

                if (!c.is_new and c.callee.* == .member) {
                    const m = c.callee.member;
                    if (m.object.* == .super_expr) {
                        try self.emit(cidx, self.thisOp(cidx), 0);
                        if (!m.computed and m.property.* == .string) {
                            const ni = try self.addStringConst(cidx, m.property.string);
                            try self.emit(cidx, .get_super_prop, ni);
                        } else {
                            try self.compileExpr(cidx, m.property);
                            try self.emit(cidx, .get_super_prop_dyn, 0);
                        }
                    } else {
                        try self.compileExpr(cidx, m.object);
                        try self.emit(cidx, .dup, 0);
                        try self.compileExpr(cidx, m.property);
                        try self.emit(cidx, .get_prop, 0);
                    }
                    for (c.args) |arg| try self.compileExpr(cidx, arg.expr);
                    try self.emit(cidx, .call_method, @intCast(c.args.len));
                    return;
                }

                try self.compileExpr(cidx, c.callee);
                for (c.args) |arg| try self.compileExpr(cidx, arg.expr);
                try self.emit(cidx, if (c.is_new) .call_new else .call, @intCast(c.args.len));
            },
            .func_expr => |func| {
                if (func.name.len == 0) return try self.compileClosure(cidx, func, "");
                try self.emitPushEnv(cidx);
                try self.compileClosure(cidx, func, func.name);
                try self.emit(cidx, .dup, 0);
                try self.emit(cidx, .define_fname, try self.addStringConst(cidx, func.name));
                try self.emitPopEnv(cidx);
            },
            .await_expr => |ae| {
                try self.compileExpr(cidx, ae);
                try self.emit(cidx, .await_op, 0);
            },
            .yield_expr => |ye| {
                if (ye.value) |v| {
                    try self.compileExpr(cidx, v);
                } else {
                    try self.emit(cidx, .push_undef, 0);
                }
                try self.emit(cidx, if (ye.is_delegate) .yield_star_op else .yield_op, 0);
            },
            .elision => {
                try self.emit(cidx, .push_undef, 0);
            },
            .class_expr => |class| try self.compileClassDef(cidx, class, class.name orelse ""),
            .sequence => |seq| {
                for (seq, 0..) |e, i| {
                    try self.compileExpr(cidx, e);
                    if (i + 1 < seq.len) try self.emit(cidx, .pop, 0);
                }
            },
        }
    }

    fn thisOp(self: *const Compiler, cidx: u32) OpCode {
        return if (self.chunks.items[cidx].is_derived) .get_this else .push_this;
    }

    fn compileTagged(
        self: *Compiler,
        cidx: u32,
        tag: *const parser.Expr,
        cooked: []const ?[]const u8,
        raw: []const []const u8,
        exprs: []const *parser.Expr,
    ) Error!void {
        const has_receiver = tag.* == .member and tag.member.object.* != .super_expr;
        if (has_receiver) {
            try self.compileExpr(cidx, tag.member.object);
            try self.emit(cidx, .dup, 0);
            try self.compileExpr(cidx, tag.member.property);
            try self.emit(cidx, .get_prop, 0);
        } else {
            try self.compileExpr(cidx, tag);
        }
        const own_cooked = try self.alloc.alloc(?[]const u8, cooked.len);
        for (own_cooked, cooked) |*dst, src| dst.* = if (src) |s| try self.alloc.dupe(u8, s) else null;
        const own_raw = try self.alloc.alloc([]const u8, raw.len);
        for (own_raw, raw) |*dst, src| dst.* = try self.alloc.dupe(u8, src);
        try self.emit(cidx, .get_template, try self.addConst(cidx, .{ .template = .{ .cooked = own_cooked, .raw = own_raw } }));
        for (exprs) |e| try self.compileExpr(cidx, e);
        try self.emit(cidx, if (has_receiver) .call_method else .call, @intCast(exprs.len + 1));
    }

    fn compoundBinaryOp(op: parser.AssignOp) ?OpCode {
        return switch (op) {
            .add_assign => .add,
            .sub_assign => .sub,
            .mul_assign => .mul,
            .div_assign => .div,
            .mod_assign => .mod,
            .pow_assign => .pow,
            .bit_and_assign => .bit_and,
            .bit_or_assign => .bit_or,
            .bit_xor_assign => .bit_xor,
            .shl_assign => .shl,
            .shr_assign => .shr,
            .ushr_assign => .ushr,
            else => null,
        };
    }

    fn hasOptionalInChain(expr: *const parser.Expr) bool {
        return switch (expr.*) {
            .member => |m| m.optional or hasOptionalInChain(m.object),
            .call => |c| !c.is_new and (c.optional or hasOptionalInChain(c.callee)),
            else => false,
        };
    }

    /// A jump taken when an optional link finds null or undefined, with the
    /// number of operands the chain has on the stack at that point.
    const ChainExit = struct { pos: usize, slots: usize };

    fn compileOptionalChainRoot(self: *Compiler, cidx: u32, expr: *const parser.Expr) Error!void {
        var exits: std.ArrayListUnmanaged(ChainExit) = .empty;
        try self.compileOptionalChainStep(cidx, expr, &exits, 0);
        const done_jmp = try self.emitJump(cidx, .jump);
        var slots: usize = 0;
        for (exits.items) |exit| slots = @max(slots, exit.slots);
        while (slots > 0) : (slots -= 1) {
            for (exits.items) |exit| if (exit.slots == slots) self.patchJump(cidx, exit.pos);
            try self.emit(cidx, .pop, 0);
        }
        try self.emit(cidx, .push_undef, 0);
        self.patchJump(cidx, done_jmp);
    }

    /// Leave the chain if the value on top, one of `slots` operands, is nullish.
    fn emitChainExit(self: *Compiler, cidx: u32, exits: *std.ArrayListUnmanaged(ChainExit), slots: usize) Error!void {
        try self.emit(cidx, .dup, 0);
        const pos = try self.emitJump(cidx, .jump_if_nullish);
        try exits.append(self.alloc, .{ .pos = pos, .slots = slots });
    }

    /// Compile one link. `below` operands of the chain are already on the stack.
    fn compileOptionalChainStep(
        self: *Compiler,
        cidx: u32,
        expr: *const parser.Expr,
        exits: *std.ArrayListUnmanaged(ChainExit),
        below: usize,
    ) Error!void {
        if (!hasOptionalInChain(expr)) return try self.compileExpr(cidx, expr);
        switch (expr.*) {
            .member => |m| {
                try self.compileOptionalChainStep(cidx, m.object, exits, below);
                if (m.optional) try self.emitChainExit(cidx, exits, below + 1);
                try self.compileExpr(cidx, m.property);
                try self.emit(cidx, .get_prop, 0);
            },
            .call => |c| {
                const has_spread = for (c.args) |arg| {
                    if (arg.is_spread) break true;
                } else false;
                const has_receiver = c.callee.* == .member;
                if (has_receiver) {
                    const m = c.callee.member;
                    try self.compileOptionalChainStep(cidx, m.object, exits, below);
                    if (m.optional) try self.emitChainExit(cidx, exits, below + 1);
                    try self.emit(cidx, .dup, 0); // preserve receiver `this`
                    try self.compileExpr(cidx, m.property);
                    try self.emit(cidx, .get_prop, 0);
                } else if (has_spread) {
                    try self.emit(cidx, .push_undef, 0);
                    try self.compileOptionalChainStep(cidx, c.callee, exits, below + 1);
                } else {
                    try self.compileOptionalChainStep(cidx, c.callee, exits, below);
                }
                if (c.optional) {
                    const slots: usize = if (has_receiver or has_spread) 2 else 1;
                    try self.emitChainExit(cidx, exits, below + slots);
                }
                if (has_spread) {
                    try self.emit(cidx, .make_array, 0);
                    for (c.args) |arg| {
                        try self.compileExpr(cidx, arg.expr);
                        try self.emit(cidx, if (arg.is_spread) .array_spread else .array_push, 0);
                    }
                    try self.emit(cidx, .call_spread, 0);
                } else {
                    for (c.args) |arg| try self.compileExpr(cidx, arg.expr);
                    try self.emit(cidx, if (has_receiver) .call_method else .call, @intCast(c.args.len));
                }
            },
            else => unreachable, // hasOptionalInChain
        }
    }

    fn compileAssign(
        self: *Compiler,
        cidx: u32,
        op: parser.AssignOp,
        left: *const parser.Expr,
        right: *const parser.Expr,
    ) Error!void {
        switch (left.*) {
            .ident => |name| {
                const ni = try self.addStringConst(cidx, name);
                if (op == .assign) {
                    try self.compileNamed(cidx, right, name);
                    try self.emit(cidx, self.setVarOp(cidx), ni);
                } else if (op == .nullish_assign or op == .and_assign or op == .or_assign) {
                    try self.emit(cidx, .get_var, ni);
                    try self.emit(cidx, .dup, 0);
                    const skip = try self.emitJump(cidx, switch (op) {
                        .nullish_assign => .jump_if_not_nullish,
                        .and_assign => .jump_if_false,
                        .or_assign => .jump_if_true,
                        else => unreachable,
                    });
                    try self.emit(cidx, .pop, 0);
                    try self.compileNamed(cidx, right, name);
                    try self.emit(cidx, self.setVarOp(cidx), ni);
                    self.patchJump(cidx, skip);
                } else if (compoundBinaryOp(op)) |bop| {
                    try self.emit(cidx, .get_var, ni);
                    try self.compileNamed(cidx, right, name);
                    try self.emit(cidx, bop, 0);
                    try self.emit(cidx, self.setVarOp(cidx), ni);
                }
            },
            .member => |m| {
                if (op == .assign) {
                    try self.compileExpr(cidx, m.object);
                    try self.compileExpr(cidx, m.property);
                    try self.compileExpr(cidx, right);
                    try self.emit(cidx, .set_prop, self.strictFlag(cidx));
                } else if (op == .nullish_assign or op == .and_assign or op == .or_assign) {
                    try self.compileExpr(cidx, m.object);
                    try self.compileExpr(cidx, m.property);
                    if (m.computed) try self.emit(cidx, .to_prop_key, 0);
                    try self.emit(cidx, .dup2, 0);
                    try self.emit(cidx, .get_prop, 0);
                    try self.emit(cidx, .dup, 0);
                    const skip = try self.emitJump(cidx, switch (op) {
                        .nullish_assign => .jump_if_not_nullish,
                        .and_assign => .jump_if_false,
                        .or_assign => .jump_if_true,
                        else => unreachable,
                    });
                    try self.emit(cidx, .pop, 0);
                    try self.compileExpr(cidx, right);
                    try self.emit(cidx, .set_prop, self.strictFlag(cidx));
                    const done = try self.emitJump(cidx, .jump);
                    self.patchJump(cidx, skip);
                    try self.emit(cidx, .nip2, 0);
                    self.patchJump(cidx, done);
                } else if (compoundBinaryOp(op)) |bop| {
                    try self.compileExpr(cidx, m.object);
                    try self.compileExpr(cidx, m.property);
                    if (m.computed) try self.emit(cidx, .to_prop_key, 0);
                    try self.emit(cidx, .dup2, 0);
                    try self.emit(cidx, .get_prop, 0);
                    try self.compileExpr(cidx, right);
                    try self.emit(cidx, bop, 0);
                    try self.emit(cidx, .set_prop, self.strictFlag(cidx));
                } else {
                    return error.CompileError;
                }
            },
            .array_lit, .object_lit => {
                if (op != .assign) return error.CompileError;
                try self.compileExpr(cidx, right);
                try self.emit(cidx, .dup, 0);
                try self.compileExprDestructureAssign(cidx, left);
            },
            else => return error.CompileError,
        }
    }

    /// Like `compileExprDestructureAssign`, for a target that can have a default value.
    fn compileElementAssign(self: *Compiler, cidx: u32, target: *const parser.Expr) Error!void {
        if (target.* != .assign) return try self.compileExprDestructureAssign(cidx, target);
        if (target.assign.op != .assign) return error.CompileError;
        const left = target.assign.left;
        try self.compileDefault(cidx, target.assign.right, if (left.* == .ident) left.ident else null);
        try self.compileExprDestructureAssign(cidx, left);
    }

    /// Consumes top-of-stack value and assigns it into a destructuring assignment target expression.
    fn compileExprDestructureAssign(self: *Compiler, cidx: u32, target: *const parser.Expr) Error!void {
        switch (target.*) {
            .ident => |name| {
                const ni = try self.addStringConst(cidx, name);
                try self.emit(cidx, self.setVarOp(cidx), ni);
                try self.emit(cidx, .pop, 0);
            },
            .member => |m| {
                try self.emitPushEnv(cidx);
                const tmp_sym = try self.addStringConst(cidx, destructure_name);
                try self.emit(cidx, .define_let, tmp_sym);
                try self.compileExpr(cidx, m.object);
                try self.compileExpr(cidx, m.property);
                try self.emit(cidx, .get_var, tmp_sym);
                try self.emit(cidx, .set_prop, self.strictFlag(cidx));
                try self.emit(cidx, .pop, 0);
                try self.emitPopEnv(cidx);
            },
            .array_lit => |elems| {
                const handler = try self.beginIterator(cidx);
                for (elems) |el| {
                    try self.emit(cidx, if (el.is_spread) .iter_rest else .iter_step, 0);
                    if (el.expr.* == .elision) {
                        try self.emit(cidx, .pop, 0);
                    } else {
                        try self.compileElementAssign(cidx, el.expr);
                    }
                }
                try self.endIterator(cidx, handler);
            },
            .object_lit => |props| {
                try self.emit(cidx, .require_object, 0);
                var has_rest = false;
                for (props) |p| {
                    if (p == .spread) {
                        has_rest = true;
                        break;
                    }
                }
                var rest_keys_sym: u32 = 0;
                if (has_rest) {
                    try self.emitPushEnv(cidx);
                    try self.emit(cidx, .make_array, 0);
                    rest_keys_sym = try self.addStringConst(cidx, rest_keys_name);
                    try self.emit(cidx, .define_let, rest_keys_sym);
                }
                for (props) |p| {
                    switch (p) {
                        .shorthand_default => |sd| {
                            try self.emit(cidx, .dup, 0);
                            const kc = try self.addStringConst(cidx, sd.name);
                            try self.emit(cidx, .push_const, kc);
                            if (has_rest) {
                                try self.emit(cidx, .dup, 0);
                                try self.emit(cidx, .get_var, rest_keys_sym);
                                try self.emit(cidx, .swap, 0);
                                try self.emit(cidx, .array_push, 0);
                                try self.emit(cidx, .pop, 0);
                            }
                            try self.emit(cidx, .get_prop, 0);
                            try self.compileDefault(cidx, sd.default_val, sd.name);
                            try self.emit(cidx, self.setVarOp(cidx), kc);
                            try self.emit(cidx, .pop, 0);
                        },
                        .method => return error.CompileError,
                        .proto, .proto_again => |val| {
                            try self.emit(cidx, .dup, 0);
                            try self.emit(cidx, .push_const, try self.addStringConst(cidx, "__proto__"));
                            if (has_rest) {
                                try self.emit(cidx, .dup, 0);
                                try self.emit(cidx, .get_var, rest_keys_sym);
                                try self.emit(cidx, .swap, 0);
                                try self.emit(cidx, .array_push, 0);
                                try self.emit(cidx, .pop, 0);
                            }
                            try self.emit(cidx, .get_prop, 0);
                            try self.compileElementAssign(cidx, val);
                        },
                        .key_val => |kv| {
                            try self.emit(cidx, .dup, 0);
                            try self.compileExpr(cidx, kv.key_expr);
                            if (has_rest) {
                                try self.emit(cidx, .to_prop_key, 0);
                                try self.emit(cidx, .dup, 0);
                                try self.emit(cidx, .get_var, rest_keys_sym);
                                try self.emit(cidx, .swap, 0);
                                try self.emit(cidx, .array_push, 0);
                                try self.emit(cidx, .pop, 0);
                            }
                            try self.emit(cidx, .get_prop, 0);
                            try self.compileElementAssign(cidx, kv.val);
                        },
                        .spread => |se| {
                            try self.emit(cidx, .dup, 0);
                            try self.emit(cidx, .get_var, rest_keys_sym);
                            try self.emit(cidx, .object_rest, 0);
                            try self.compileExprDestructureAssign(cidx, se);
                            break;
                        },
                    }
                }
                try self.emit(cidx, .pop, 0);
                if (has_rest) {
                    try self.emitPopEnv(cidx);
                }
            },
            else => return error.CompileError,
        }
    }
};
