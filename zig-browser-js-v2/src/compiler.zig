//! AST-to-bytecode compiler emitting compact instruction chunks.

const std = @import("std");
const parser = @import("parser.zig");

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
    pop,
    dup,
    swap,

    // Environments & variables
    push_env,
    pop_env,
    define_let,
    define_const,
    define_var,
    get_var,
    set_var,

    // Objects & arrays
    make_array,
    array_push,
    array_spread,
    array_slice_from,
    make_object,
    make_regex,
    object_set,
    object_spread,
    object_rest, // stack: [src_obj, excluded_keys_array] -> [rest_obj]
    require_object, // stack: [val] -> [val] (throws TypeError if null/undefined)
    get_prop,
    set_prop,
    delete_prop,

    // Functions & classes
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
    iter_collect, // stack: [iterable] -> [array_of_values]
    iter_values, // stack: [iterable] -> [array_of_values, idx=0]
    iter_keys, // stack: [object] -> [array_of_keys, idx=0]
    iter_next, // operand = jump target on done; stack: [arr, idx] -> [arr, idx+1, val]
    iter_async_init, // stack: [iterable] -> [async_iter]
    iter_async_next, // stack: [async_iter] -> [async_iter, next_promise_or_result]
    iter_async_check, // operand = jump target on done; stack: [async_iter, step_obj] -> [async_iter, val] (or jumps on done)
    dup2, // stack: [a, b] -> [a, b, a, b]
    nip2, // stack: [a, b, c] -> [c]

    // Exceptions
    push_try, // operand = catch_ip
    pop_try,
    throw_op,
    get_caught, // pushes current caught exception value
};

pub const Instruction = struct {
    op: OpCode,
    operand: u32 = 0,
};

pub const FuncProto = struct {
    name: []const u8,
    chunk_index: u32,
    param_count: u16,
    has_rest: bool,
    is_arrow: bool,
    is_async: bool = false,
    is_generator: bool = false,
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
};

pub const Chunk = struct {
    code: []Instruction,
    consts: []ConstVal,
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
    is_switch: bool = false,
    env_depth: usize = 0,
};

const FinallyEntry = struct {
    stmts: []*parser.Stmt,
    try_pops: u8,
};

const ChunkBuilder = struct {
    code: std.ArrayListUnmanaged(Instruction) = .empty,
    consts: std.ArrayListUnmanaged(ConstVal) = .empty,
    loops: std.ArrayListUnmanaged(LoopCtx) = .empty,
    finally_stack: std.ArrayListUnmanaged(FinallyEntry) = .empty,
    env_depth: usize = 0,
};

pub fn compile(allocator: std.mem.Allocator, prog: *const parser.Program) Error!CompiledUnit {
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();

    var comp = Compiler{
        .alloc = arena.allocator(),
    };
    const root_idx = try comp.newChunk();
    try comp.compileStmts(root_idx, prog.stmts, true);
    try comp.emit(root_idx, .ret, 0);

    const out_chunks = try comp.alloc.alloc(Chunk, comp.chunks.items.len);
    for (comp.chunks.items, 0..) |*cb, i| {
        out_chunks[i] = .{
            .code = try cb.code.toOwnedSlice(comp.alloc),
            .consts = try cb.consts.toOwnedSlice(comp.alloc),
        };
    }
    return .{ .arena = arena, .chunks = out_chunks };
}

