//! AST-to-bytecode compiler emitting compact instruction chunks.

const std = @import("std");
const ast = @import("ast.zig");
const bytecode = @import("bytecode.zig");
const classes = @import("compiler/classes.zig");
const control = @import("compiler/control.zig");
const expressions = @import("compiler/expressions.zig");
const functions = @import("compiler/functions.zig");
const fuse = @import("compiler/fuse.zig");
const locals = @import("compiler/locals.zig");
const modules = @import("compiler/modules.zig");
const names_mod = @import("compiler/names.zig");
const optional_chain = @import("compiler/optional_chain.zig");
const patterns = @import("compiler/patterns.zig");
const statements = @import("compiler/statements.zig");

const Chunk = bytecode.Chunk;
const CompiledUnit = bytecode.CompiledUnit;
const ConstVal = bytecode.ConstVal;
const Depths = control.Depths;
const FinallyEntry = control.FinallyEntry;
const Instruction = bytecode.Instruction;
const LoopCtx = control.LoopCtx;
const OpCode = bytecode.OpCode;

pub const Error = error{
    OutOfMemory,
    CompileError,
    TooManyConstants,
    TooManyInstructions,
    MaxDepthExceeded,
};

const ChunkBuilder = struct {
    code: std.ArrayListUnmanaged(Instruction) = .empty,
    consts: std.ArrayListUnmanaged(ConstVal) = .empty,
    loops: std.ArrayListUnmanaged(LoopCtx) = .empty,
    finally_stack: std.ArrayListUnmanaged(FinallyEntry) = .empty,
    /// The variable with what the innermost block with `using` disposes of.
    resources: ?[]const u8 = null,
    depths: Depths = .{},
    is_strict: bool = false,
    /// `this` is not known before `super()` returns.
    is_derived: bool = false,
    is_derived_ctor: bool = false,
    /// In async generators `return` waits for its value.
    awaits_returned: bool = false,
    /// Inside a `with` statement, also one around the function.
    in_with: bool = false,
    /// Calls `eval`, which can declare variables here.
    has_eval: bool = false,
    /// A script, or evaluated code, whose value is wanted.
    keeps_value: bool = false,
    /// Evaluated code whose `var` and functions belong to the code around it.
    declares_in_caller: bool = false,
    /// A script, whose `var` and functions are properties of the global object.
    is_script: bool = false,
    /// A function whose parameters and body run in one go.
    is_plain: bool = false,
    /// Where functions are defined that are not at the start of their block.
    late_functions: std.ArrayListUnmanaged(u32) = .empty,
    body_ip: usize = 0,
    source: []const u8 = "",
};

pub const Kind = union(enum) {
    script,
    /// Code for `eval`, which the VM declares the variables of unless it is strict.
    eval: struct { is_direct: bool = false, is_derived: bool = false, in_with: bool = false },
    /// The result of `parseFunction`. Running it returns the function.
    function: struct { name: []const u8, in_with: bool = false },
};

fn isClosed(code: []const bytecode.Instruction) bool {
    if (code.len == 0) return false;
    switch (code[code.len - 1].op) {
        .ret, .ret_derived, .throw_op, .jump => {},
        else => return false,
    }
    return for (code) |inst| {
        if (locals.isJump(inst.op) and inst.operand >= code.len) break false;
    } else true;
}

pub fn compile(allocator: std.mem.Allocator, prog: *const ast.Program) Error!CompiledUnit {
    return try compileAs(allocator, allocator, prog, .script);
}