const Compiler = struct {
    alloc: std.mem.Allocator,
    chunks: std.ArrayListUnmanaged(ChunkBuilder) = .empty,
    rest_temp_counter: u32 = 0,

    fn newChunk(self: *Compiler) Error!u32 {
        const idx: u32 = @intCast(self.chunks.items.len);
        try self.chunks.append(self.alloc, .{});
        return idx;
    }

    fn emit(self: *Compiler, cidx: u32, op: OpCode, operand: u32) Error!void {
        const cb = &self.chunks.items[cidx];
        if (cb.code.items.len >= 500_000) return error.TooManyInstructions;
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
        // Hoist function declarations first.
        for (stmts) |st| {
            if (st.* == .func_decl) {
                try self.compileFuncDecl(cidx, st.func_decl.name, st.func_decl.params, st.func_decl.body, st.func_decl.is_async, st.func_decl.is_generator);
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

    fn compileFuncDecl(
        self: *Compiler,
        cidx: u32,
        name: []const u8,
        params: []parser.Param,
        body: []*parser.Stmt,
        is_async: bool,
        is_generator: bool,
    ) Error!void {
        const proto = try self.compileFunctionBody(name, params, body, false, is_async, is_generator);
        const ci = try self.addConst(cidx, .{ .func_proto = proto });
        try self.emit(cidx, .make_closure, ci);
        const ni = try self.addStringConst(cidx, name);
        try self.emit(cidx, .define_var, ni);
    }

    fn compileFunctionBody(
        self: *Compiler,
        name: []const u8,
        params: []parser.Param,
        body: []*parser.Stmt,
        is_arrow: bool,
        is_async: bool,
        is_generator: bool,
    ) Error!FuncProto {
        const fn_chunk = try self.newChunk();
        var has_rest = false;
        var positional_count: u16 = 0;

        // Bind parameters from the `__args` array pushed by VM call setup.
        // VM defines `__args` (JsArray) in the function's new Env before executing.
        const args_sym = try self.addStringConst(fn_chunk, "__args");
        for (params, 0..) |param, idx| {
            if (param.is_rest) {
                has_rest = true;
                try self.emit(fn_chunk, .get_var, args_sym);
                try self.emit(fn_chunk, .array_slice_from, @intCast(idx));
                try self.compilePatternBind(fn_chunk, param.pattern, .let_kind);
                break;
            }
            positional_count += 1;
            try self.emit(fn_chunk, .get_var, args_sym);
            const idx_c = try self.addConst(fn_chunk, .{ .number = @floatFromInt(idx) });
            try self.emit(fn_chunk, .push_const, idx_c);
            try self.emit(fn_chunk, .get_prop, 0);
            if (param.default_val) |def_e| {
                try self.emit(fn_chunk, .dup, 0);
                const skip_def = try self.emitJump(fn_chunk, .jump_if_not_undef);
                try self.emit(fn_chunk, .pop, 0);
                try self.compileExpr(fn_chunk, def_e);
                self.patchJump(fn_chunk, skip_def);
            }
            try self.compilePatternBind(fn_chunk, param.pattern, .let_kind);
        }

        try self.compileStmts(fn_chunk, body, false);
        try self.emit(fn_chunk, .push_undef, 0);
        try self.emit(fn_chunk, .ret, 0);

        return .{
            .name = try self.alloc.dupe(u8, name),
            .chunk_index = fn_chunk,
            .param_count = positional_count,
            .has_rest = has_rest,
            .is_arrow = is_arrow,
            .is_async = is_async,
            .is_generator = is_generator,
        };
    }

    /// Consumes top-of-stack value and binds (if `kind != null`) or assigns (if `kind == null`) to `pat`.
    fn compilePatternBind(self: *Compiler, cidx: u32, pat: *const parser.Pattern, kind: ?parser.VarKind) Error!void {
        switch (pat.*) {
            .ident => |name| {
                const ni = try self.addStringConst(cidx, name);
                if (kind) |k| {
                    try self.emit(cidx, defineOp(k), ni);
                } else {
                    try self.emit(cidx, .set_var, ni);
                    try self.emit(cidx, .pop, 0);
                }
            },
            .array => |arr_pat| {
                try self.emit(cidx, .iter_collect, 0);
                for (arr_pat.elems, 0..) |elem, idx| {
                    if (elem.pattern == null) continue;
                    try self.emit(cidx, .dup, 0);
                    if (elem.is_rest) {
                        try self.emit(cidx, .array_slice_from, @intCast(idx));
                        try self.compilePatternBind(cidx, elem.pattern.?, kind);
                        break;
                    }
                    const ic = try self.addConst(cidx, .{ .number = @floatFromInt(idx) });
                    try self.emit(cidx, .push_const, ic);
                    try self.emit(cidx, .get_prop, 0);
                    if (elem.default_val) |def_e| {
                        try self.emit(cidx, .dup, 0);
                        const skip = try self.emitJump(cidx, .jump_if_not_undef);
                        try self.emit(cidx, .pop, 0);
                        try self.compileExpr(cidx, def_e);
                        self.patchJump(cidx, skip);
                    }
                    try self.compilePatternBind(cidx, elem.pattern.?, kind);
                }
                try self.emit(cidx, .pop, 0);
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
                    var rk_buf: [24]u8 = undefined;
                    const rk_name = std.fmt.bufPrint(&rk_buf, "__rk_{d}", .{self.rest_temp_counter}) catch unreachable;
                    self.rest_temp_counter += 1;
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
                        // Record excluded key in __rest_keys without losing [obj, key].
                        try self.emit(cidx, .dup, 0);
                        try self.emit(cidx, .get_var, rest_keys_sym);
                        try self.emit(cidx, .swap, 0);
                        try self.emit(cidx, .array_push, 0);
                        try self.emit(cidx, .pop, 0);
                    }
                    try self.emit(cidx, .get_prop, 0);
                    if (prop.default_val) |def_e| {
                        try self.emit(cidx, .dup, 0);
                        const skip = try self.emitJump(cidx, .jump_if_not_undef);
                        try self.emit(cidx, .pop, 0);
                        try self.compileExpr(cidx, def_e);
                        self.patchJump(cidx, skip);
                    }
                    try self.compilePatternBind(cidx, prop.pattern, kind);
                }
                try self.emit(cidx, .pop, 0);
            },
        }
    }

    fn emitPushEnv(self: *Compiler, cidx: u32) Error!void {
        self.chunks.items[cidx].env_depth += 1;
        try self.emit(cidx, .push_env, 0);
    }

    fn emitPopEnv(self: *Compiler, cidx: u32) Error!void {
        if (self.chunks.items[cidx].env_depth > 0) {
            self.chunks.items[cidx].env_depth -= 1;
        }
        try self.emit(cidx, .pop_env, 0);
    }

    fn pushLoop(self: *Compiler, cidx: u32, is_switch: bool) Error!void {
        const depth = self.chunks.items[cidx].env_depth;
        try self.chunks.items[cidx].loops.append(self.alloc, .{
            .is_switch = is_switch,
            .env_depth = depth,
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

    fn compileStmt(self: *Compiler, cidx: u32, stmt: *const parser.Stmt) Error!void {
        switch (stmt.*) {
            .empty => {},
            .expr_stmt => |e| {
                try self.compileExpr(cidx, e);
                try self.emit(cidx, .pop, 0);
            },
            .block => |stmts| {
                try self.emitPushEnv(cidx);
                try self.compileStmts(cidx, stmts, false);
                try self.emitPopEnv(cidx);
            },
            .var_decl => |vd| {
                for (vd.decls) |d| {
                    if (d.init) |ie| {
                        try self.compileExpr(cidx, ie);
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
                try self.pushLoop(cidx, false);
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
                try self.pushLoop(cidx, false);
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
                    try self.compileStmt(cidx, init_st);
                }
                try self.pushLoop(cidx, false);
                const cond_ip = self.currentIp(cidx);
                var exit_jmp: ?usize = null;
                if (fs.cond) |cond_e| {
                    try self.compileExpr(cidx, cond_e);
                    exit_jmp = try self.emitJump(cidx, .jump_if_false);
                }
                try self.compileStmt(cidx, fs.body);
                const update_ip = self.currentIp(cidx);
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
                    try self.compileExpr(cidx, fo.iter);
                    try self.emit(cidx, .iter_async_init, 0);
                    try self.pushLoop(cidx, false);
                    const loop_start = self.currentIp(cidx);
                    try self.emit(cidx, .iter_async_next, 0);
                    try self.emit(cidx, .await_op, 0);
                    const done_jmp = try self.emitJump(cidx, .iter_async_check);
                    try self.emit(cidx, .await_op, 0);
                    try self.emitPushEnv(cidx);
                    try self.compilePatternBind(cidx, fo.pattern, fo.kind);
                    try self.compileStmt(cidx, fo.body);
                    try self.emitPopEnv(cidx);
                    try self.emit(cidx, .jump, loop_start);
                    self.patchJump(cidx, done_jmp);
                    const loop_end = self.currentIp(cidx);
                    self.popLoop(cidx, loop_end, loop_start);
                    try self.emit(cidx, .pop, 0); // pop async iterator
                    try self.emitPopEnv(cidx);
                } else {
                    try self.emitPushEnv(cidx);
                    try self.compileExpr(cidx, fo.iter);
                    try self.emit(cidx, if (fo.is_in) .iter_keys else .iter_values, 0);
                    try self.pushLoop(cidx, false);
                    const loop_start = self.currentIp(cidx);
                    const done_jmp = try self.emitJump(cidx, .iter_next);
                    try self.emitPushEnv(cidx);
                    try self.compilePatternBind(cidx, fo.pattern, fo.kind);
                    try self.compileStmt(cidx, fo.body);
                    try self.emitPopEnv(cidx);
                    try self.emit(cidx, .jump, loop_start);
                    self.patchJump(cidx, done_jmp);
                    const loop_end = self.currentIp(cidx);
                    self.popLoop(cidx, loop_end, loop_start);
                    // Pop iterator array and index.
                    try self.emit(cidx, .pop, 0);
                    try self.emit(cidx, .pop, 0);
                    try self.emitPopEnv(cidx);
                }
            },
            .switch_stmt => |sw| {
                try self.compileExpr(cidx, sw.discriminant);
                try self.pushLoop(cidx, true);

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
                        try self.compileStmt(cidx, bs);
                    }
                }
                if (default_idx == null) {
                    self.patchJump(cidx, no_match_jmp);
                }

                const end_ip = self.currentIp(cidx);
                self.popLoop(cidx, end_ip, end_ip);
                try self.emit(cidx, .pop, 0); // pop discriminant
            },
            .break_stmt => {
                const cb = &self.chunks.items[cidx];
                if (cb.loops.items.len == 0) return error.CompileError;
                const target_depth = cb.loops.items[cb.loops.items.len - 1].env_depth;
                var pops = if (cb.env_depth > target_depth) cb.env_depth - target_depth else 0;
                while (pops > 0) : (pops -= 1) {
                    try self.emit(cidx, .pop_env, 0);
                }
                const pos = try self.emitJump(cidx, .jump);
                try self.chunks.items[cidx].loops.items[self.chunks.items[cidx].loops.items.len - 1].breaks.append(self.alloc, pos);
            },
            .continue_stmt => {
                const cb = &self.chunks.items[cidx];
                var i = cb.loops.items.len;
                while (i > 0) {
                    i -= 1;
                    if (!cb.loops.items[i].is_switch) {
                        const target_depth = cb.loops.items[i].env_depth;
                        var pops = if (cb.env_depth > target_depth) cb.env_depth - target_depth else 0;
                        while (pops > 0) : (pops -= 1) {
                            try self.emit(cidx, .pop_env, 0);
                        }
                        const pos = try self.emitJump(cidx, .jump);
                        try self.chunks.items[cidx].loops.items[i].continues.append(self.alloc, pos);
                        return;
                    }
                }
                return error.CompileError;
            },
            .return_stmt => |val_opt| {
                if (val_opt) |ve| {
                    try self.compileExpr(cidx, ve);
                } else {
                    try self.emit(cidx, .push_undef, 0);
                }
                const saved_fin_len = self.chunks.items[cidx].finally_stack.items.len;
                if (saved_fin_len > 0) {
                    const snapshot = try self.alloc.dupe(FinallyEntry, self.chunks.items[cidx].finally_stack.items);
                    var fi = snapshot.len;
                    while (fi > 0) {
                        fi -= 1;
                        const entry = snapshot[fi];
                        var p: u8 = 0;
                        while (p < entry.try_pops) : (p += 1) {
                            try self.emit(cidx, .pop_try, 0);
                        }
                        self.chunks.items[cidx].finally_stack.items.len = fi;
                        try self.emitPushEnv(cidx);
                        try self.compileStmts(cidx, entry.stmts, false);
                        try self.emitPopEnv(cidx);
                    }
                    self.chunks.items[cidx].finally_stack.items.len = saved_fin_len;
                    @memcpy(self.chunks.items[cidx].finally_stack.items, snapshot);
                }
                try self.emit(cidx, .ret, 0);
            },
            .throw_stmt => |te| {
                try self.compileExpr(cidx, te);
                try self.emit(cidx, .throw_op, 0);
            },
            .try_stmt => |ts| {
                if (ts.finally_block) |fin_stmts| {
                    // Wrap inner try/catch in an outer try so finally runs on normal, return, and throw paths.
                    const outer_catch = try self.emitJump(cidx, .push_try);
                    if (ts.catch_block) |catch_stmts| {
                        const inner_catch = try self.emitJump(cidx, .push_try);
                        try self.chunks.items[cidx].finally_stack.append(self.alloc, .{ .stmts = fin_stmts, .try_pops = 2 });
                        try self.emitPushEnv(cidx);
                        try self.compileStmts(cidx, ts.block, false);
                        try self.emitPopEnv(cidx);
                        _ = self.chunks.items[cidx].finally_stack.pop();
                        try self.emit(cidx, .pop_try, 0);
                        const skip_catch = try self.emitJump(cidx, .jump);

                        self.patchJump(cidx, inner_catch);
                        try self.chunks.items[cidx].finally_stack.append(self.alloc, .{ .stmts = fin_stmts, .try_pops = 1 });
                        try self.emitPushEnv(cidx);
                        if (ts.catch_param) |cp| {
                            try self.emit(cidx, .get_caught, 0);
                            const ni = try self.addStringConst(cidx, cp);
                            try self.emit(cidx, .define_let, ni);
                        }
                        try self.compileStmts(cidx, catch_stmts, false);
                        try self.emitPopEnv(cidx);
                        _ = self.chunks.items[cidx].finally_stack.pop();
                        self.patchJump(cidx, skip_catch);
                    } else {
                        try self.chunks.items[cidx].finally_stack.append(self.alloc, .{ .stmts = fin_stmts, .try_pops = 1 });
                        try self.emitPushEnv(cidx);
                        try self.compileStmts(cidx, ts.block, false);
                        try self.emitPopEnv(cidx);
                        _ = self.chunks.items[cidx].finally_stack.pop();
                    }
                    try self.emit(cidx, .pop_try, 0);
                    // Normal path finally.
                    try self.emitPushEnv(cidx);
                    try self.compileStmts(cidx, fin_stmts, false);
                    try self.emitPopEnv(cidx);
                    const done_fin = try self.emitJump(cidx, .jump);

                    // Exception path finally + rethrow.
                    self.patchJump(cidx, outer_catch);
                    try self.emit(cidx, .get_caught, 0);
                    try self.emitPushEnv(cidx);
                    try self.compileStmts(cidx, fin_stmts, false);
                    try self.emitPopEnv(cidx);
                    try self.emit(cidx, .throw_op, 0);

                    self.patchJump(cidx, done_fin);
                } else {
                    const catch_jmp = try self.emitJump(cidx, .push_try);
                    try self.emitPushEnv(cidx);
                    try self.compileStmts(cidx, ts.block, false);
                    try self.emitPopEnv(cidx);
                    try self.emit(cidx, .pop_try, 0);
                    const skip_catch = try self.emitJump(cidx, .jump);

                    self.patchJump(cidx, catch_jmp);
                    try self.emitPushEnv(cidx);
                    if (ts.catch_param) |cp| {
                        try self.emit(cidx, .get_caught, 0);
                        const ni = try self.addStringConst(cidx, cp);
                        try self.emit(cidx, .define_let, ni);
                    }
                    try self.compileStmts(cidx, ts.catch_block.?, false);
                    try self.emitPopEnv(cidx);
                    self.patchJump(cidx, skip_catch);
                }
            },
            .func_decl => |fd| {
                try self.compileFuncDecl(cidx, fd.name, fd.params, fd.body, fd.is_async, fd.is_generator);
            },
            .class_decl => |cd| {
                try self.compileClassDef(cidx, cd.name, cd.super_expr, cd.methods);
                const cni = try self.addStringConst(cidx, cd.name);
                try self.emit(cidx, .define_let, cni);
            },
        }
    }

    fn compileClassDef(
        self: *Compiler,
        cidx: u32,
        name: []const u8,
        super_expr: ?*parser.Expr,
        methods: []const parser.ClassMethod,
    ) Error!void {
        if (super_expr) |se| {
            try self.compileExpr(cidx, se);
        }
        var ctor_proto: ?FuncProto = null;
        for (methods) |m| {
            if (m.is_constructor) {
                ctor_proto = try self.compileFunctionBody(name, m.params, m.body, false, false, false);
                break;
            }
        }
        if (ctor_proto == null) {
            const empty_chunk = try self.newChunk();
            if (super_expr != null) {
                // Default derived constructor forwards all arguments: `super(...args)`.
                const args_sym = try self.addStringConst(empty_chunk, "__args");
                try self.emit(empty_chunk, .get_var, args_sym);
                try self.emit(empty_chunk, .call_super_spread, 0);
                try self.emit(empty_chunk, .pop, 0);
            }
            try self.emit(empty_chunk, .push_undef, 0);
            try self.emit(empty_chunk, .ret, 0);
            ctor_proto = .{
                .name = try self.alloc.dupe(u8, name),
                .chunk_index = empty_chunk,
                .param_count = 0,
                .has_rest = false,
                .is_arrow = false,
            };
        }
        const ctor_ci = try self.addConst(cidx, .{ .func_proto = ctor_proto.? });
        try self.emit(cidx, .make_closure, ctor_ci);
        try self.emit(cidx, .make_class, if (super_expr != null) 1 else 0);

        for (methods) |m| {
            if (m.is_constructor) continue;
            const mp = try self.compileFunctionBody(m.name, m.params, m.body, false, m.is_async, m.is_generator);
            const mpi = try self.addConst(cidx, .{ .func_proto = mp });
            if (m.key_expr) |ke| {
                try self.compileExpr(cidx, ke);
                try self.emit(cidx, .make_closure, mpi);
                const op: OpCode = switch (m.kind) {
                    .method => if (m.is_static) .set_computed_static_method else .set_computed_method,
                    .getter => if (m.is_static) .set_computed_static_getter else .set_computed_getter,
                    .setter => if (m.is_static) .set_computed_static_setter else .set_computed_setter,
                };
                try self.emit(cidx, op, 0);
            } else {
                try self.emit(cidx, .make_closure, mpi);
                const mni = try self.addStringConst(cidx, m.name);
                const op: OpCode = switch (m.kind) {
                    .method => if (m.is_static) .set_static_method else .set_method,
                    .getter => if (m.is_static) .set_static_getter else .set_getter,
                    .setter => if (m.is_static) .set_static_setter else .set_setter,
                };
                try self.emit(cidx, op, mni);
            }
        }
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
            .this_expr => try self.emit(cidx, .push_this, 0),
            .super_expr => try self.emit(cidx, .push_this, 0),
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
                            try self.compileExpr(cidx, kv.val);
                            try self.emit(cidx, .object_set, 0);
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
                    try self.emit(cidx, .delete_prop, 0);
                    return;
                }
                if (u.op == .typeof_op and u.operand.* == .ident) {
                    // `typeof undeclaredVar` returns "undefined" without throwing.
                    const ni = try self.addStringConst(cidx, u.operand.ident);
                    try self.emit(cidx, .typeof_op, ni + 1); // operand > 0 signals safe ident typeof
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
                        try self.emit(cidx, .set_var, ni);
                        if (!upd.is_prefix) try self.emit(cidx, .pop, 0);
                    },
                    .member => |m| {
                        try self.compileExpr(cidx, m.object);
                        try self.compileExpr(cidx, m.property);
                        try self.emit(cidx, .dup2, 0);
                        try self.emit(cidx, .get_prop, 0);
                        try self.emit(cidx, op, 0);
                        try self.emit(cidx, .set_prop, 0);
                        if (!upd.is_prefix) {
                            const inv: OpCode = if (upd.is_inc) .dec else .inc;
                            try self.emit(cidx, inv, 0);
                        }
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
                            try self.emit(cidx, .push_this, 0);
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
                        try self.emit(cidx, .push_this, 0);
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
            .func_expr => |fe| {
                const proto = try self.compileFunctionBody(fe.name orelse "", fe.params, fe.body, fe.is_arrow, fe.is_async, fe.is_generator);
                const ci = try self.addConst(cidx, .{ .func_proto = proto });
                try self.emit(cidx, .make_closure, ci);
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
            .class_expr => |ce| {
                if (ce.name) |name| {
                    try self.emitPushEnv(cidx);
                    try self.compileClassDef(cidx, name, ce.super_expr, ce.methods);
                    try self.emit(cidx, .dup, 0);
                    const cni = try self.addStringConst(cidx, name);
                    try self.emit(cidx, .define_const, cni);
                    try self.emitPopEnv(cidx);
                } else {
                    try self.compileClassDef(cidx, "", ce.super_expr, ce.methods);
                }
            },
            .sequence => |seq| {
                for (seq, 0..) |e, i| {
                    try self.compileExpr(cidx, e);
                    if (i + 1 < seq.len) try self.emit(cidx, .pop, 0);
                }
            },
        }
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

    fn compileOptionalChainRoot(self: *Compiler, cidx: u32, expr: *const parser.Expr) Error!void {
        var short_1: std.ArrayListUnmanaged(usize) = .empty;
        var short_2: std.ArrayListUnmanaged(usize) = .empty;
        try self.compileOptionalChainStep(cidx, expr, &short_1, &short_2);
        const done_jmp = try self.emitJump(cidx, .jump);
        if (short_2.items.len > 0) {
            for (short_2.items) |pos| self.patchJump(cidx, pos);
            try self.emit(cidx, .pop, 0);
        }
        for (short_1.items) |pos| self.patchJump(cidx, pos);
        try self.emit(cidx, .pop, 0);
        try self.emit(cidx, .push_undef, 0);
        self.patchJump(cidx, done_jmp);
    }

    fn compileOptionalChainStep(
        self: *Compiler,
        cidx: u32,
        expr: *const parser.Expr,
        short_1: *std.ArrayListUnmanaged(usize),
        short_2: *std.ArrayListUnmanaged(usize),
    ) Error!void {
        switch (expr.*) {
            .member => |m| {
                if (hasOptionalInChain(m.object)) {
                    try self.compileOptionalChainStep(cidx, m.object, short_1, short_2);
                } else {
                    try self.compileExpr(cidx, m.object);
                }
                if (m.optional) {
                    try self.emit(cidx, .dup, 0);
                    const j = try self.emitJump(cidx, .jump_if_nullish);
                    try short_1.append(self.alloc, j);
                }
                try self.compileExpr(cidx, m.property);
                try self.emit(cidx, .get_prop, 0);
            },
            .call => |c| {
                var has_spread = false;
                for (c.args) |arg| {
                    if (arg.is_spread) {
                        has_spread = true;
                        break;
                    }
                }
                if (c.callee.* == .member) {
                    const m = c.callee.member;
                    if (hasOptionalInChain(m.object)) {
                        try self.compileOptionalChainStep(cidx, m.object, short_1, short_2);
                    } else {
                        try self.compileExpr(cidx, m.object);
                    }
                    if (m.optional) {
                        try self.emit(cidx, .dup, 0);
                        const j = try self.emitJump(cidx, .jump_if_nullish);
                        try short_1.append(self.alloc, j);
                    }
                    try self.emit(cidx, .dup, 0); // preserve receiver `this`
                    try self.compileExpr(cidx, m.property);
                    try self.emit(cidx, .get_prop, 0);
                    if (c.optional) {
                        try self.emit(cidx, .dup, 0);
                        const j = try self.emitJump(cidx, .jump_if_nullish);
                        try short_2.append(self.alloc, j);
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
                        try self.emit(cidx, .call_method, @intCast(c.args.len));
                    }
                } else if (has_spread) {
                    try self.emit(cidx, .push_undef, 0);
                    if (hasOptionalInChain(c.callee)) {
                        try self.compileOptionalChainStep(cidx, c.callee, short_2, short_2);
                    } else {
                        try self.compileExpr(cidx, c.callee);
                    }
                    if (c.optional) {
                        try self.emit(cidx, .dup, 0);
                        const j = try self.emitJump(cidx, .jump_if_nullish);
                        try short_2.append(self.alloc, j);
                    }
                    try self.emit(cidx, .make_array, 0);
                    for (c.args) |arg| {
                        try self.compileExpr(cidx, arg.expr);
                        try self.emit(cidx, if (arg.is_spread) .array_spread else .array_push, 0);
                    }
                    try self.emit(cidx, .call_spread, 0);
                } else {
                    if (hasOptionalInChain(c.callee)) {
                        try self.compileOptionalChainStep(cidx, c.callee, short_1, short_2);
                    } else {
                        try self.compileExpr(cidx, c.callee);
                    }
                    if (c.optional) {
                        try self.emit(cidx, .dup, 0);
                        const j = try self.emitJump(cidx, .jump_if_nullish);
                        try short_1.append(self.alloc, j);
                    }
                    for (c.args) |arg| try self.compileExpr(cidx, arg.expr);
                    try self.emit(cidx, .call, @intCast(c.args.len));
                }
            },
            else => try self.compileExpr(cidx, expr),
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
                    try self.compileExpr(cidx, right);
                    try self.emit(cidx, .set_var, ni);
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
                    try self.compileExpr(cidx, right);
                    try self.emit(cidx, .set_var, ni);
                    self.patchJump(cidx, skip);
                } else if (compoundBinaryOp(op)) |bop| {
                    try self.emit(cidx, .get_var, ni);
                    try self.compileExpr(cidx, right);
                    try self.emit(cidx, bop, 0);
                    try self.emit(cidx, .set_var, ni);
                }
            },
            .member => |m| {
                if (op == .assign) {
                    try self.compileExpr(cidx, m.object);
                    try self.compileExpr(cidx, m.property);
                    try self.compileExpr(cidx, right);
                    try self.emit(cidx, .set_prop, 0);
                } else if (op == .nullish_assign or op == .and_assign or op == .or_assign) {
                    try self.compileExpr(cidx, m.object);
                    try self.compileExpr(cidx, m.property);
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
                    try self.emit(cidx, .set_prop, 0);
                    const done = try self.emitJump(cidx, .jump);
                    self.patchJump(cidx, skip);
                    try self.emit(cidx, .nip2, 0);
                    self.patchJump(cidx, done);
                } else if (compoundBinaryOp(op)) |bop| {
                    try self.compileExpr(cidx, m.object);
                    try self.compileExpr(cidx, m.property);
                    try self.emit(cidx, .dup2, 0);
                    try self.emit(cidx, .get_prop, 0);
                    try self.compileExpr(cidx, right);
                    try self.emit(cidx, bop, 0);
                    try self.emit(cidx, .set_prop, 0);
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

    /// Consumes top-of-stack value and assigns it into a destructuring assignment target expression.
    fn compileExprDestructureAssign(self: *Compiler, cidx: u32, target: *const parser.Expr) Error!void {
        switch (target.*) {
            .ident => |name| {
                const ni = try self.addStringConst(cidx, name);
                try self.emit(cidx, .set_var, ni);
                try self.emit(cidx, .pop, 0);
            },
            .member => |m| {
                try self.emitPushEnv(cidx);
                const tmp_sym = try self.addStringConst(cidx, "__destr_tmp");
                try self.emit(cidx, .define_let, tmp_sym);
                try self.compileExpr(cidx, m.object);
                try self.compileExpr(cidx, m.property);
                try self.emit(cidx, .get_var, tmp_sym);
                try self.emit(cidx, .set_prop, 0);
                try self.emit(cidx, .pop, 0);
                try self.emitPopEnv(cidx);
            },
            .array_lit => |elems| {
                try self.emit(cidx, .iter_collect, 0);
                for (elems, 0..) |el, idx| {
                    if (el.expr.* == .elision) continue;
                    try self.emit(cidx, .dup, 0);
                    if (el.is_spread) {
                        try self.emit(cidx, .array_slice_from, @intCast(idx));
                        try self.compileExprDestructureAssign(cidx, el.expr);
                        break;
                    }
                    const ic = try self.addConst(cidx, .{ .number = @floatFromInt(idx) });
                    try self.emit(cidx, .push_const, ic);
                    try self.emit(cidx, .get_prop, 0);
                    if (el.expr.* == .assign and el.expr.assign.op == .assign) {
                        try self.emit(cidx, .dup, 0);
                        const skip = try self.emitJump(cidx, .jump_if_not_undef);
                        try self.emit(cidx, .pop, 0);
                        try self.compileExpr(cidx, el.expr.assign.right);
                        self.patchJump(cidx, skip);
                        try self.compileExprDestructureAssign(cidx, el.expr.assign.left);
                    } else {
                        try self.compileExprDestructureAssign(cidx, el.expr);
                    }
                }
                try self.emit(cidx, .pop, 0);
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
                    rest_keys_sym = try self.addStringConst(cidx, "__rest_keys");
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
                            try self.emit(cidx, .dup, 0);
                            const skip = try self.emitJump(cidx, .jump_if_not_undef);
                            try self.emit(cidx, .pop, 0);
                            try self.compileExpr(cidx, sd.default_val);
                            self.patchJump(cidx, skip);
                            try self.emit(cidx, .set_var, kc);
                            try self.emit(cidx, .pop, 0);
                        },
                        .key_val => |kv| {
                            try self.emit(cidx, .dup, 0);
                            try self.compileExpr(cidx, kv.key_expr);
                            if (has_rest) {
                                try self.emit(cidx, .dup, 0);
                                try self.emit(cidx, .get_var, rest_keys_sym);
                                try self.emit(cidx, .swap, 0);
                                try self.emit(cidx, .array_push, 0);
                                try self.emit(cidx, .pop, 0);
                            }
                            try self.emit(cidx, .get_prop, 0);
                            if (kv.val.* == .assign and kv.val.assign.op == .assign) {
                                try self.emit(cidx, .dup, 0);
                                const skip = try self.emitJump(cidx, .jump_if_not_undef);
                                try self.emit(cidx, .pop, 0);
                                try self.compileExpr(cidx, kv.val.assign.right);
                                self.patchJump(cidx, skip);
                                try self.compileExprDestructureAssign(cidx, kv.val.assign.left);
                            } else {
                                try self.compileExprDestructureAssign(cidx, kv.val);
                            }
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