/// `scratch` is for what the code itself does not need.
pub fn compileAs(allocator: std.mem.Allocator, scratch: std.mem.Allocator, prog: *const ast.Program, kind: Kind) Error!CompiledUnit {
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();

    var comp = Compiler{
        .stack_base = @frameAddress(),
        .alloc = arena.allocator(),
        .scratch = scratch,
        .source = try arena.allocator().dupe(u8, prog.source),
    };
    defer comp.names.deinit(scratch);
    const root_idx = try comp.newChunk();
    comp.chunks.items[root_idx].is_strict = prog.is_strict;
    if (prog.module != null) {
        try modules.compileBody(&comp, root_idx, prog);
    } else if (kind == .function) {
        comp.chunks.items[root_idx].in_with = kind.function.in_with;
        try comp.compileClosure(root_idx, prog.stmts[0].func_decl, kind.function.name);
    } else {
        const root = &comp.chunks.items[root_idx];
        root.keeps_value = true;
        root.is_script = kind == .script;
        root.declares_in_caller = kind == .eval and !prog.is_strict;
        root.is_derived = kind == .eval and kind.eval.is_derived;
        root.in_with = kind == .eval and kind.eval.in_with;
        root.has_eval = kind == .eval and kind.eval.is_direct;
        if (kind == .script) {
            try names_mod.declareScript(&comp, root_idx, prog);
        } else if (prog.is_strict) {
            try comp.declareVars(root_idx, prog.var_names);
        }
        try comp.compileStmts(root_idx, prog.stmts);
        try comp.emit(root_idx, .get_completion, 0);
    }
    try comp.emit(root_idx, .ret, 0);

    var temporary = std.heap.ArenaAllocator.init(scratch);
    defer temporary.deinit();
    const inputs = try temporary.allocator().alloc(locals.Input, comp.chunks.items.len);
    for (comp.chunks.items, inputs) |*cb, *input| input.* = .{ .code = cb.code.items, .consts = &cb.consts, .body_ip = cb.body_ip, .is_plain = cb.is_plain, .late_functions = cb.late_functions.items };
    var names: ?locals.Names = null;
    var own = std.heap.ArenaAllocator.init(scratch);
    defer own.deinit();
    const out_chunks = try comp.alloc.alloc(Chunk, comp.chunks.items.len);
    // A function needs to know which variables those inside it use.
    var i = comp.chunks.items.len;
    while (i > 0) {
        i -= 1;
        const cb = &comp.chunks.items[i];
        const made: locals.Output = if (cb.is_script and for (cb.code.items) |inst| {
            if (inst.op == .push_env or inst.op == .define_fname) break false;
        } else true) .{
            // Outermost script bindings always stay global.
            .code = cb.code.items,
            .body_ip = cb.body_ip,
            .needs = .{},
        } else try locals.straight(comp.alloc, inputs[i]) orelse blk: {
            if (names == null) names = try locals.Names.collect(temporary.allocator(), inputs);
            defer _ = own.reset(.{ .retain_with_limit = 64 * 1024 });
            break :blk try locals.rewrite(comp.alloc, own.allocator(), inputs, @intCast(i), &names.?);
        };
        const is_leaf = for (made.code) |inst| {
            if (inst.op == .make_closure or inst.op == .call_eval) break false;
        } else true;
        const is_closed = isClosed(made.code);
        if (is_closed) fuse.mark(made.code, cb.consts.items);
        out_chunks[i] = .{
            .blocks = if (is_closed) try @import("vm/hot_blocks.zig").index(comp.alloc, made.code, cb.consts.items) else null,
            .code = made.code,
            .consts = cb.consts.items,
            .is_leaf = is_leaf,
            .needs = made.needs,
            .is_closed = is_closed,
            .body_ip = made.body_ip,
            .source = cb.source,
        };
    }
    return .{ .arena = arena, .chunks = out_chunks };
}

/// Several times what the parser lets through without copies.
const max_code_len = 8_000_000;

/// Longer texts are seldom names.
const max_name_length = 64;

pub const Compiler = struct {
    stack_base: usize,
    alloc: std.mem.Allocator,
    scratch: std.mem.Allocator,
    names: std.StringHashMapUnmanaged(void) = .empty,
    /// Kept with the code, for `Function.prototype.toString`.
    source: []const u8,
    chunks: std.ArrayListUnmanaged(ChunkBuilder) = .empty,
    temp_counter: u32 = 0,
    /// Instructions of all chunks. Leaving a `try` compiles its `finally` block
    /// again, with the functions in it.
    code_len: usize = 0,
    /// Labels of the statement compiled next.
    pending_labels: std.ArrayListUnmanaged([]const u8) = .empty,

    pub const declareVars = names_mod.declareVars;
    pub const Names = names_mod.Names;
    pub const declareLets = names_mod.declareLets;
    pub const addPatternNames = names_mod.addPatternNames;
    pub const addLexicalNames = names_mod.addLexicalNames;
    pub const tempName = names_mod.tempName;
    pub const loadName = names_mod.loadName;
    pub const loadReceiver = names_mod.loadReceiver;
    pub const findsFirst = names_mod.findsFirst;
    pub const beginStore = names_mod.beginStore;
    pub const endStore = names_mod.endStore;
    pub const storeTop = names_mod.storeTop;

    pub const emitPushEnv = control.emitPushEnv;
    pub const emitPopEnv = control.emitPopEnv;
    pub const emitPushTry = control.emitPushTry;
    pub const emitPopTry = control.emitPopTry;
    pub const emitLoopJump = control.emitLoopJump;
    pub const emitFinallyBlocks = control.emitFinallyBlocks;
    pub const compileFinallyBlock = control.compileFinallyBlock;
    pub const clearCompletion = control.clearCompletion;
    pub const pushLoop = control.pushLoop;
    pub const popLoop = control.popLoop;
    pub const takeLabels = control.takeLabels;
    pub const findJumpTarget = control.findJumpTarget;

    pub const compileStmts = statements.compileStmts;

    pub const compileFuncDecl = functions.compileFuncDecl;
    pub const compileClosure = functions.compileClosure;
    pub const compileNamed = functions.compileNamed;

    pub const compileDefault = patterns.compileDefault;
    pub const beginIterator = patterns.beginIterator;
    pub const endIterator = patterns.endIterator;
    pub const endAsyncIterator = patterns.endAsyncIterator;
    pub const closeAsyncIterator = patterns.closeAsyncIterator;
    pub const compilePatternBind = patterns.compilePatternBind;
    pub const compileExprDestructureAssign = patterns.compileExprDestructureAssign;

    pub const compileClassDef = classes.compileClassDef;
    pub const privateConst = classes.privateConst;

    pub const compileExpr = expressions.compileExpr;
    pub const pushMember = expressions.pushMember;
    pub const beginUpdate = expressions.beginUpdate;
    pub const emitGetMember = expressions.emitGetMember;
    pub const emitSetMember = expressions.emitSetMember;
    pub const loadMethod = expressions.loadMethod;

    pub const compileOptionalChainRoot = optional_chain.compileOptionalChainRoot;

    pub fn strictFlag(self: *const Compiler, cidx: u32) u32 {
        return @intFromBool(self.chunks.items[cidx].is_strict);
    }

    pub fn newChunk(self: *Compiler) Error!u32 {
        const idx: u32 = @intCast(self.chunks.items.len);
        try self.chunks.append(self.alloc, .{});
        return idx;
    }

    pub fn emit(self: *Compiler, cidx: u32, op: OpCode, operand: u32) Error!void {
        const cb = &self.chunks.items[cidx];
        if (self.code_len >= max_code_len) return error.TooManyInstructions;
        self.code_len += 1;
        try cb.code.append(self.alloc, .{ .op = op, .operand = operand });
    }

    /// Called for each statement, expression and pattern. `eval` makes a RangeError of it. Leaves room for
    /// the VM, which may itself be running on a stack of nested native calls.
    pub inline fn checkStack(self: *const Compiler) error{MaxDepthExceeded}!void {
        if (self.stack_base -| @frameAddress() > 1 << 20) return error.MaxDepthExceeded;
    }

    pub fn currentIp(self: *Compiler, cidx: u32) u32 {
        return @intCast(self.chunks.items[cidx].code.items.len);
    }

    pub fn emitJump(self: *Compiler, cidx: u32, op: OpCode) Error!usize {
        const pos = self.chunks.items[cidx].code.items.len;
        try self.emit(cidx, op, 0);
        return pos;
    }

    pub fn patchJump(self: *Compiler, cidx: u32, pos: usize) void {
        const target: u32 = @intCast(self.chunks.items[cidx].code.items.len);
        self.chunks.items[cidx].code.items[pos].operand = target;
    }

    pub fn addConst(self: *Compiler, cidx: u32, val: ConstVal) Error!u32 {
        const cb = &self.chunks.items[cidx];
        if (cb.consts.items.len >= 65_535) return error.TooManyConstants;
        const idx: u32 = @intCast(cb.consts.items.len);
        try cb.consts.append(self.alloc, val);
        return idx;
    }

    /// `text` in memory that lives as long as the code: the same for a name wherever it is used,
    /// so that comparing it with itself takes no time.
    pub fn keepText(self: *Compiler, text: []const u8) Error![]const u8 {
        if (text.len > max_name_length) return try self.alloc.dupe(u8, text);
        const entry = try self.names.getOrPut(self.scratch, text);
        if (!entry.found_existing) {
            errdefer self.names.removeByPtr(entry.key_ptr);
            entry.key_ptr.* = try self.alloc.dupe(u8, text);
        }
        return entry.key_ptr.*;
    }

    pub fn addStringConst(self: *Compiler, cidx: u32, s: []const u8) Error!u32 {
        return try self.addConst(cidx, .{ .string = try self.keepText(s) });
    }

    pub fn addBigIntConst(self: *Compiler, cidx: u32, raw: []const u8) Error!u32 {
        const duped = try self.alloc.dupe(u8, raw);
        return try self.addConst(cidx, .{ .bigint = duped });
    }
};
